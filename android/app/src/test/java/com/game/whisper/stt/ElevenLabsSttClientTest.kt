package com.game.whisper.stt

import com.game.whisper.core.Language
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

class ElevenLabsSttClientTest {

    private class FakeTransport(
        private val response: HttpResponse? = null,
        private val throwIo: IOException? = null
    ) : HttpTransport {
        var lastUrl: String? = null
        var lastHeaders: Map<String, String> = emptyMap()
        var lastBody: ByteArray? = null
        var lastConnectTimeout: Int = -1
        var lastReadTimeout: Int = -1
        var callCount: Int = 0

        override fun post(
            url: String,
            headers: Map<String, String>,
            body: ByteArray,
            connectTimeoutMs: Int,
            readTimeoutMs: Int
        ): HttpResponse {
            callCount++
            lastUrl = url
            lastHeaders = headers
            lastBody = body
            lastConnectTimeout = connectTimeoutMs
            lastReadTimeout = readTimeoutMs
            throwIo?.let { throw it }
            return response ?: HttpResponse(500, ByteArray(0))
        }

        fun bodyText(): String = String(lastBody ?: ByteArray(0), Charsets.UTF_8)
    }

    private fun client(
        transport: HttpTransport,
        key: String? = "test-key",
        model: String = ElevenLabsRequest.DEFAULT_MODEL
    ) = ElevenLabsSttClient(transport, { key }, { model })

    private val wav = byteArrayOf(0x52, 0x49, 0x46, 0x46, 0x01, 0x00)

    // ---- Request building -------------------------------------------------

    @Test
    fun `posts to the spec endpoint with the key header and timeouts`() = runTest {
        val transport = FakeTransport(HttpResponse(200, """{"text":"hi"}""".toByteArray()))
        client(transport).transcribe(wav, Language.AUTO)

        assertEquals("https://api.elevenlabs.io/v1/speech-to-text", transport.lastUrl)
        assertEquals("test-key", transport.lastHeaders["xi-api-key"])
        assertEquals(15_000, transport.lastConnectTimeout)
        assertEquals(60_000, transport.lastReadTimeout)
        val contentType = transport.lastHeaders["Content-Type"]
        assertNotNull(contentType)
        if (contentType != null) {
            assertTrue(contentType.startsWith("multipart/form-data; boundary="))
        }
    }

    @Test
    fun `body carries model id tag flag and the wav file part`() = runTest {
        val transport = FakeTransport(HttpResponse(200, """{"text":"hi"}""".toByteArray()))
        client(transport).transcribe(wav, Language.AUTO)
        val body = transport.bodyText()

        assertTrue(body.contains("name=\"model_id\""))
        assertTrue(body.contains(ElevenLabsRequest.DEFAULT_MODEL))
        assertTrue(body.contains("name=\"tag_audio_events\""))
        assertTrue(body.contains("false"))
        assertTrue(body.contains("filename=\"audio.wav\""))
        assertTrue(body.contains("Content-Type: audio/wav"))
        assertTrue(body.trimEnd().endsWith("--"))
    }

    @Test
    fun `audio bytes appear verbatim in the body`() = runTest {
        val transport = FakeTransport(HttpResponse(200, """{"text":"hi"}""".toByteArray()))
        client(transport).transcribe(wav, Language.AUTO)
        val body = transport.lastBody
        assertNotNull(body)

        val bodyBytes = body ?: ByteArray(0)
        var found = false
        for (i in 0..(bodyBytes.size - wav.size)) {
            if (bodyBytes.copyOfRange(i, i + wav.size).contentEquals(wav)) {
                found = true
                break
            }
        }
        assertTrue(found)
    }

    @Test
    fun `language code is tha for thai`() = runTest {
        val transport = FakeTransport(HttpResponse(200, """{"text":"hi"}""".toByteArray()))
        client(transport).transcribe(wav, Language.THAI)
        val body = transport.bodyText()
        assertTrue(body.contains("name=\"language_code\""))
        assertTrue(body.contains("tha"))
    }

    @Test
    fun `language code is eng for english`() = runTest {
        val transport = FakeTransport(HttpResponse(200, """{"text":"hi"}""".toByteArray()))
        client(transport).transcribe(wav, Language.ENGLISH)
        val body = transport.bodyText()
        assertTrue(body.contains("name=\"language_code\""))
        assertTrue(body.contains("eng"))
    }

    @Test
    fun `language field is omitted for auto`() = runTest {
        val transport = FakeTransport(HttpResponse(200, """{"text":"hi"}""".toByteArray()))
        client(transport).transcribe(wav, Language.AUTO)
        assertFalse(transport.bodyText().contains("language_code"))
    }

    @Test
    fun `model id falls back to the default when blank`() = runTest {
        val transport = FakeTransport(HttpResponse(200, """{"text":"hi"}""".toByteArray()))
        client(transport, model = "  ").transcribe(wav, Language.AUTO)
        assertTrue(transport.bodyText().contains(ElevenLabsRequest.DEFAULT_MODEL))
    }

