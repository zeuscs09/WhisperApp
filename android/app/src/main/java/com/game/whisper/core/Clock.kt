package com.game.whisper.core

/** Wall clock in milliseconds; injectable so tests can control elapsed times. */
fun interface Clock {
    fun nowMs(): Long
}

/** Default clock. */
object SystemClock : Clock {
    override fun nowMs(): Long = System.currentTimeMillis()
}
