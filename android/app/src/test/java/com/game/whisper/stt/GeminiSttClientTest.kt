package com.game.whisper.stt

import com.game.whisper.core.Language
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException
import java.util.Base64

class GeminiSttClientTest {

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
        model: String = GeminiSttClient.DEFAULT_MODEL
    ) = GeminiSttClient(transport, { key }, { model })

    private val wav = byteArrayOf(0x52, 0x49, 0x46, 0x46, 0x00, 0x01)

    private fun ok(vararg parts: String): HttpResponse {
        val partsJson = parts.joinToString(",") { """{"text":"$it"}""" }
        val body = """{"candidates":[{"content":{"parts":[$partsJson]}}]}"""
        return HttpResponse(200, body.toByteArray())
    }

    private val billingBody = """
        {"error":{"code":403,"message":"PERMISSION_DENIED: There are issues with your billing account.
        Please visit the billing page.","status":"PERMISSION_DENIED"}}
    """.trimIndent()

    // ---- Request ----------------------------------------------------------

    @Test
    fun `url contains the model and the generate content path`() = runTest {
        val transport = FakeTransport(ok("hi"))
        client(transport, model = "gemini-3.5-flash").transcribe(wav, Language.AUTO)

        assertEquals(
            "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash:generateContent",
            transport.lastUrl
        )
        assertEquals(15_000, transport.lastConnectTimeout)
        assertEquals(60_000, transport.lastReadTimeout)
    }

    @Test
    fun `key travels in the x-goog-api-key header`() = runTest {
        val transport = FakeTransport(ok("hi"))
        client(transport).transcribe(wav, Language.AUTO)
        assertEquals("test-key", transport.lastHeaders["x-goog-api-key"])
        assertEquals("application/json", transport.lastHeaders["Content-Type"])
    }

    @Test
    fun `key never appears in the url or the body`() = runTest {
        val transport = FakeTransport(ok("hi"))
        client(transport, key = "super-secret-key").transcribe(wav, Language.AUTO)

        assertFalse(transport.lastUrl?.contains("super-secret-key") == true)
        assertFalse(transport.bodyText().contains("super-secret-key"))
        assertFalse(transport.bodyText().contains("key="))
    }

    @Test
    fun `body is valid json with prompt audio and thinking config`() = runTest {
        val transport = FakeTransport(ok("hi"))
        client(transport).transcribe(wav, Language.AUTO)
        val body = transport.bodyText()

        val root = MiniJson.parseObject(body)
        assertNotNull("body must parse as JSON: $body", root)

        val contents = root?.get("contents") as? List<*>
        val first = contents?.firstOrNull() as? Map<*, *>
        assertEquals("user", first?.get("role"))

        val parts = first?.get("parts") as? List<*>
        assertNotNull(parts)
        val textPart = parts?.get(0) as? Map<*, *>
        val prompt = textPart?.get("text") as? String
        assertNotNull(prompt)
        assertTrue(prompt?.contains("Transcribe the audio verbatim") == true)

        val audioPart = (parts?.get(1) as? Map<*, *>)?.get("inline_data") as? Map<*, *>
        assertEquals("audio/wav", audioPart?.get("mime_type"))
        assertEquals(Base64.getEncoder().encodeToString(wav), audioPart?.get("data"))

        val config = root?.get("generationConfig") as? Map<*, *>
        val thinking = config?.get("thinkingConfig") as? Map<*, *>
        assertEquals("minimal", thinking?.get("thinkingLevel"))
    }

    @Test
    fun `language hint differs for auto thai and english`() {
        val auto = GeminiSttClient.transcriptionPrompt(Language.AUTO)
        val thai = GeminiSttClient.transcriptionPrompt(Language.THAI)
        val english = GeminiSttClient.transcriptionPrompt(Language.ENGLISH)

        assertNotEquals(auto, thai)
        assertNotEquals(thai, english)
        assertTrue(auto.contains("Thai and English in the same utterance"))
        assertTrue(thai.contains("primary language is Thai"))
        assertTrue(english.contains("primary language is English"))
    }

    @Test
    fun `prompt hint in the body follows the requested language`() = runTest {
        val thaiTransport = FakeTransport(ok("hi"))
        client(thaiTransport).transcribe(wav, Language.THAI)
        assertTrue(thaiTransport.bodyText().contains("primary language is Thai"))
        assertFalse(thaiTransport.bodyText().contains("primary language is English"))
    }

    // ---- Success ----------------------------------------------------------

    @Test
    fun `joins text from multiple parts and trims`() = runTest {
        val transport = FakeTransport(ok("Hello ", "สวัสดี"))
        val result = client(transport).transcribe(wav, Language.AUTO)
        assertEquals(SttResult.Text("Hello สวัสดี"), result)
    }

    @Test
    fun `no candidates is Empty`() = runTest {
        val transport = FakeTransport(HttpResponse(200, """{"candidates":[]}""".toByteArray()))
        assertEquals(SttResult.Empty, client(transport).transcribe(wav, Language.AUTO))
    }

    @Test
    fun `candidate without parts is Empty`() = runTest {
        val body = """{"candidates":[{"content":{"role":"model"}}]}"""
        assertEquals(
            SttResult.Empty,
            client(FakeTransport(HttpResponse(200, body.toByteArray()))).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `whitespace only text is Empty`() = runTest {
        assertEquals(
            SttResult.Empty,
            client(FakeTransport(ok("   "))).transcribe(wav, Language.AUTO)
        )
    }

    // ---- Failures ---------------------------------------------------------

    @Test
    fun `missing key makes no http call`() = runTest {
        val transport = FakeTransport(ok("hi"))
        val result = client(transport, key = null).transcribe(wav, Language.AUTO)
        assertEquals(SttResult.Failure(SttFailure.MissingKey), result)
        assertEquals(0, transport.callCount)
    }

    @Test
    fun `blank key makes no http call`() = runTest {
        val transport = FakeTransport()
        assertEquals(
            SttResult.Failure(SttFailure.MissingKey),
            client(transport, key = "   ").transcribe(wav, Language.AUTO)
        )
        assertEquals(0, transport.callCount)
    }

    @Test
    fun `403 permission denied with billing wording maps to quota`() = runTest {
        // The exact case the owner hit on the Mac (2 Nov).
        val transport = FakeTransport(HttpResponse(403, billingBody.toByteArray()))
        assertEquals(
            SttResult.Failure(SttFailure.Quota),
            client(transport).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `billing wording on a 400 also maps to quota`() = runTest {
        val body = """{"error":{"message":"Your billing account is not active"}}"""
        assertEquals(
            SttResult.Failure(SttFailure.Quota),
            client(FakeTransport(HttpResponse(400, body.toByteArray()))).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `400 with API_KEY_INVALID maps to key rejected`() = runTest {
        val body = """{"error":{"code":400,"status":"INVALID_ARGUMENT","message":"API_KEY_INVALID"}}"""
        assertEquals(
            SttResult.Failure(SttFailure.KeyRejected),
            client(FakeTransport(HttpResponse(400, body.toByteArray()))).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `400 without a known marker maps to Http 400`() = runTest {
        val body = """{"error":{"message":"bad request"}}"""
        assertEquals(
            SttResult.Failure(SttFailure.Http(400)),
            client(FakeTransport(HttpResponse(400, body.toByteArray()))).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `401 maps to key rejected`() = runTest {
        assertEquals(
            SttResult.Failure(SttFailure.KeyRejected),
            client(FakeTransport(HttpResponse(401, "unauthorized".toByteArray()))).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `403 without billing wording maps to key rejected`() = runTest {
        val body = """{"error":{"status":"PERMISSION_DENIED","message":"API not enabled"}}"""
        assertEquals(
            SttResult.Failure(SttFailure.KeyRejected),
            client(FakeTransport(HttpResponse(403, body.toByteArray()))).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `429 maps to rate limited`() = runTest {
        assertEquals(
            SttResult.Failure(SttFailure.RateLimited),
            client(FakeTransport(HttpResponse(429, "slow down".toByteArray()))).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `other status maps to Http with the code`() = runTest {
        assertEquals(
            SttResult.Failure(SttFailure.Http(500)),
            client(FakeTransport(HttpResponse(500, "boom".toByteArray()))).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `io exception maps to network`() = runTest {
        assertEquals(
            SttResult.Failure(SttFailure.Network),
            client(FakeTransport(throwIo = IOException("no route"))).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `socket timeout maps to timeout, not network`() = runTest {
        assertEquals(
            SttResult.Failure(SttFailure.Timeout),
            client(FakeTransport(throwIo = java.net.SocketTimeoutException("Read timed out")))
                .transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `unparseable 2xx body maps to bad response`() = runTest {
        assertEquals(
            SttResult.Failure(SttFailure.BadResponse),
            client(FakeTransport(HttpResponse(200, "not json".toByteArray()))).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `2xx without a candidates key maps to bad response`() = runTest {
        assertEquals(
            SttResult.Failure(SttFailure.BadResponse),
            client(FakeTransport(HttpResponse(200, """{"ok":true}""".toByteArray()))).transcribe(wav, Language.AUTO)
        )
    }

    @Test
    fun `blank model falls back to the default`() = runTest {
        val transport = FakeTransport(ok("hi"))
        client(transport, model = "  ").transcribe(wav, Language.AUTO)
        assertTrue(transport.lastUrl?.contains("/models/gemini-3.5-flash:generateContent") == true)
    }
}
