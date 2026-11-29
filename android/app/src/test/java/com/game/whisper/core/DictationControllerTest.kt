package com.game.whisper.core

import com.game.whisper.audio.AudioRecorder
import com.game.whisper.stt.SttClient
import com.game.whisper.stt.SttFailure
import com.game.whisper.stt.SttResult
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Timing rules for these tests (learned the hard way, see NOTES.md Round 3):
 *
 * 1. `advanceUntilIdle()` skips virtual time through `delay()`, so it also fires the
 *    status-line clear timer (4 s / 1.5 s) and leaves the controller at `Idle`. Never
 *    use it when the assertion is about a `Message`.
 * 2. `withContext(ioDispatcher)` on the same `StandardTestDispatcher` dispatches, and a
 *    single `runCurrent()` drains the whole queue — `Transcribing → Inserting → Idle`
 *    happen inside one step. Polling `state.value` after a `runCurrent()` therefore
 *    cannot see intermediate states; record them with an unconfined collector instead.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class DictationControllerTest {

    private class FakeRecorder(
        var available: Boolean = true,
        var samples: ShortArray = ShortArray(1600) { 100 },
        override var elapsedMs: Long = 0L,
        override var maxDurationMs: Long = 120_000L
    ) : AudioRecorder {
        override var level: Float = 0f
        var started: Boolean = false
        var stopped: Boolean = false
        var stopCalls: Int = 0

        override fun start(): Boolean {
            started = available
            return available
        }

        override fun stop(): ShortArray {
            stopped = true
            stopCalls++
            return samples
        }
    }

    private class FakeStt(var result: SttResult = SttResult.Text("hello")) : SttClient {
        var calls: Int = 0
        var lastLanguage: Language? = null
        override suspend fun transcribe(wav: ByteArray, language: Language): SttResult {
            calls++
            lastLanguage = language
            return result
        }
    }

    private class FakeCleanup(var output: String? = null, var throwIt: Boolean = false) : CleanupClient {
        var calls: Int = 0
        override suspend fun clean(text: String, language: Language): String? {
            calls++
            if (throwIt) throw IllegalStateException("boom")
            return output
        }
    }

    private class FakeSink(var beforeCursor: Char? = null) : TextSink {
        val inserted = mutableListOf<String>()

        /** State the controller was in when [insert] was called; set by tests that care. */
        var stateAtInsert: DictationState? = null
        var stateProvider: () -> DictationState = { DictationState.Idle }

        override fun insert(text: String) {
            stateAtInsert = stateProvider()
            inserted.add(text)
        }

        override fun charBeforeCursor(): Char? = beforeCursor
    }

    private class FakeClock(var current: Long = 0L) : Clock {
        override fun nowMs(): Long = current
    }

    private fun controller(
        recorder: AudioRecorder,
        stt: SttClient,
        cleanup: CleanupClient?,
        sink: TextSink,
        clock: Clock,
        scope: CoroutineScope,
        dispatcher: kotlinx.coroutines.CoroutineDispatcher,
        language: () -> Language = { Language.AUTO }
    ) = DictationController(
        recorder = recorder,
        // Brief 05 made the client per-dictation; these tests exercise the flow with
        // one fake client, so the factory ignores the provider.
        stt = { stt },
        cleanup = cleanup,
        textSink = sink,
        scope = scope,
        clock = clock,
        language = language,
        ioDispatcher = dispatcher
    )

    /**
     * Press, hold past the 300 ms minimum, release. Every test that expects a
     * transcription must go through here: the production controller discards a take
     * shorter than [DictationController.MIN_RECORDING_MS], so a fake clock that never
     * moves would silently exercise the discard path instead.
     */
    private fun dictate(
        subject: DictationController,
        clock: FakeClock,
        holdMs: Long = 1_000L
    ) {
        subject.onMicDown()
        clock.current += holdMs
        subject.onMicUp()
    }

    /**
     * Records every state assignment. Unconfined so each `_state.value = …` lands in
     * the list immediately, without needing a scheduler step in between.
     */
    private fun TestScope.recordStates(subject: DictationController): List<DictationState> {
        val seen = mutableListOf<DictationState>()
        backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) {
            subject.state.collect { seen.add(it) }
        }
        return seen
    }

    /** Collapses repeats (level updates) and maps to class names for readable diffs. */
    private fun List<DictationState>.sequence(): List<String> =
        map { it::class.simpleName ?: "?" }
            .fold(mutableListOf<String>()) { acc, name ->
                if (acc.lastOrNull() != name) acc.add(name)
                acc
            }

    // ---- Happy path -------------------------------------------------------

    @Test
    fun `happy path visits recording then transcribing then inserting then idle`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val stt = FakeStt(SttResult.Text("สวัสดี"))
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), stt, null, sink, clock, this, dispatcher)
        sink.stateProvider = { subject.state.value }

        val seen = recordStates(subject)

        subject.onMicDown()
        assertEquals(
            "after mic down",
            listOf("Idle", "Recording"),
            seen.sequence()
        )

        clock.current += 1_000L
        subject.onMicUp()

        // Drain with bounded runCurrent() steps instead of advanceUntilIdle() (which
        // would skip virtual time). Advance only until the sink has the text, so the
        // final Idle assertion is about production order, not drain depth.
        var guard = 0
        while (sink.inserted.isEmpty() && guard < 10) {
            runCurrent()
            guard++
        }
        runCurrent()

        assertEquals(
            listOf("Idle", "Recording", "Transcribing", "Inserting", "Idle"),
            seen.sequence()
        )
        assertEquals(listOf("สวัสดี"), sink.inserted)
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `inserting state is published before the text goes into the sink`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("x")), null, sink, clock, this, dispatcher)
        sink.stateProvider = { subject.state.value }

        dictate(subject, clock)
        // Whether runCurrent() drains the whole chain in one go or one dispatch at a
        // time, give it a bounded number of steps so the assertion is about the
        // production order, not about scheduler drain semantics.
        var guard = 0
        while (sink.inserted.isEmpty() && guard < 10) {
            runCurrent()
            guard++
        }

        assertEquals(
            "the sink must be called while the state is Inserting",
            DictationState.Inserting,
            sink.stateAtInsert
        )
        assertEquals(listOf("x"), sink.inserted)

        runCurrent()
        assertEquals(DictationState.Idle, subject.state.value)
    }

    // ---- Leading space ----------------------------------------------------

    @Test
    fun `leading space is added when the previous char is a letter`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val sink = FakeSink(beforeCursor = 'a')
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("hello")), null, sink, clock, this, dispatcher)

        dictate(subject, clock)
        runCurrent()

        assertEquals(listOf(" hello"), sink.inserted)
    }

    @Test
    fun `no leading space at start of field or after punctuation`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val sink = FakeSink(beforeCursor = null)
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("hello")), null, sink, clock, this, dispatcher)

        dictate(subject, clock)
        runCurrent()
        assertEquals(listOf("hello"), sink.inserted)

        sink.beforeCursor = ' '
        dictate(subject, clock)
        runCurrent()
        assertEquals(listOf("hello", "hello"), sink.inserted)
    }

    // ---- Short recordings -------------------------------------------------

    @Test
    fun `recording under 300 ms is discarded without calling stt`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val stt = FakeStt()
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), stt, null, sink, clock, this, dispatcher)

        dictate(subject, clock, holdMs = 250L)
        runCurrent()

        assertEquals(0, stt.calls)
        assertTrue(sink.inserted.isEmpty())
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `a hold of exactly 300 ms is transcribed`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val stt = FakeStt(SttResult.Text("hi"))
        val subject = controller(FakeRecorder(), stt, null, FakeSink(), clock, this, dispatcher)

        dictate(subject, clock, holdMs = DictationController.MIN_RECORDING_MS)
        runCurrent()

        assertEquals(1, stt.calls)
    }

    // ---- Failure messages (timer not fired) -------------------------------

    @Test
    fun `stt failure shows an error then returns to idle after four seconds`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val stt = FakeStt(SttResult.Failure(SttFailure.Network))
        val subject = controller(FakeRecorder(), stt, null, FakeSink(), clock, this, dispatcher)

        dictate(subject, clock)
        // runCurrent(), not advanceUntilIdle(): the latter would skip through the
        // 4 s clear timer and leave Idle behind, hiding the message entirely.
        runCurrent()

        val shown = subject.state.value
        assertTrue("expected a message, got $shown", shown is DictationState.Message)
        assertEquals(UiMessage.NETWORK, (shown as DictationState.Message).message)

        // Still up just before 4 s.
        advanceTimeBy(3_999L)
        runCurrent()
        assertFalse(subject.state.value is DictationState.Idle)

        // Gone after 4 s.
        advanceTimeBy(2L)
        runCurrent()
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `stt timeout names the provider and clears after four seconds`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val stt = FakeStt(SttResult.Failure(SttFailure.Timeout))
        val subject = controller(FakeRecorder(), stt, null, FakeSink(), clock, this, dispatcher)

        dictate(subject, clock)
        runCurrent()

        val shown = subject.state.value
        assertTrue("expected a message, got $shown", shown is DictationState.Message)
        val message = shown as DictationState.Message
        assertEquals(UiMessage.TIMEOUT, message.message)
        // Brief 08: the status line names the provider, and it must not be the
        // "No internet" wording.
        assertEquals(SttProvider.DEFAULT.displayName, message.providerName)

        advanceTimeBy(3_999L)
        runCurrent()
        assertFalse(subject.state.value is DictationState.Idle)

        advanceTimeBy(2L)
        runCurrent()
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `http failure carries the status code`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val stt = FakeStt(SttResult.Failure(SttFailure.Http(503)))
        val subject = controller(FakeRecorder(), stt, null, FakeSink(), clock, this, dispatcher)

        dictate(subject, clock)
        runCurrent()

        val state = subject.state.value
        assertTrue("expected a message, got $state", state is DictationState.Message)
        val message = state as DictationState.Message
        assertEquals(UiMessage.HTTP_ERROR, message.message)
        assertEquals(503, message.httpCode)

        advanceTimeBy(4_001L)
        runCurrent()
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `empty transcript shows no speech then idle after one and a half seconds`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val stt = FakeStt(SttResult.Empty)
        val subject = controller(FakeRecorder(), stt, null, FakeSink(), clock, this, dispatcher)

        dictate(subject, clock)
        runCurrent()

        val state = subject.state.value
        assertTrue("expected a message, got $state", state is DictationState.Message)
        assertEquals(UiMessage.NO_SPEECH, (state as DictationState.Message).message)

        // 1.5 s for "No speech heard", not 4 s.
        advanceTimeBy(1_400L)
        runCurrent()
        assertFalse(subject.state.value is DictationState.Idle)

        advanceTimeBy(101L)
        runCurrent()
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `mic unavailable shows mic busy and never records`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val recorder = FakeRecorder(available = false)
        val subject = controller(recorder, FakeStt(), null, FakeSink(), clock, this, dispatcher)

        subject.onMicDown()
        runCurrent()

        val state = subject.state.value
        assertTrue("expected a message state, got $state", state is DictationState.Message)
        assertEquals(UiMessage.MIC_BUSY, (state as DictationState.Message).message)
        assertEquals(false, recorder.started)

        advanceTimeBy(4_001L)
        runCurrent()
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `mic permission missing shows the permission message`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val subject = controller(FakeRecorder(), FakeStt(), null, FakeSink(), clock, this, dispatcher)

        subject.onMicPermissionMissing()
        runCurrent()

        val state = subject.state.value
        assertTrue("expected a message, got $state", state is DictationState.Message)
        assertEquals(UiMessage.NO_MIC_PERMISSION, (state as DictationState.Message).message)
    }

    // ---- Clean-up ---------------------------------------------------------

    @Test
    fun `cleanup returning null falls back to the raw transcript`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val cleanup = FakeCleanup(output = null)
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("raw words")), cleanup, sink, clock, this, dispatcher)

        dictate(subject, clock)
        runCurrent()

        assertEquals(1, cleanup.calls)
        assertEquals(listOf("raw words"), sink.inserted)
    }

    @Test
    fun `cleanup that throws falls back to the raw transcript`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val cleanup = FakeCleanup(throwIt = true)
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("raw words")), cleanup, sink, clock, this, dispatcher)

        dictate(subject, clock)
        runCurrent()

        assertEquals(listOf("raw words"), sink.inserted)
    }

    @Test
    fun `cleanup output is used when present`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val cleanup = FakeCleanup(output = "polished words")
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("raw words")), cleanup, sink, clock, this, dispatcher)

        dictate(subject, clock)
        runCurrent()

        assertEquals(listOf("polished words"), sink.inserted)
    }

    // ---- Wrong field ------------------------------------------------------

    @Test
    fun `field change while transcribing keeps text as pending instead of inserting`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("kept text")), null, sink, clock, this, dispatcher)

        dictate(subject, clock)
        subject.onFieldChanged() // field changed before the result lands
        runCurrent()

        assertTrue(sink.inserted.isEmpty())
        val state = subject.state.value
        assertTrue("expected a message, got $state", state is DictationState.Message)
        val message = state as DictationState.Message
        assertEquals(UiMessage.TAP_TO_PASTE, message.message)
        assertEquals("kept text", message.pendingText)
    }

    @Test
    fun `tap to paste inserts the pending text`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("kept text")), null, sink, clock, this, dispatcher)

        dictate(subject, clock)
        subject.onFieldChanged()
        runCurrent()
        subject.onTapToPaste()
        runCurrent()

        assertEquals(listOf("kept text"), sink.inserted)
    }

    // ---- Language ---------------------------------------------------------

    @Test
    fun `selected language is passed to the stt client`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val stt = FakeStt(SttResult.Text("hi"))
        val subject = controller(
            FakeRecorder(), stt, null, FakeSink(), clock, this, dispatcher,
            language = { Language.THAI }
        )

        dictate(subject, clock)
        runCurrent()

        assertEquals(Language.THAI, stt.lastLanguage)
    }

    // ---- 120 s cap (spec 2.5) -------------------------------------------

    @Test
    fun `reaching the max duration transcribes without waiting for mic up`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val recorder = FakeRecorder(samples = ShortArray(1600) { 100 }, maxDurationMs = 1_000L)
        val stt = FakeStt(SttResult.Text("long take"))
        val sink = FakeSink()
        val subject = controller(recorder, stt, null, sink, clock, this, dispatcher)

        subject.onMicDown()
        assertTrue(subject.state.value is DictationState.Recording)

        // The recorder reports it hit the cap; the level-poll loop must notice on its
        // next 60 ms tick.
        recorder.elapsedMs = 1_000L
        advanceTimeBy(DictationController.MIN_RECORDING_MS) // one poll tick, well under 4 s
        runCurrent()

        assertEquals(1, stt.calls)
        assertEquals(listOf("long take"), sink.inserted)
        assertEquals(1, recorder.stopCalls)

        // The finger is still on the key; the real ACTION_UP must change nothing.
        subject.onMicUp()
        runCurrent()

        assertEquals(1, stt.calls)
        assertEquals(listOf("long take"), sink.inserted)
        assertEquals(1, recorder.stopCalls)
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `below the max duration the cap does not fire`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val recorder = FakeRecorder(maxDurationMs = 1_000L)
        val stt = FakeStt(SttResult.Text("hi"))
        val subject = controller(recorder, stt, null, FakeSink(), clock, this, dispatcher)

        subject.onMicDown()
        recorder.elapsedMs = 999L
        advanceTimeBy(500L) // several poll ticks
        runCurrent()

        assertEquals(0, stt.calls)
        assertTrue(subject.state.value is DictationState.Recording)

        dictate(subject, clock, holdMs = 1_000L)
        runCurrent()
        assertEquals(1, stt.calls)
    }

    // ---- Pure helper ------------------------------------------------------

    @Test
    fun `leading space rule ignores non alphanumeric characters`() {
        assertEquals(true, DictationController.textShouldGetLeadingSpace("hi", 'a'))
        assertEquals(true, DictationController.textShouldGetLeadingSpace("hi", '5'))
        assertEquals(false, DictationController.textShouldGetLeadingSpace("hi", ' '))
        assertEquals(false, DictationController.textShouldGetLeadingSpace("hi", '.'))
        assertEquals(false, DictationController.textShouldGetLeadingSpace("hi", null))
        assertEquals(false, DictationController.textShouldGetLeadingSpace("", 'a'))
    }
}
