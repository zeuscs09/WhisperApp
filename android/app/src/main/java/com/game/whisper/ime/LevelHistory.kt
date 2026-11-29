package com.game.whisper.ime

/**
 * Fixed-size ring buffer of the most recent microphone levels, oldest → newest.
 * Pure Kotlin so it is unit-testable without a device; [WaveformView] renders it.
 *
 * A fresh buffer reports [size] 0 and an empty [values] array until the first
 * [push]; once full, each push overwrites the oldest sample.
 *
 * The [WaveformView] computes how many bars fit the status row and calls
 * [resize] so the history holds exactly that many samples.
 */
class LevelHistory(capacity: Int = CAPACITY) {

    init {
        require(capacity > 0) { "capacity must be positive, was $capacity" }
    }

    private var buffer = FloatArray(capacity)

    /** Index of the next write position. */
    private var next = 0

    /** Number of samples written so far, capped at the current capacity. */
    var size: Int = 0
        private set

    /** Current capacity; changed only through [resize]. */
    var capacity: Int = capacity
        private set

    fun push(level: Float) {
        buffer[next] = level
        next = (next + 1) % capacity
        if (size < capacity) size++
    }

    /**
     * Changes the capacity, keeping the **newest** values in oldest → newest order.
     *
     * Growing keeps everything already held. Shrinking keeps the newest `capacity`
     * samples and drops the oldest. A no-op when [newCapacity] is already the
     * capacity.
     */
    fun resize(newCapacity: Int) {
        require(newCapacity > 0) { "capacity must be positive, was $newCapacity" }
        if (newCapacity == capacity) return

        val existing = values()
        val kept = if (existing.size <= newCapacity) {
            existing
        } else {
            // Drop from the front: keep the newest `newCapacity` samples.
            existing.copyOfRange(existing.size - newCapacity, existing.size)
        }

        buffer = FloatArray(newCapacity)
        capacity = newCapacity
        kept.copyInto(buffer, 0)
        size = kept.size
        next = if (size == capacity) 0 else size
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
