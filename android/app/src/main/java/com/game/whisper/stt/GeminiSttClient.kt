package com.game.whisper.stt

import com.game.whisper.core.Language
import java.io.IOException
import java.net.SocketTimeoutException
import java.util.Base64
import kotlin.coroutines.cancellation.CancellationException

/**
 * Google Gemini audio transcription, mirroring the Mac app's `GeminiAudioAPI`.
 *
 * `POST https://generativelanguage.googleapis.com/v1beta/models/<model>:generateContent`
 * with the key in the `x-goog-api-key` header — never in the URL, never logged and
 * never included in a failure message.
 *
 * The body is built by hand through [JsonEscape] because `org.json` is stubbed in
 * JVM tests; responses are read with [MiniJson] for the same reason.
 */
class GeminiSttClient(
    private val transport: HttpTransport,
    private val keyProvider: () -> String?,
    private val modelId: () -> String
) : SttClient {

    override suspend fun transcribe(wav: ByteArray, language: Language): SttResult {
        val key = keyProvider()?.trim()
        if (key.isNullOrEmpty()) {
            return SttResult.Failure(SttFailure.MissingKey)
        }

        val model = modelId().ifBlank { DEFAULT_MODEL }
        val request = GeminiRequest.build(
            apiKey = key,
            model = model,
            wav = wav,
            language = language
        )

        val response = try {
            transport.post(
                url = request.url,
                headers = request.headers,
                body = request.body,
                connectTimeoutMs = CONNECT_TIMEOUT_MS,
                readTimeoutMs = READ_TIMEOUT_MS
            )
        } catch (e: CancellationException) {
            throw e
        } catch (e: SocketTimeoutException) {
            // Brief 08: a timeout is not "no internet". Connect timeouts land here
            // too, and "took too long" is true for both.
            return SttResult.Failure(SttFailure.Timeout)
        } catch (e: IOException) {
            return SttResult.Failure(SttFailure.Network)
        }

        return mapResponse(response)
    }

    private fun mapResponse(response: HttpResponse): SttResult {
        val bodyText = String(response.body, Charsets.UTF_8)
        val lower = bodyText.lowercase()

        if (response.code !in 200..299) {
            // Billing wording wins over the status code: the owner's real case is a
            // 403 PERMISSION_DENIED carrying "issues with your billing account".
            if (lower.contains("billing")) {
                return SttResult.Failure(SttFailure.Quota)
            }
            return when (response.code) {
                400 -> if (lower.contains("api_key_invalid")) {
                    SttResult.Failure(SttFailure.KeyRejected)
                } else {
                    SttResult.Failure(SttFailure.Http(400))
                }
                401, 403 -> SttResult.Failure(SttFailure.KeyRejected)
                429 -> SttResult.Failure(SttFailure.RateLimited)
                else -> SttResult.Failure(SttFailure.Http(response.code))
            }
        }

        val root = MiniJson.parseObject(bodyText)
            ?: return SttResult.Failure(SttFailure.BadResponse)
        val candidates = root["candidates"] as? List<*>
            ?: return SttResult.Failure(SttFailure.BadResponse)

        val text = transcriptOf(candidates)
            ?: return SttResult.Failure(SttFailure.BadResponse)
        val trimmed = text.trim()
        return if (trimmed.isEmpty()) SttResult.Empty else SttResult.Text(trimmed)
    }

    /**
     * Joins `candidates[0].content.parts[*].text`. Returns an empty string when the
     * candidate has no parts (a silent take), and null only when the shape is wrong.
     */
    private fun transcriptOf(candidates: List<*>): String? {
        val first = candidates.firstOrNull() as? Map<*, *> ?: return ""
        val content = first["content"] as? Map<*, *> ?: return ""
        val parts = content["parts"] as? List<*> ?: return ""
        val builder = StringBuilder()
        for (part in parts) {
            val textPart = (part as? Map<*, *>)?.get("text") as? String ?: continue
            builder.append(textPart)
        }
        return builder.toString()
    }

    companion object {
        const val ENDPOINT_PREFIX: String =
            "https://generativelanguage.googleapis.com/v1beta/models/"
        const val DEFAULT_MODEL: String = "gemini-3.5-flash"
        const val CONNECT_TIMEOUT_MS: Int = 15_000
        const val READ_TIMEOUT_MS: Int = 60_000

        /**
         * The Mac app's `transcriptionPrompt(language:)`, English, with the language
         * hint for each mode. The dictionary context is left out: Android has none.
         */
        fun transcriptionPrompt(language: Language): String {
            val hint = when (language) {
                Language.THAI ->
                    "The primary language is Thai, with possible English words and technical terms."
                Language.ENGLISH ->
                    "The primary language is English, with possible words from other languages."
                Language.AUTO ->
                    "The speaker may use Thai and English in the same utterance."
            }
            return "Transcribe the audio verbatim. Preserve Thai and English code-switching exactly as spoken.\n" +
                "Do not translate, summarize, answer, or explain. Return only the transcription.\n" +
                hint
        }

        /** Base64 of the WAV bytes, using the JDK encoder (API 26+). */
        fun encodeAudio(wav: ByteArray): String = Base64.getEncoder().encodeToString(wav)
    }
}

/** A fully built Gemini request: URL, headers and body are produced together. */
data class GeminiHttpRequest(
    val url: String,
    val headers: Map<String, String>,
    val body: ByteArray
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is GeminiHttpRequest) return false
        return url == other.url && headers == other.headers && body.contentEquals(other.body)
    }

    override fun hashCode(): Int {
        var result = url.hashCode()
        result = 31 * result + headers.hashCode()
        result = 31 * result + body.contentHashCode()
        return result
    }
}

/** Builds the Gemini `generateContent` request (split out so tests can inspect it). */
object GeminiRequest {

    fun build(
        apiKey: String,
        model: String,
        wav: ByteArray,
        language: Language
    ): GeminiHttpRequest {
        val url = GeminiSttClient.ENDPOINT_PREFIX + model + ":generateContent"
        val prompt = GeminiSttClient.transcriptionPrompt(language)
        val audio = GeminiSttClient.encodeAudio(wav)

        val body = """{"contents":[{"role":"user","parts":[""" +
            """{"text":"${JsonEscape.escape(prompt)}"},""" +
            """{"inline_data":{"mime_type":"audio/wav","data":"$audio"}}""" +
            """]}],"generationConfig":{"thinkingConfig":{"thinkingLevel":"minimal"}}}"""

        val headers = mapOf(
            "Content-Type" to "application/json",
            "x-goog-api-key" to apiKey
        )
        return GeminiHttpRequest(url, headers, body.toByteArray(Charsets.UTF_8))
    }
}
