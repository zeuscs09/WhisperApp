package com.game.whisper.stt

import com.game.whisper.core.Language
import java.io.ByteArrayOutputStream

/** A fully built HTTP request: one object so headers and body share the boundary. */
data class MultipartRequest(
    val url: String,
    val headers: Map<String, String>,
    val body: ByteArray
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is MultipartRequest) return false
        return url == other.url && headers == other.headers && body.contentEquals(other.body)
    }

    override fun hashCode(): Int {
        var result = url.hashCode()
        result = 31 * result + headers.hashCode()
        result = 31 * result + body.contentHashCode()
        return result
    }
}

/**
 * Builds the exact multipart/form-data request for ElevenLabs Scribe (spec 2.4).
 * Split out of [ElevenLabsSttClient] so unit tests can assert on it byte for byte.
 *
 * The boundary is supplied by the caller so tests can use a fixed value.
 */
object ElevenLabsRequest {

    const val ENDPOINT: String = "https://api.elevenlabs.io/v1/speech-to-text"
    const val DEFAULT_MODEL: String = "scribe_v2"
    const val CONNECT_TIMEOUT_MS: Int = 15_000
    const val READ_TIMEOUT_MS: Int = 60_000

    private const val CRLF = "\r\n"

    fun build(
        apiKey: String,
        wav: ByteArray,
        modelId: String,
        language: Language,
        boundary: String
    ): MultipartRequest {
        val out = ByteArrayOutputStream()
        writeField(out, boundary, "model_id", modelId)
        val languageCode = language.elevenLabsCode
        if (languageCode != null) {
            writeField(out, boundary, "language_code", languageCode)
        }
        writeField(out, boundary, "tag_audio_events", "false")
        writeFile(out, boundary, wav)
        out.writeBytes(("--" + boundary + "--" + CRLF).toByteArray(Charsets.UTF_8))

        val headers = mapOf(
            "xi-api-key" to apiKey,
            "Accept" to "application/json",
            "Content-Type" to "multipart/form-data; boundary=$boundary"
        )
        return MultipartRequest(ENDPOINT, headers, out.toByteArray())
    }

    private fun writeField(out: ByteArrayOutputStream, boundary: String, name: String, value: String) {
        out.writeBytes(("--" + boundary + CRLF).toByteArray(Charsets.UTF_8))
        out.writeBytes(
            ("Content-Disposition: form-data; name=\"" + name + "\"" + CRLF + CRLF).toByteArray(Charsets.UTF_8)
        )
        out.writeBytes((value + CRLF).toByteArray(Charsets.UTF_8))
    }

    private fun writeFile(out: ByteArrayOutputStream, boundary: String, wav: ByteArray) {
        out.writeBytes(("--" + boundary + CRLF).toByteArray(Charsets.UTF_8))
        out.writeBytes(
            ("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"" + CRLF)
                .toByteArray(Charsets.UTF_8)
        )
        out.writeBytes(("Content-Type: audio/wav" + CRLF + CRLF).toByteArray(Charsets.UTF_8))
        out.writeBytes(wav)
        out.writeBytes(CRLF.toByteArray(Charsets.UTF_8))
    }
}
