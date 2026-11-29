package com.game.whisper.core

import com.game.whisper.audio.AudioRecorder
import com.game.whisper.stt.SttClient
import com.game.whisper.stt.SttFailure
import com.game.whisper.stt.SttResult
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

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
        override fun insert(text: String) {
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
        stt = stt,
        cleanup = cleanup,
        textSink = sink,
        scope = scope,
        clock = clock,
        language = language,
        ioDispatcher = dispatcher
    )

    /**
     * Press, hold past the 300 ms minimum, release. Every test that expects a
     * transcription must go through here: the production controller discards a
     * take shorter than [DictationController.MIN_RECORDING_MS], so a fake clock
     * that never moves would silently exercise the discard path instead.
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

    @Test
    fun `happy path visits recording then transcribing then inserting then idle`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val stt = FakeStt(SttResult.Text("สวัสดี"))
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), stt, null, sink, clock, this, dispatcher)

        // Step the scheduler by hand so each intermediate state is observable.
        subject.onMicDown()
        assertTrue(
            "after mic down: ${subject.state.value}",
            subject.state.value is DictationState.Recording
        )

        clock.current += 1_000L
        subject.onMicUp()

        var guard = 0
        while (subject.state.value !is DictationState.Transcribing && guard < 50) {
            runCurrent()
            guard++
        }
        assertEquals(
            "after mic up: ${subject.state.value}",
            DictationState.Transcribing,
            subject.state.value
        )

        advanceUntilIdle()

        assertEquals(listOf("สวัสดี"), sink.inserted)
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `inserting state is published before the text goes into the sink`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("x")), null, sink, clock, this, dispatcher)

        dictate(subject, clock)

        // Drain queued dispatches one at a time until Inserting is published, then stop
        // right away so the state is still Inserting when we assert. Bounded so a bug
        // fails the assertion instead of hanging.
        var guard = 0
        while (subject.state.value !is DictationState.Inserting &&
            subject.state.value !is DictationState.Idle && guard < 50
        ) {
            runCurrent()
            guard++
        }

        assertEquals(DictationState.Inserting, subject.state.value)

        advanceUntilIdle()
        assertEquals(listOf("x"), sink.inserted)
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `leading space is added when the previous char is a letter`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val sink = FakeSink(beforeCursor = 'a')
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("hello")), null, sink, clock, this, dispatcher)

        dictate(subject, clock)
        advanceUntilIdle()

        assertEquals(listOf(" hello"), sink.inserted)
    }

    @Test
    fun `no leading space at start of field or after punctuation`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val sink = FakeSink(beforeCursor = null)
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("hello")), null, sink, clock, this, dispatcher)

        dictate(subject, clock)
        advanceUntilIdle()
        assertEquals(listOf("hello"), sink.inserted)

        sink.beforeCursor = ' '
        dictate(subject, clock)
        advanceUntilIdle()
        assertEquals(listOf("hello", "hello"), sink.inserted)
    }

    @Test
    fun `recording under 300 ms is discarded without calling stt`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val stt = FakeStt()
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), stt, null, sink, clock, this, dispatcher)

        dictate(subject, clock, holdMs = 250L)
        advanceUntilIdle()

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
        advanceUntilIdle()

        assertEquals(1, stt.calls)
    }

    @Test
    fun `stt failure shows an error then returns to idle after four seconds`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val stt = FakeStt(SttResult.Failure(SttFailure.Network))
        val subject = controller(FakeRecorder(), stt, null, FakeSink(), clock, this, dispatcher)

        dictate(subject, clock)
        advanceUntilIdle()

        val shown = subject.state.value
        assertTrue(shown is DictationState.Message)
        assertEquals(UiMessage.NETWORK, (shown as DictationState.Message).message)

        advanceTimeBy(4_100L)
        advanceUntilIdle()
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `http failure carries the status code`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val stt = FakeStt(SttResult.Failure(SttFailure.Http(503)))
        val subject = controller(FakeRecorder(), stt, null, FakeSink(), clock, this, dispatcher)

        dictate(subject, clock)
        advanceUntilIdle()

        val state = subject.state.value as DictationState.Message
        assertEquals(UiMessage.HTTP_ERROR, state.message)
        assertEquals(503, state.httpCode)
    }

    @Test
    fun `empty transcript shows no speech then idle after one and a half seconds`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val stt = FakeStt(SttResult.Empty)
        val subject = controller(FakeRecorder(), stt, null, FakeSink(), clock, this, dispatcher)

        dictate(subject, clock)
        advanceUntilIdle()

        val state = subject.state.value as DictationState.Message
        assertEquals(UiMessage.NO_SPEECH, state.message)

        advanceTimeBy(1_600L)
        advanceUntilIdle()
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `cleanup returning null falls back to the raw transcript`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val cleanup = FakeCleanup(output = null)
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("raw words")), cleanup, sink, clock, this, dispatcher)

        dictate(subject, clock)
        advanceUntilIdle()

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
        advanceUntilIdle()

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
        advanceUntilIdle()

        assertEquals(listOf("polished words"), sink.inserted)
    }

    @Test
    fun `field change while transcribing keeps text as pending instead of inserting`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("kept text")), null, sink, clock, this, dispatcher)

        dictate(subject, clock)
        subject.onFieldChanged() // field changed before the result lands
        advanceUntilIdle()

        assertTrue(sink.inserted.isEmpty())
        val state = subject.state.value as DictationState.Message
        assertEquals(UiMessage.TAP_TO_PASTE, state.message)
        assertEquals("kept text", state.pendingText)
    }

    @Test
    fun `tap to paste inserts the pending text`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("kept text")), null, sink, clock, this, dispatcher)

        dictate(subject, clock)
        subject.onFieldChanged()
        advanceUntilIdle()
        subject.onTapToPaste()

        assertEquals(listOf("kept text"), sink.inserted)
    }

    @Test
    fun `mic unavailable shows mic busy and never records`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val recorder = FakeRecorder(available = false)
        val subject = controller(recorder, FakeStt(), null, FakeSink(), clock, this, dispatcher)

        subject.onMicDown()
        advanceUntilIdle()

        val state = subject.state.value
        assertTrue("expected a message state, got $state", state is DictationState.Message)
        assertEquals(UiMessage.MIC_BUSY, (state as DictationState.Message).message)
        assertEquals(false, recorder.started)
    }

    @Test
    fun `mic permission missing shows the permission message`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val subject = controller(FakeRecorder(), FakeStt(), null, FakeSink(), clock, this, dispatcher)

        subject.onMicPermissionMissing()
        val state = subject.state.value as DictationState.Message
        assertEquals(UiMessage.NO_MIC_PERMISSION, state.message)
    }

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
        advanceUntilIdle()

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

        // The recorder reports it hit the cap; the level-poll loop must notice.
        recorder.elapsedMs = 1_000L
        advanceUntilIdle()

        assertEquals(1, stt.calls)
        assertEquals(listOf("long take"), sink.inserted)
        assertEquals(1, recorder.stopCalls)

        // The finger is still on the key; the real ACTION_UP must change nothing.
        subject.onMicUp()
        advanceUntilIdle()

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

        assertEquals(0, stt.calls)
        assertTrue(subject.state.value is DictationState.Recording)

        dictate(subject, clock, holdMs = 1_000L)
        advanceUntilIdle()
        assertEquals(1, stt.calls)
    }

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