    // ---- Missing key ------------------------------------------------------

    @Test
    fun `missing key makes no http call`() = runTest {
        val transport = FakeTransport(HttpResponse(200, """{"text":"hi"}""".toByteArray()))
        val result = client(transport, key = null).transcribe(wav, Language.AUTO)
        assertEquals(SttResult.Failure(SttFailure.MissingKey), result)
        assertEquals(0, transport.callCount)
    }

    @Test
    fun `blank key makes no http call`() = runTest {
        val transport = FakeTransport()
        val result = client(transport, key = "   ").transcribe(wav, Language.AUTO)
        assertEquals(SttResult.Failure(SttFailure.MissingKey), result)
        assertEquals(0, transport.callCount)
    }

    // ---- Success mapping --------------------------------------------------

    @Test
    fun `successful response returns trimmed text`() = runTest {
        val transport = FakeTransport(HttpResponse(200, """{"text":"  สวัสดี  "}""".toByteArray()))
        val result = client(transport).transcribe(wav, Language.THAI)
        assertEquals(SttResult.Text("สวัสดี"), result)
    }

    @Test
    fun `empty text is Empty not a failure`() = runTest {
        val transport = FakeTransport(HttpResponse(200, """{"text":"   "}""".toByteArray()))
        assertEquals(SttResult.Empty, client(transport).transcribe(wav, Language.AUTO))
    }

    // ---- Failure table ----------------------------------------------------

    @Test
    fun `401 maps to key rejected`() = runTest {
        val transport = FakeTransport(HttpResponse(401, "unauthorized".toByteArray()))
        assertEquals(
            SttResult.Failure(SttFailure.KeyRejected),
            client(transport).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `429 maps to rate limited`() = runTest {
        val transport = FakeTransport(HttpResponse(429, "slow down".toByteArray()))
        assertEquals(
            SttResult.Failure(SttFailure.RateLimited),
            client(transport).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `other status maps to http code`() = runTest {
        val transport = FakeTransport(HttpResponse(500, "boom".toByteArray()))
        assertEquals(
            SttResult.Failure(SttFailure.Http(500)),
            client(transport).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `quota wording on 400 maps to quota`() = runTest {
        val body = """{"detail":"You have exceeded your quota"}""".toByteArray()
        assertEquals(
            SttResult.Failure(SttFailure.Quota),
            client(FakeTransport(HttpResponse(400, body))).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `quota wording on 429 maps to quota not rate limited`() = runTest {
        val body = "insufficient credits".toByteArray()
        assertEquals(
            SttResult.Failure(SttFailure.Quota),
            client(FakeTransport(HttpResponse(429, body))).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `billing wording on any status maps to quota`() = runTest {
        val body = "update your billing details".toByteArray()
        assertEquals(
            SttResult.Failure(SttFailure.Quota),
            client(FakeTransport(HttpResponse(402, body))).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `quota wording on a 2xx transcript is not a failure`() = runTest {
        // The transcript itself may contain "credit card payment"; that must reach the user.
        val body = """{"text":"pay with my credit card payment"}""".toByteArray()
        assertEquals(
            SttResult.Text("pay with my credit card payment"),
            client(FakeTransport(HttpResponse(200, body))).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `billing wording on a 2xx transcript is not a failure`() = runTest {
        val body = """{"text":"send the billing invoice"}""".toByteArray()
        assertEquals(
            SttResult.Text("send the billing invoice"),
            client(FakeTransport(HttpResponse(200, body))).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `socket timeout maps to timeout, not network`() = runTest {
        val transport = FakeTransport(throwIo = java.net.SocketTimeoutException("Read timed out"))
        assertEquals(
            SttResult.Failure(SttFailure.Timeout),
            client(transport).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `io exception maps to network`() = runTest {
        val transport = FakeTransport(throwIo = IOException("no route"))
        assertEquals(
            SttResult.Failure(SttFailure.Network),
            client(transport).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `unparseable 2xx body maps to bad response`() = runTest {
        val transport = FakeTransport(HttpResponse(200, "not json".toByteArray()))
        assertEquals(
            SttResult.Failure(SttFailure.BadResponse),
            client(transport).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `the key never appears in the header map values other than xi-api-key`() = runTest {
        val transport = FakeTransport(HttpResponse(200, """{"text":"hi"}""".toByteArray()))
        client(transport).transcribe(wav, Language.AUTO)
        val occurrences = transport.lastHeaders.filter { it.value.contains("test-key") }.keys
        assertEquals(setOf("xi-api-key"), occurrences)
    }

    @Test
    fun `failure equality is structural`() {
        assertEquals(SttFailure.Http(404), SttFailure.Http(404))
        assertTrue(SttFailure.Http(404) != SttFailure.Http(500))
    }
}
