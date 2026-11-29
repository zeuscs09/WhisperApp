package com.game.whisper.ime

import android.content.Context
import android.view.inputmethod.InputMethodManager

/**
 * Helpers for the system input-method bookkeeping the IME and Settings both need.
 * Kept in one small file so the string id stays in a single place.
 */
object Imes {

    /** The IME id, matching the service in the manifest. */
    const val IME_ID: String = "com.game.whisper/.ime.WhisperImeService"

    /** True when the user has ticked Whisper in Settings → Languages → Keyboards. */
    fun isWhisperEnabled(context: Context): Boolean {
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            ?: return false
        val enabled = imm.enabledInputMethodList
        return enabled.any { it.packageName == context.packageName }
    }
}
