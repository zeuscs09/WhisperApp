package com.game.whisper.core

/**
 * Where finished text goes. Implemented by the IME over `InputConnection`, so the
 * controller never sees Android classes.
 */
interface TextSink {

    /** Commits [text] at the cursor of the currently focused field. */
    fun insert(text: String)

    /** The character immediately before the cursor, or null at the start. */
    fun charBeforeCursor(): Char?
}
