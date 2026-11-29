package com.game.whisper.stt

/**
 * Minimal, dependency-free extraction of the top-level string field `text`
 * from a JSON object body such as `{"text":"สวัสดี","x":1}`.
 *
 * Why not `org.json.JSONObject`: it is stubbed in JVM unit tests (throws
 * "not mocked") unless the app is on a device, and the spec wants the response
 * mapping covered by plain JVM tests. This parser is hand written and only
 * understands what is needed: JSON objects, arrays, strings, numbers, literals.
 * It walks *all* members at the top level, so `{"language_code":"tha","text":"…"}`
 * works, and it correctly skips nested objects/arrays that appear before `text`
 * (e.g. `{"words":{"text":"fake"},"text":"real"}` yields "real").
 *
 * Returns null when the body is not a JSON object, `text` is absent,
 * or `text` is not a string.
 */
object TranscriptParser {

    fun extractText(json: String): String? {
        val parser = Parser(json)
        return try {
            parser.readTopLevelText()
        } catch (e: Malformed) {
            null
        }
    }

    private class Malformed : Exception()

    private class Parser(private val src: String) {
        private var i = 0

        fun readTopLevelText(): String? {
            skipWhitespace()
            if (!consume('{')) return null
            skipWhitespace()
            if (consume('}')) return null

            var found: String? = null
            while (true) {
                skipWhitespace()
                val key = readString() ?: return null
                skipWhitespace()
                if (!consume(':')) return null
                skipWhitespace()

                if (key == "text") {
                    val value = readString()
                    if (value != null) {
                        found = value
                    } else {
                        // `text` present but not a string: skip its value anyway.
                        skipValue()
                    }
                } else {
                    skipValue()
                }

                skipWhitespace()
                if (consume(',')) {
                    skipWhitespace()
                    continue
                }
                if (consume('}')) return found
                return null
            }
        }

        private fun skipValue() {
            skipWhitespace()
            if (i >= src.length) throw Malformed()
            when (val c = src[i]) {
                '"' -> {
                    readString()
                }
                '{' -> skipContainer('{', '}')
                '[' -> skipContainer('[', ']')
                else -> {
                    if (c == 't' || c == 'f' || c == 'n') {
                        while (i < src.length && src[i].isLetter()) i++
                    } else {
                        // number
                        val start = i
                        while (i < src.length && (src[i].isDigit() || src[i] == '-' || src[i] == '+' ||
                                src[i] == '.' || src[i] == 'e' || src[i] == 'E')
                        ) {
                            i++
                        }
                        if (i == start) throw Malformed()
                    }
                }
            }
        }

        /** Skips a balanced `{...}` / `[...]` block starting at [i], honouring strings. */
        private fun skipContainer(open: Char, close: Char) {
            if (!consume(open)) throw Malformed()
            var depth = 1
            while (i < src.length) {
                val c = src[i]
                when {
                    c == '"' -> readString()
                    c == open -> {
                        depth++
                        i++
                    }
                    c == close -> {
                        depth--
                        i++
                        if (depth == 0) return
                    }
                    else -> i++
                }
            }
            throw Malformed()
        }

        private fun readString(): String? {
            skipWhitespace()
            if (i >= src.length || src[i] != '"') return null
            i++ // opening quote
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
                        if (i >= src.length) throw Malformed()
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
                    else -> {
                        builder.append(c)
                        i++
                    }
                }
            }
            throw Malformed() // unterminated string
        }

        private fun consume(c: Char): Boolean {
            if (i < src.length && src[i] == c) {
                i++
                return true
            }
            return false
        }

        private fun skipWhitespace() {
            while (i < src.length && src[i].isWhitespace()) i++
        }
    }
}
