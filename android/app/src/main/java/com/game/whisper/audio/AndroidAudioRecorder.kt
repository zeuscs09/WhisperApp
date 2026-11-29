package com.game.whisper.audio

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import androidx.core.content.ContextCompat
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * [AudioRecorder] backed by [AudioRecord]: 16 kHz mono PCM16, as ElevenLabs
 * prefers, captured on its own thread. Hard-capped at [MAX_MS]; on reaching the
 * cap the loop stops and whatever was captured so far is still returned by [stop].
 */
class AndroidAudioRecorder(private val context: Context) : AudioRecorder {

    private val sampleRate = 16_000
    private val lock = Any()

    private var record: AudioRecord? = null
    private var thread: Thread? = null

    /** Guarded by [lock]. */
    private var buffer = ShortArray(0)
    @Volatile
    private var count = 0
    @Volatile
    private var running = false
    @Volatile
    private var levelValue = 0f
    @Volatile
    private var startedAtMs = 0L
    @Volatile
    private var stoppedAtMs = 0L
    @Volatile
    private var startFailed = false

    override val level: Float get() = levelValue

    override val maxDurationMs: Long get() = MAX_MS

    override val elapsedMs: Long
        get() {
            val start = startedAtMs
            if (start == 0L) return 0L
            val end = if (stoppedAtMs != 0L) stoppedAtMs else System.currentTimeMillis()
            return (end - start).coerceAtLeast(0L)
        }

    @SuppressLint("MissingPermission")
    override fun start(): Boolean {
        synchronized(lock) {
            if (running) return true
            if (!hasMicPermission()) {
                startFailed = true
                return false
            }

            val minBuffer = AudioRecord.getMinBufferSize(
                sampleRate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT
            )
            if (minBuffer <= 0) {
                startFailed = true
                return false
            }

            val recordInstance = try {
                AudioRecord(
                    MediaRecorder.AudioSource.MIC,
                    sampleRate,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    max(minBuffer, sampleRate / 2) // at least ~0.5 s of buffer
                )
            } catch (e: IllegalArgumentException) {
                startFailed = true
                return false
            } catch (e: UnsupportedOperationException) {
                startFailed = true
                return false
            }

            if (recordInstance.state != AudioRecord.STATE_INITIALIZED) {
                recordInstance.release()
                startFailed = true
                return false
            }

            // Frames are read in 100 ms chunks.
            val framesPerRead = sampleRate / 10
            buffer = ShortArray(sampleRate * (MAX_MS.toInt() / 1000))
            count = 0
            levelValue = 0f
            startFailed = false
            startedAtMs = System.currentTimeMillis()
            stoppedAtMs = 0L

            try {
                recordInstance.startRecording()
            } catch (e: IllegalStateException) {
                recordInstance.release()
                startFailed = true
                return false
            }

            if (recordInstance.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                recordInstance.release()
                startFailed = true
                return false
            }

            record = recordInstance
            running = true

            val worker = Thread({
                readLoop(recordInstance, framesPerRead)
            }, "whisper-audio-recorder")
            worker.isDaemon = true
            thread = worker
            worker.start()
            return true
        }
    }

    override fun stop(): ShortArray {
        val recordInstance: AudioRecord?
        val worker: Thread?
        synchronized(lock) {
            running = false
            recordInstance = record
            worker = thread
            record = null
            thread = null
        }

        worker?.join(1_000)
        try {
            recordInstance?.stop()
        } catch (e: IllegalStateException) {
            // Already stopped by the read loop.
        } finally {
            recordInstance?.release()
        }

        stoppedAtMs = System.currentTimeMillis()
        levelValue = 0f

        val result = synchronized(lock) {
            val size = count.coerceAtMost(buffer.size)
            buffer.copyOf(size)
        }
        buffer = ShortArray(0)
        count = 0
        return result
    }

    fun release() {
        stop()
    }

    private fun readLoop(recordInstance: AudioRecord, framesPerRead: Int) {
        val chunk = ShortArray(framesPerRead)
        val capFrames = sampleRate * (MAX_MS.toInt() / 1000)

        while (running) {
            val read = recordInstance.read(chunk, 0, chunk.size)
            if (read <= 0) {
                if (read == AudioRecord.ERROR_INVALID_OPERATION || read == AudioRecord.ERROR_BAD_VALUE) {
                    break
                }
                continue
            }

            synchronized(lock) {
                val room = capFrames - count
                val toCopy = min(read, room)
                if (toCopy > 0) {
                    if (count + toCopy > buffer.size) {
                        buffer = buffer.copyOf(max(buffer.size * 2, count + toCopy))
                    }
                    System.arraycopy(chunk, 0, buffer, count, toCopy)
                    count += toCopy
                }
            }

            levelValue = rmsLevel(chunk, read)

            if (count >= capFrames) {
                // 120 s reached: stop capturing, keep what we have, let stop() finish the flow.
                running = false
                stoppedAtMs = System.currentTimeMillis()
                break
            }
        }
    }

    private fun rmsLevel(chunk: ShortArray, length: Int): Float {
        if (length <= 0) return 0f
        var sum = 0.0
        for (i in 0 until length) {
            val v = chunk[i].toDouble()
            sum += v * v
        }
        val rms = sqrt(sum / length)
        // 16-bit full scale is 32768; ~6000 RMS already looks "loud" in a bar.
        return (rms / 6000.0).coerceIn(0.0, 1.0).toFloat()
    }

    private fun hasMicPermission(): Boolean {
        return ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.RECORD_AUDIO
        ) == PackageManager.PERMISSION_GRANTED
    }

    companion object {
        const val MAX_MS: Long = 120_000L
    }
}
