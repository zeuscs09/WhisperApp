package com.game.whisper.core

import com.game.whisper.audio.AudioRecorder
import com.game.whisper.stt.SttClient
import com.game.whisper.stt.SttFailure
import com.game.whisper.stt.SttResult
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class DictationControllerTest {

    private class FakeRecorder(
        var available: Boolean = true,
        var samples: ShortArray = ShortArray(1600) { 100 }
    ) : AudioRecorder {
        override var level: Float = 0f
        override var elapsedMs: Long = 0L
        var started: Boolean = false
        var stopped: Boolean = false

        override fun start(): Boolean {
            started = available
            return available
        }

        override fun stop(): ShortArray {
            stopped = true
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
        scope: kotlinx.coroutines.CoroutineScope,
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

    @Test
    fun `happy path moves recording to transcribing to inserting to idle`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(0L)
        val recorder = FakeRecorder()
        val stt = FakeStt(SttResult.Text("สวัสดี"))
        val sink = FakeSink()
        val subject = controller(recorder, stt, null, sink, clock, this, dispatcher)

        subject.onMicDown()
        assertTrue(subject.state.value is DictationState.Recording)
        clock.current = 1_000L
        subject.onMicUp()
        advanceUntilIdle()

        assertEquals(listOf("สวัสดี"), sink.inserted)
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `leading space is added when the previous char is a letter`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val sink = FakeSink(beforeCursor = 'a')
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("hello")), null, sink, FakeClock(), this, dispatcher)

        subject.onMicDown()
        subject.onMicUp()
        advanceUntilIdle()

        assertEquals(listOf(" hello"), sink.inserted)
    }

    @Test
    fun `no leading space at start of field or after punctuation`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val sink = FakeSink(beforeCursor = null)
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("hello")), null, sink, FakeClock(), this, dispatcher)

        subject.onMicDown()
        subject.onMicUp()
        advanceUntilIdle()
        assertEquals(listOf("hello"), sink.inserted)

        sink.beforeCursor = ' '
        subject.onMicDown()
        subject.onMicUp()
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

        subject.onMicDown()
        clock.current = 250L
        subject.onMicUp()
        advanceUntilIdle()

        assertEquals(0, stt.calls)
        assertTrue(sink.inserted.isEmpty())
        assertEquals(DictationState.Idle, subject.state.value)
    }

    @Test
    fun `stt failure shows an error then returns to idle after four seconds`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val stt = FakeStt(SttResult.Failure(SttFailure.Network))
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), stt, null, sink, FakeClock(), this, dispatcher)

        subject.onMicDown()
        subject.onMicUp()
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
        val stt = FakeStt(SttResult.Failure(SttFailure.Http(503)))
        val subject = controller(FakeRecorder(), stt, null, FakeSink(), FakeClock(), this, dispatcher)

        subject.onMicDown()
        subject.onMicUp()
        advanceUntilIdle()

        val state = subject.state.value as DictationState.Message
        assertEquals(UiMessage.HTTP_ERROR, state.message)
        assertEquals(503, state.httpCode)
    }

    @Test
    fun `empty transcript shows no speech then idle after one and a half seconds`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val stt = FakeStt(SttResult.Empty)
        val subject = controller(FakeRecorder(), stt, null, FakeSink(), FakeClock(), this, dispatcher)

        subject.onMicDown()
        subject.onMicUp()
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
        val cleanup = FakeCleanup(output = null)
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("raw words")), cleanup, sink, FakeClock(), this, dispatcher)

        subject.onMicDown()
        subject.onMicUp()
        advanceUntilIdle()

        assertEquals(1, cleanup.calls)
        assertEquals(listOf("raw words"), sink.inserted)
    }

    @Test
    fun `cleanup that throws falls back to the raw transcript`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val cleanup = FakeCleanup(throwIt = true)
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("raw words")), cleanup, sink, FakeClock(), this, dispatcher)

        subject.onMicDown()
        subject.onMicUp()
        advanceUntilIdle()

        assertEquals(listOf("raw words"), sink.inserted)
    }

    @Test
    fun `cleanup output is used when present`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val cleanup = FakeCleanup(output = "polished words")
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("raw words")), cleanup, sink, FakeClock(), this, dispatcher)

        subject.onMicDown()
        subject.onMicUp()
        advanceUntilIdle()

        assertEquals(listOf("polished words"), sink.inserted)
    }

    @Test
    fun `field change while transcribing keeps text as pending instead of inserting`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("kept text")), null, sink, FakeClock(), this, dispatcher)

        subject.onMicDown()
        subject.onMicUp()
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
        val sink = FakeSink()
        val subject = controller(FakeRecorder(), FakeStt(SttResult.Text("kept text")), null, sink, FakeClock(), this, dispatcher)

        subject.onMicDown()
        subject.onMicUp()
        subject.onFieldChanged()
        advanceUntilIdle()
        subject.onTapToPaste()

        assertEquals(listOf("kept text"), sink.inserted)
    }

    @Test
    fun `mic unavailable shows mic busy and never records`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val recorder = FakeRecorder(available = false)
        val subject = controller(recorder, FakeStt(), null, FakeSink(), FakeClock(), this, dispatcher)

        subject.onMicDown()
        advanceUntilIdle()

        val state = subject.state.value as DictationState.Message
        assertEquals(UiMessage.MIC_BUSY, state.message)
    }

    @Test
    fun `mic permission missing shows the permission message`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val subject = controller(FakeRecorder(), FakeStt(), null, FakeSink(), FakeClock(), this, dispatcher)

        subject.onMicPermissionMissing()
        val state = subject.state.value as DictationState.Message
        assertEquals(UiMessage.NO_MIC_PERMISSION, state.message)
    }

    @Test
    fun `selected language is passed to the stt client`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val stt = FakeStt(SttResult.Text("hi"))
        val subject = controller(
            FakeRecorder(), stt, null, FakeSink(), FakeClock(), this, dispatcher,
            language = { Language.THAI }
        )

        subject.onMicDown()
        subject.onMicUp()
        advanceUntilIdle()

        assertEquals(Language.THAI, stt.lastLanguage)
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
