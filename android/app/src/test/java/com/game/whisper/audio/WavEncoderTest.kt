package com.game.whisper.audio

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class WavEncoderTest {

    private fun intLe(bytes: ByteArray, offset: Int): Int =
        (bytes[offset].toInt() and 0xFF) or
            ((bytes[offset + 1].toInt() and 0xFF) shl 8) or
            ((bytes[offset + 2].toInt() and 0xFF) shl 16) or
            ((bytes[offset + 3].toInt() and 0xFF) shl 24)

    private fun shortLe(bytes: ByteArray, offset: Int): Int =
        (bytes[offset].toInt() and 0xFF) or ((bytes[offset + 1].toInt() and 0xFF) shl 8)

    private fun ascii(bytes: ByteArray, offset: Int, length: Int): String =
        String(bytes, offset, length, Charsets.US_ASCII)

    @Test
    fun `header describes mono 16 bit 16 kHz pcm`() {
        val pcm = ShortArray(8) { it.toShort() }
        val wav = WavEncoder.encode(pcm, 16000)

        assertEquals("RIFF", ascii(wav, 0, 4))
        assertEquals(44 + 16, wav.size)
        assertEquals(36 + 16, intLe(wav, 4))
        assertEquals("WAVE", ascii(wav, 8, 4))
        assertEquals("fmt ", ascii(wav, 12, 4))
        assertEquals(16, intLe(wav, 16))
        assertEquals(1, shortLe(wav, 20)) // PCM
        assertEquals(1, shortLe(wav, 22)) // mono
        assertEquals(16000, intLe(wav, 24))
        assertEquals(32000, intLe(wav, 28)) // byte rate
        assertEquals(2, shortLe(wav, 32)) // block align
        assertEquals(16, shortLe(wav, 34)) // bits per sample
        assertEquals("data", ascii(wav, 36, 4))
        assertEquals(16, intLe(wav, 40))
    }

    @Test
    fun `samples are little endian in order`() {
        val wav = WavEncoder.encode(shortArrayOf(0x1234, -2), 16000)
        assertEquals(0x34, wav[44].toInt() and 0xFF)
        assertEquals(0x12, wav[45].toInt() and 0xFF)
        assertEquals(0xFE, wav[46].toInt() and 0xFF)
        assertEquals(0xFF, wav[47].toInt() and 0xFF)
    }

    @Test
    fun `empty input produces a header only file`() {
        val wav = WavEncoder.encode(ShortArray(0), 16000)
        assertEquals(44, wav.size)
        assertEquals(36, intLe(wav, 4))
        assertEquals(0, intLe(wav, 40))
        assertTrue(ascii(wav, 0, 4) == "RIFF")
    }

    @Test
    fun `sample rate is reflected in the fmt chunk`() {
        val wav = WavEncoder.encode(ShortArray(4), 8000)
        assertEquals(8000, intLe(wav, 24))
        assertEquals(16000, intLe(wav, 28))
    }
}
