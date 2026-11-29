package com.game.whisper.stt

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MiniJsonTest {

    @Test
    fun `parses a flat object`() {
        val result = MiniJson.parseObject("""{"a":"x","b":1}""")
        assertEquals("x", result?.get("a"))
        assertEquals(1.0, result?.get("b"))
    }

    @Test
    fun `parses nested objects and arrays`() {
        val json = """{"parts":[{"text":"a"},{"text":"b"}],"n":{"m":true}}"""
        val root = MiniJson.parseObject(json)
        val parts = root?.get("parts") as? List<*>
        assertEquals(2, parts?.size)
        val first = parts?.get(0) as? Map<*, *>
        assertEquals("a", first?.get("text"))
        val nested = root?.get("n") as? Map<*, *>
        assertEquals(true, nested?.get("m"))
    }

    @Test
    fun `parses empty object and empty array`() {
        assertEquals(0, (MiniJson.parseObject("{}"))?.size)
        val array = MiniJson.parse("[]") as? List<*>
        assertEquals(0, array?.size)
    }

    @Test
    fun `decodes all simple escapes`() {
        val json = """{"s":"a\"b\\c\/d\ne\tf\rg\bh\fi"}"""
        val value = MiniJson.parseObject(json)?.get("s")
        assertEquals("a\"b\\c/d\ne\tf\rg\bh\u000Ci", value)
    }

    @Test
    fun `decodes unicode escapes including thai`() {
        assertEquals("ส", MiniJson.parseObject("""{"s":"\u0e2a"}""")?.get("s"))
        assertEquals("A", MiniJson.parseObject("""{"s":"\u0041"}""")?.get("s"))
    }

    @Test
    fun `parses numbers with fraction and exponent`() {
        assertEquals(1.5, MiniJson.parseObject("""{"n":1.5}""")?.get("n"))
        assertEquals(-2.0, MiniJson.parseObject("""{"n":-2}""")?.get("n"))
        assertEquals(100.0, MiniJson.parseObject("""{"n":1e2}""")?.get("n"))
    }

    @Test
    fun `parses true false and null`() {
        val root = MiniJson.parseObject("""{"t":true,"f":false,"n":null}""")
        assertEquals(true, root?.get("t"))
        assertEquals(false, root?.get("f"))
        assertEquals(null, root?.get("n"))
        assertTrue(root?.containsKey("n") == true)
    }

    @Test
    fun `tolerates surrounding whitespace`() {
        assertEquals("x", MiniJson.parseObject("  { \"a\" : \"x\" }  ")?.get("a"))
    }

    @Test
    fun `malformed input returns null`() {
        assertNull(MiniJson.parse("{"))
        assertNull(MiniJson.parse("""{"a":}"""))
        assertNull(MiniJson.parse("""{"a":1,}"""))
        assertNull(MiniJson.parse("""{"a":"unterminated"""))
        assertNull(MiniJson.parse("not json"))
        assertNull(MiniJson.parse(""))
        assertNull(MiniJson.parse("""{"a":1} trailing"""))
    }

    @Test
    fun `raw control character inside a string is rejected`() {
        assertNull(MiniJson.parse("{\"a\":\"x\ny\"}"))
    }

    @Test
    fun `parseObject returns null for a non object document`() {
        assertNull(MiniJson.parseObject("[1,2,3]"))
        assertNull(MiniJson.parseObject("\"string\""))
    }

    @Test
    fun `deeply nested arrays are walked fully`() {
        val array = MiniJson.parse("[[1,[2,[3]]]]") as? List<*>
        val level1 = array?.get(0) as? List<*>
        val level2 = level1?.get(1) as? List<*>
        val level3 = level2?.get(1) as? List<*>
        assertEquals(3.0, level3?.get(0))
    }

    @Test
    fun `escape then parse round trips`() {
        val original = "he said \"hi\"\\ and\nnew line\tร"
        val escaped = JsonEscape.escape(original)
        val json = "{\"s\":\"" + escaped + "\"}"
        assertEquals(original, MiniJson.parseObject(json)?.get("s"))
    }

    @Test
    fun `escape leaves thai and normal text alone`() {
        assertEquals("สวัสดี hello", JsonEscape.escape("สวัสดี hello"))
    }

    @Test
    fun `escape turns control characters into unicode escapes`() {
        assertEquals("\\u0001", JsonEscape.escape("\u0001"))
        assertEquals("\\n", JsonEscape.escape("\n"))
    }
}
