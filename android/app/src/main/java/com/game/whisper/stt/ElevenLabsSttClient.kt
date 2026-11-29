package com.game.whisper.stt

import com.game.whisper.core.Language
import java.io.IOException
import java.net.SocketTimeoutException
import java.util.UUID
import kotlin.coroutines.cancellation.CancellationException

/**
 * ElevenLabs Scribe speech-to-text (spec 2.4).
 *
 * The API key is provided lazily on every call, never stored here, and is never
 * included in any failure, exception message, or log line.
 */
class ElevenLabsSttClient(
    private val transport: HttpTransport,
    private val keyProvider: () -> String?,
    private val modelId: () -> String
) : SttClient {

    override suspend fun transcribe(wav: ByteArray, language: Language): SttResult {
        val key = keyProvider()?.trim()
        if (key.isNullOrEmpty()) {
            return SttResult.Failure(SttFailure.MissingKey)
        }

        val boundary = "WhisperBoundary" + UUID.randomUUID().toString().replace("-", "")
        val request = ElevenLabsRequest.build(
            apiKey = key,
            wav = wav,
            modelId = modelId().ifBlank { ElevenLabsRequest.DEFAULT_MODEL },
            language = language,
            boundary = boundary
        )

        val response = try {
            transport.post(
                url = request.url,
                headers = request.headers,
                body = request.body,
                connectTimeoutMs = ElevenLabsRequest.CONNECT_TIMEOUT_MS,
                readTimeoutMs = ElevenLabsRequest.READ_TIMEOUT_MS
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

        // Quota wording only ever describes a failure. It must never be checked on a
        // 2xx response, where any word may legitimately appear in the transcript
        // itself ("pay with my credit card") — spec 2.4.
        if (response.code !in 200..299) {
            if (lower.contains("quota") ||
                lower.contains("credit") ||
                lower.contains("billing") ||
                lower.contains("payment")
            ) {
                return SttResult.Failure(SttFailure.Quota)
            }
            return when (response.code) {
                401 -> SttResult.Failure(SttFailure.KeyRejected)
                429 -> SttResult.Failure(SttFailure.RateLimited)
                else -> SttResult.Failure(SttFailure.Http(response.code))
            }
        }

        val text = TranscriptParser.extractText(bodyText)
            ?: return SttResult.Failure(SttFailure.BadResponse)

        val trimmed = text.trim()
        return if (trimmed.isEmpty()) SttResult.Empty else SttResult.Text(trimmed)
    }
}
