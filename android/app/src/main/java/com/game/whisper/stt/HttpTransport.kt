package com.game.whisper.stt

import java.io.IOException

/** HTTP response as returned by [HttpTransport]: status code plus raw body bytes. */
data class HttpResponse(val code: Int, val body: ByteArray) {

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is HttpResponse) return false
        return code == other.code && body.contentEquals(other.body)
    }

    override fun hashCode(): Int = 31 * code + body.contentHashCode()
}

/**
 * The single place the app performs HTTP, so unit tests can swap in a fake
 * and never touch the network.
 */
interface HttpTransport {
    @Throws(IOException::class)
    fun post(
        url: String,
        headers: Map<String, String>,
        body: ByteArray,
        connectTimeoutMs: Int,
        readTimeoutMs: Int
    ): HttpResponse
}
