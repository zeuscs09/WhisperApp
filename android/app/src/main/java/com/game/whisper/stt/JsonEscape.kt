package com.game.whisper.stt

/**
 * Minimal JSON string escaping for request bodies built by hand (no `org.json`,
 * which is stubbed in JVM unit tests).
 *
 * Escapes the quote, the backslash and every control character below U+0020 as
 * `\uXXXX` (using the short forms `\n`, `\r`, `\t`, `\b`, `\f` where they exist).
 * Everything else, including Thai, is emitted as UTF-8 by the caller.
 */
object JsonEscape {

    fun escape(value: String): String {
        val builder = StringBuilder(value.length + 16)
        for (c in value) {
            when (c) {
                '"' -> builder.append("\\\"")
                '\\' -> builder.append("\\\\")
                '\n' -> builder.append("\\n")
                '\r' -> builder.append("\\r")
                '\t' -> builder.append("\\t")
                '\b' -> builder.append("\\b")
                '\u000C' -> builder.append("\\f")
                else -> {
                    if (c < ' ') {
                        builder.append("\\u")
                        builder.append(c.code.toString(16).padStart(4, '0'))
                    } else {
                        builder.append(c)
                    }
                }
            }
        }
        return builder.toString()
    }
}
