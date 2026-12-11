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

    /**
     * An STT client that suspends until the test calls [release]. With an immediately
     * returning client the controller's whole `Transcribing → Inserting → Idle` chain
     * runs inside one `runCurrent()`, so a test could never stand inside "transcribing"
     * to tap there (NOTES.md, brief 09 timing rule 2). The request counts as a call the
     * moment [transcribe] starts.
     */
    private class HoldingStt : SttClient {
        var calls: Int = 0
        private var waiter: kotlinx.coroutines.CompletableDeferred<SttResult>? = null

        override suspend fun transcribe(wav: ByteArray, language: Language): SttResult {
            calls++
            val deferred = kotlinx.coroutines.CompletableDeferred<SttResult>()
            waiter = deferred
            return deferred.await()
        }

        fun release(result: SttResult) {
            waiter?.complete(result)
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
     * Tap to start, let [holdMs] pass, tap to stop (brief 12: one gesture, two taps).
     * Every test that expects a transcription must go through here: the production
     * controller discards a take shorter than [DictationController.MIN_RECORDING_MS], so
     * a fake clock that never moves would silently exercise the discard path instead.
     */
    private fun dictate(
        subject: DictationController,
        clock: FakeClock,
        holdMs: Long = 1_000L
    ) {
        subject.onMicTap()
        clock.current += holdMs
        subject.onMicTap()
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

        subject.onMicTap()
        assertEquals(
            "after the first tap",
            listOf("Idle", "Recording"),
            seen.sequence()
        )

        clock.current += 1_000L
        subject.onMicTap()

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

        subject.onMicTap()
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

        subject.onMicTap()
        assertTrue(subject.state.value is DictationState.Recording)

        // The recorder reports it hit the cap; the level-poll loop must notice on its
        // next 60 ms tick.
        recorder.elapsedMs = 1_000L
        // A real 300 ms wait moves the app clock with it; the fake clock must too, or
        // `finishRecording` (which reads `clock.nowMs() - recordingStartedAtMs` to apply
        // the 300 ms minimum) could never see a long take. (The cap path itself skips
        // that check, but the clock must match reality for the *next* take's rules.)
        clock.current += 300L
        advanceTimeBy(DictationController.MIN_RECORDING_MS) // one poll tick, well under 4 s
        runCurrent()

        assertEquals(1, stt.calls)
        assertEquals(listOf("long take"), sink.inserted)
        assertEquals(1, recorder.stopCalls)
        assertEquals("the cap ends the take by itself, no tap needed", DictationState.Idle, subject.state.value)

        // The owner taps after the cap already ended the take. The tap is NOT "stop"
        // (nothing is recording) and must not disturb the delivered transcript: it just
        // starts the next take, exactly like a tap on an idle keyboard (brief 12).
        subject.onMicTap()
        runCurrent()
        assertTrue("a tap on an idle controller starts a new take", subject.state.value is DictationState.Recording)
        assertEquals("the first transcript stays typed once", listOf("long take"), sink.inserted)
        assertEquals("no second client call", 1, stt.calls)
    }

    @Test
    fun `below the max duration the cap does not fire`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val recorder = FakeRecorder(maxDurationMs = 1_000L)
        val stt = FakeStt(SttResult.Text("hi"))
        val subject = controller(recorder, stt, null, FakeSink(), clock, this, dispatcher)

        subject.onMicTap()
        recorder.elapsedMs = 999L
        clock.current += 500L // a real wait moves the app clock with the poll ticks
        advanceTimeBy(500L) // several poll ticks
        runCurrent()

        assertEquals(0, stt.calls)
        assertTrue(subject.state.value is DictationState.Recording)

        // `dictate` taps to stop; it moves the fake clock by `holdMs`. The recorder is
        // still at 999 ms elapsed, so the cap has not fired and the tap stops it.
        dictate(subject, clock, holdMs = 1_000L)
        runCurrent()
        assertEquals(1, stt.calls)
    }

    // ---- Brief 12: tap to talk, tap to stop ------------------------------

    @Test
    fun `a tap starts recording and the second tap stops it and transcribes`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val recorder = FakeRecorder()
        val stt = FakeStt(SttResult.Text("tap tap"))
        val sink = FakeSink()
        val subject = controller(recorder, stt, null, sink, clock, this, dispatcher)
        sink.stateProvider = { subject.state.value }

        subject.onMicTap()
        assertEquals(DictationState.Recording(0f), subject.state.value)
        assertEquals(true, recorder.started)
        assertEquals(0, recorder.stopCalls)

        clock.current += 1_000L
        subject.onMicTap()

        var guard = 0
        while (sink.inserted.isEmpty() && guard < 10) {
            runCurrent()
            guard++
        }
        runCurrent()

        assertEquals(1, recorder.stopCalls)
        assertEquals(1, stt.calls)
        assertEquals(listOf("tap tap"), sink.inserted)
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `a tap while transcribing is ignored`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val recorder = FakeRecorder()
        // The client holds the request open until the test releases it, so the controller
        // is provably mid-transcription when the taps arrive (see NOTES.md: with a client
        // that returns without suspending, the drain runs the whole chain in one step).
        val stt = HoldingStt()
        val sink = FakeSink()
        val subject = controller(recorder, stt, null, sink, clock, this, dispatcher)

        subject.onMicTap()
        clock.current += 1_000L
        subject.onMicTap()

        runCurrent()
        assertEquals("the take must be with the provider now", DictationState.Transcribing, subject.state.value)

        // Tap while Transcribing: ignored — no new take, no cancellation.
        subject.onMicTap()
        subject.onMicTap()
        runCurrent()

        assertEquals(DictationState.Transcribing, subject.state.value)
        assertEquals("one transcription, never a second take", 1, stt.calls)
        assertEquals("the mic was not reopened", 1, recorder.stopCalls)

        stt.release(SttResult.Text("once"))
        var guard = 0
        while (sink.inserted.isEmpty() && guard < 10) {
            runCurrent()
            guard++
        }
        runCurrent()

        assertEquals(1, stt.calls)
        assertEquals(listOf("once"), sink.inserted)
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `cancel recording stops the recorder, never calls stt and ends idle`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val recorder = FakeRecorder()
        val stt = FakeStt(SttResult.Text("never"))
        val sink = FakeSink()
        val subject = controller(recorder, stt, null, sink, clock, this, dispatcher)

        subject.onMicTap()
        clock.current += 1_000L
        assertTrue(subject.state.value is DictationState.Recording)

        subject.cancelRecording()
        assertEquals(DictationState.Idle, subject.state.value)
        assertEquals("the recorder must be stopped (the mic closes)", 1, recorder.stopCalls)

        // Nothing runs afterwards: no transcription, nothing inserted, and the level
        // job is gone (a cancelled take must not keep publishing Recording levels).
        // `runCurrent()` and not `advanceUntilIdle()`: if the take were (wrongly) still
        // open, advancing time would run it into the 120 s cap, transcribe, and the
        // `stt.calls == 0` assertion would never be reached.
        runCurrent()
        assertEquals(0, stt.calls)
        assertTrue(sink.inserted.isEmpty())
        assertTrue(
            "the level job must not republish Recording after a cancel, got ${subject.state.value}",
            subject.state.value is DictationState.Idle
        )
    }

    @Test
    fun `cancel recording during a transcription does not cancel the in-flight result`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val recorder = FakeRecorder()
        val stt = HoldingStt()
        val sink = FakeSink()
        val subject = controller(recorder, stt, null, sink, clock, this, dispatcher)

        subject.onMicTap()
        clock.current += 1_000L
        subject.onMicTap()
        runCurrent()
        assertEquals("the take must be with the provider now", DictationState.Transcribing, subject.state.value)

        // The take is already with the provider: cancelRecording must not throw that
        // transcription away (only a Recording take can be cancelled).
        subject.cancelRecording()
        runCurrent()

        assertEquals("cancelling must not end a transcription", DictationState.Transcribing, subject.state.value)

        stt.release(SttResult.Text("kept"))
        var guard = 0
        while (sink.inserted.isEmpty() && guard < 10) {
            runCurrent()
            guard++
        }
        runCurrent()

        assertEquals(1, stt.calls)
        assertEquals(listOf("kept"), sink.inserted)
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `cancel recording when idle does nothing`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val recorder = FakeRecorder()
        val subject = controller(recorder, FakeStt(), null, FakeSink(), FakeClock(0L), this, dispatcher)

        subject.cancelRecording()
        subject.cancelRecording()
        runCurrent()

        assertEquals("idle cancel must not touch the recorder", 0, recorder.stopCalls)
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `a tap after the cap does not break the transcription`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val recorder = FakeRecorder(maxDurationMs = 1_000L)
        val stt = HoldingStt()
        val sink = FakeSink()
        val subject = controller(recorder, stt, null, sink, clock, this, dispatcher)

        subject.onMicTap()
        recorder.elapsedMs = 1_000L
        clock.current += DictationController.MIN_RECORDING_MS
        advanceTimeBy(DictationController.MIN_RECORDING_MS)
        runCurrent()
        // The cap stopped and sent the take, and the client now holds it open.
        assertEquals(1, stt.calls)
        assertEquals(DictationState.Transcribing, subject.state.value)

        // Tap while the capped take is transcribing: ignored, no second take and no
        // second client call; the transcript still lands exactly once.
        subject.onMicTap()
        runCurrent()
        assertEquals(1, stt.calls)
        assertEquals(1, recorder.stopCalls)

        stt.release(SttResult.Text("capped"))
        var guard = 0
        while (sink.inserted.isEmpty() && guard < 10) {
            runCurrent()
            guard++
        }
        runCurrent()

        assertEquals(1, stt.calls)
        assertEquals(listOf("capped"), sink.inserted)
        assertEquals(1, recorder.stopCalls)
        assertEquals(DictationState.Idle, subject.state.value)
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
