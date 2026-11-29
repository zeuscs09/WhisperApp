package com.game.whisper.audio

/**
 * Encodes mono PCM16 samples into a RIFF/WAVE byte array with a canonical
 * 44-byte header, ready to be uploaded as `audio.wav`.
 */
object WavEncoder {

    private const val HEADER_SIZE = 44
    private const val BITS_PER_SAMPLE = 16
    private const val CHANNELS = 1

    fun encode(pcm: ShortArray, sampleRate: Int = 16000): ByteArray {
        val dataSize = pcm.size * 2
        val out = ByteArray(HEADER_SIZE + dataSize)

        // RIFF header
        writeAscii(out, 0, "RIFF")
        writeIntLe(out, 4, 36 + dataSize) // ChunkSize = 36 + dataSize
        writeAscii(out, 8, "WAVE")

        // fmt chunk
        writeAscii(out, 12, "fmt ")
        writeIntLe(out, 16, 16) // Subchunk1Size for PCM
        writeShortLe(out, 20, 1) // AudioFormat = PCM
        writeShortLe(out, 22, CHANNELS)
        writeIntLe(out, 24, sampleRate)
        writeIntLe(out, 28, sampleRate * CHANNELS * BITS_PER_SAMPLE / 8) // ByteRate
        writeShortLe(out, 32, CHANNELS * BITS_PER_SAMPLE / 8) // BlockAlign
        writeShortLe(out, 34, BITS_PER_SAMPLE)

        // data chunk
        writeAscii(out, 36, "data")
        writeIntLe(out, 40, dataSize)

        var offset = HEADER_SIZE
        for (sample in pcm) {
            out[offset] = (sample.toInt() and 0xFF).toByte()
            out[offset + 1] = ((sample.toInt() shr 8) and 0xFF).toByte()
            offset += 2
        }
        return out
    }

    private fun writeAscii(target: ByteArray, offset: Int, text: String) {
        for (i in text.indices) {
            target[offset + i] = text[i].code.toByte()
        }
    }

    private fun writeIntLe(target: ByteArray, offset: Int, value: Int) {
        target[offset] = (value and 0xFF).toByte()
        target[offset + 1] = ((value shr 8) and 0xFF).toByte()
        target[offset + 2] = ((value shr 16) and 0xFF).toByte()
        target[offset + 3] = ((value shr 24) and 0xFF).toByte()
    }

    private fun writeShortLe(target: ByteArray, offset: Int, value: Int) {
        target[offset] = (value and 0xFF).toByte()
        target[offset + 1] = ((value shr 8) and 0xFF).toByte()
    }
}
