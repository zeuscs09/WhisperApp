package com.game.whisper.stt

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/**
 * [HttpTransport] on top of [HttpURLConnection] (no OkHttp, per spec 2.1).
 * Non-2xx bodies are read from [HttpURLConnection.getErrorStream] so the caller
 * can still inspect quota wording on a 400/429.
 */
class UrlConnectionTransport : HttpTransport {

    override fun post(
        url: String,
        headers: Map<String, String>,
        body: ByteArray,
        connectTimeoutMs: Int,
        readTimeoutMs: Int
    ): HttpResponse {
        val connection = (URL(url).openConnection() as HttpURLConnection)
        try {
            connection.requestMethod = "POST"
            connection.doOutput = true
            connection.connectTimeout = connectTimeoutMs
            connection.readTimeout = readTimeoutMs
            connection.useCaches = false
            connection.instanceFollowRedirects = true
            for ((name, value) in headers) {
                connection.setRequestProperty(name, value)
            }

            connection.setFixedLengthStreamingMode(body.size)
            connection.connect()
            connection.outputStream.use { out ->
                out.write(body)
                out.flush()
            }

            val code = connection.responseCode
            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val responseBody = readFully(stream)
            return HttpResponse(code, responseBody)
        } finally {
            connection.disconnect()
        }
    }

    private fun readFully(stream: java.io.InputStream?): ByteArray {
        if (stream == null) return ByteArray(0)
        return try {
            stream.use { input ->
                val buffer = ByteArrayOutputStream()
                val chunk = ByteArray(8 * 1024)
                while (true) {
                    val read = input.read(chunk)
                    if (read <= 0) break
                    buffer.write(chunk, 0, read)
                }
                buffer.toByteArray()
            }
        } catch (e: IOException) {
            throw e
        }
    }
}
