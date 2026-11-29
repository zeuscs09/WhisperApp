package com.game.whisper.ime

/**
 * Fixed-size ring buffer of the most recent microphone levels, oldest → newest.
 * Pure Kotlin so it is unit-testable without a device; [WaveformView] renders it.
 *
 * A fresh buffer reports [size] 0 and an empty [values] array until the first
 * [push]; once full, each push overwrites the oldest sample.
 */
class LevelHistory(private val capacity: Int = CAPACITY) {

    init {
        require(capacity > 0) { "capacity must be positive, was $capacity" }
    }

    private val buffer = FloatArray(capacity)

    /** Index of the next write position. */
    private var next = 0

    /** Number of samples written so far, capped at [capacity]. */
    var size: Int = 0
        private set

    fun push(level: Float) {
        buffer[next] = level
        next = (next + 1) % capacity
        if (size < capacity) size++
    }

    /** Samples oldest → newest. Length is [size] (never longer than the capacity). */
    fun values(): FloatArray {
        val out = FloatArray(size)
        // Oldest element sits at `next` once the buffer has wrapped, otherwise at 0.
        val start = if (size < capacity) 0 else next
        for (i in 0 until size) {
            out[i] = buffer[(start + i) % capacity]
        }
        return out
    }

    fun clear() {
        next = 0
        size = 0
        buffer.fill(0f)
    }

    companion object {
        const val CAPACITY: Int = 32
    }
}
