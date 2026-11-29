package com.game.whisper.audio

/**
 * Microphone capture as seen by [com.game.whisper.core.DictationController].
 * Deliberately free of Android types so tests can fake it.
 */
interface AudioRecorder {

    /** Starts capturing. Returns false when the mic is unavailable or busy. */
    fun start(): Boolean

    /** Stops capturing and returns the PCM16 samples captured so far. */
    fun stop(): ShortArray

    /** Most recent RMS level, 0..1, for the level bar. */
    val level: Float

    /** Milliseconds since [start] was called. */
    val elapsedMs: Long

    /**
     * Hard capture cap. When [elapsedMs] reaches this the controller stops and
     * transcribes what was recorded, even if the mic key is still held (spec 2.5).
     */
    val maxDurationMs: Long
}
