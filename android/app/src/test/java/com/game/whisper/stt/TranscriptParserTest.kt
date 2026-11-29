package com.game.whisper.stt

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TranscriptParserTest {

    @Test
    fun `plain ascii text`() {
        assertEquals("hello world", TranscriptParser.extractText("""{"text":"hello world"}"""))
    }

    @Test
    fun `thai text passes through unchanged`() {
        assertEquals("สวัสดีครับ", TranscriptParser.extractText("""{"text":"สวัสดีครับ"}"""))
    }

    @Test
    fun `escaped quote and backslash and newline`() {
        val json = """{"text":"a\"b\\c\nd"}"""
        assertEquals("a\"b\\c\nd", TranscriptParser.extractText(json))
    }

    @Test
    fun `unicode escape decodes to thai character`() {
        assertEquals("ส", TranscriptParser.extractText("""{"text":"\u0e2a"}"""))
    }

    @Test
    fun `nested object before text is skipped`() {
        val json = """{"words":{"text":"fake"},"text":"real"}"""
        assertEquals("real", TranscriptParser.extractText(json))
    }

    @Test
    fun `nested array before text is skipped`() {
        val json = """{"segments":[{"text":"a"},{"text":"b"}],"text":"top"}"""
        assertEquals("top", TranscriptParser.extractText(json))
    }

    @Test
    fun `missing text field returns null`() {
        assertNull(TranscriptParser.extractText("""{"language_code":"tha"}"""))
    }

    @Test
    fun `text that is not a string returns null`() {
        assertNull(TranscriptParser.extractText("""{"text":123}"""))
    }

    @Test
    fun `malformed json returns null rather than throwing`() {
        assertNull(TranscriptParser.extractText("{\"text\":\"unterminated"))
        assertNull(TranscriptParser.extractText("not json at all"))
    }

    @Test
    fun `empty string text is preserved as empty`() {
        assertEquals("", TranscriptParser.extractText("""{"text":""}"""))
    }

    @Test
    fun `whitespace around members is tolerated`() {
        assertEquals("ok", TranscriptParser.extractText(" { \"x\" : 1 , \"text\" : \"ok\" } "))
    }
}
