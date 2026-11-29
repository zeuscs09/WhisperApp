package com.game.whisper.stt

/**
 * A small, strict recursive-descent JSON parser used by the Gemini client.
 *
 * Why not `org.json`: it is represented by a stub in JVM unit tests and throws
 * "not mocked". This parser is pure Kotlin, so the whole Gemini response mapping
 * is testable without a device.
 *
 * Mapping: object → [Map]<[String], [Any]?>, array → [List]<[Any]?>, string →
 * [String], number → [Double], true/false → [Boolean], null → `null`.
 *
 * Strictness: the whole input must be one value with only whitespace around it
 * (no trailing garbage), strings may not contain raw control characters, and
 * numbers must follow the JSON grammar. Anything else returns `null` — never
 * throws — so callers can treat malformed input as [SttFailure.BadResponse].
 *
 * This is deliberately separate from [TranscriptParser]: that one only digs out
 * the top-level `text` field of an ElevenLabs response, while this one parses a
 * whole document for Gemini. Neither uses `org.json`.
 */
object MiniJson {

    fun parse(json: String): Any? {
        val parser = Parser(json)
        return try {
            val value = parser.readValue()
            parser.skipWhitespace()
            if (!parser.atEnd()) null else value
        } catch (e: Malformed) {
            null
        }
    }

    /** Convenience: parses and requires the result to be a JSON object. */
    fun parseObject(json: String): Map<String, Any?>? = parse(json) as? Map<String, Any?>

    private class Malformed : Exception()

    private class Parser(private val src: String) {
        private var i = 0

        fun atEnd(): Boolean = i >= src.length

        fun skipWhitespace() {
            while (i < src.length) {
                when (src[i]) {
                    ' ', '\t', '\n', '\r' -> i++
                    else -> return
                }
            }
        }

        fun readValue(): Any? {
            skipWhitespace()
            if (atEnd()) throw Malformed()
            return when (val c = src[i]) {
                '{' -> readObject()
                '[' -> readArray()
                '"' -> readString()
                't' -> readLiteral("true", true)
                'f' -> readLiteral("false", false)
                'n' -> readLiteral("null", null)
                else -> {
                    if (c == '-' || c.isDigit()) readNumber() else throw Malformed()
                }
            }
        }

        private fun readObject(): Map<String, Any?> {
            expect('{')
            val out = LinkedHashMap<String, Any?>()
            skipWhitespace()
            if (peek() == '}') {
                i++
                return out
            }
            while (true) {
                skipWhitespace()
                val key = readString()
                skipWhitespace()
                expect(':')
                val value = readValue()
                out[key] = value
                skipWhitespace()
                when (peek()) {
                    ',' -> i++
                    '}' -> {
                        i++
                        return out
                    }
                    else -> throw Malformed()
                }
            }
        }

        private fun readArray(): List<Any?> {
            expect('[')
            val out = ArrayList<Any?>()
            skipWhitespace()
            if (peek() == ']') {
                i++
                return out
            }
            while (true) {
                out.add(readValue())
                skipWhitespace()
                when (peek()) {
                    ',' -> i++
                    ']' -> {
                        i++
                        return out
                    }
                    else -> throw Malformed()
                }
            }
        }

        private fun readString(): String {
            expect('"')
            val builder = StringBuilder()
            while (i < src.length) {
                val c = src[i]
                when {
                    c == '"' -> {
                        i++
                        return builder.toString()
                    }
                    c == '\\' -> {
                        i++
                        if (atEnd()) throw Malformed()
                        when (val esc = src[i]) {
                            '"' -> builder.append('"')
                            '\\' -> builder.append('\\')
                            '/' -> builder.append('/')
                            'b' -> builder.append('\b')
                            'f' -> builder.append('\u000C')
                            'n' -> builder.append('\n')
                            'r' -> builder.append('\r')
                            't' -> builder.append('\t')
                            'u' -> {
                                if (i + 4 >= src.length) throw Malformed()
                                val hex = src.substring(i + 1, i + 5)
                                val code = hex.toIntOrNull(16) ?: throw Malformed()
                                builder.append(code.toChar())
                                i += 4
                            }
                            else -> throw Malformed()
                        }
                        i++
                    }
                    c < ' ' -> throw Malformed() // raw control character
                    else -> {
                        builder.append(c)
                        i++
                    }
                }
            }
            throw Malformed() // unterminated
        }

        private fun readNumber(): Double {
            val start = i
            if (peek() == '-') i++
            if (peek() == '0') {
                i++
            } else if (peek()?.isDigit() == true) {
                while (peek()?.isDigit() == true) i++
            } else {
                throw Malformed()
            }
            if (peek() == '.') {
                i++
                if (peek()?.isDigit() != true) throw Malformed()
                while (peek()?.isDigit() == true) i++
            }
            if (peek() == 'e' || peek() == 'E') {
                i++
                if (peek() == '+' || peek() == '-') i++
                if (peek()?.isDigit() != true) throw Malformed()
                while (peek()?.isDigit() == true) i++
            }
            return src.substring(start, i).toDoubleOrNull() ?: throw Malformed()
        }

        private fun readLiteral(literal: String, value: Any?): Any? {
            if (i + literal.length > src.length) throw Malformed()
            if (src.regionMatches(i, literal, 0, literal.length)) {
                i += literal.length
                return value
            }
            throw Malformed()
        }

        private fun peek(): Char? = if (i < src.length) src[i] else null

        private fun expect(c: Char) {
            if (peek() != c) throw Malformed()
            i++
        }
    }
}
