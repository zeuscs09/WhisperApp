package com.game.whisper.ime

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test

class LevelHistoryTest {

    @Test
    fun `starts empty`() {
        val history = LevelHistory(capacity = 4)
        assertEquals(0, history.size)
        assertEquals(0, history.values().size)
    }

    @Test
    fun `values come back oldest to newest`() {
        val history = LevelHistory(capacity = 4)
        history.push(0.1f)
        history.push(0.2f)
        history.push(0.3f)

        assertEquals(3, history.size)
        assertArrayEquals(floatArrayOf(0.1f, 0.2f, 0.3f), history.values(), 0f)
    }

    @Test
    fun `overwrites the oldest sample when full`() {
        val history = LevelHistory(capacity = 3)
        history.push(1f)
        history.push(2f)
        history.push(3f)
        history.push(4f) // evicts 1f

        assertEquals(3, history.size)
        assertArrayEquals(floatArrayOf(2f, 3f, 4f), history.values(), 0f)

        history.push(5f) // evicts 2f
        assertArrayEquals(floatArrayOf(3f, 4f, 5f), history.values(), 0f)
    }

    @Test
    fun `size never exceeds the capacity`() {
        val history = LevelHistory(capacity = 2)
        repeat(10) { history.push(it.toFloat()) }

        assertEquals(2, history.size)
        assertArrayEquals(floatArrayOf(8f, 9f), history.values(), 0f)
    }

    @Test
    fun `clear empties the buffer and it can be reused`() {
        val history = LevelHistory(capacity = 3)
        history.push(1f)
        history.push(2f)
        history.clear()

        assertEquals(0, history.size)
        assertEquals(0, history.values().size)

        history.push(7f)
        assertArrayEquals(floatArrayOf(7f), history.values(), 0f)
    }

    @Test
    fun `default capacity is 32`() {
        val history = LevelHistory()
        repeat(40) { history.push(0.5f) }

        assertEquals(LevelHistory.CAPACITY, history.size)
        assertEquals(32, history.values().size)
    }

    @Test(expected = IllegalArgumentException::class)
    fun `rejects a non positive capacity`() {
        LevelHistory(capacity = 0)
    }
}
