package com.game.whisper.ime

import android.animation.ValueAnimator
import android.content.Context
import android.util.AttributeSet
import android.view.View
import android.view.animation.LinearInterpolator
import com.game.whisper.R

/**
 * The soft `primary`-at-25% disc drawn behind the mic button (brief 04). Its
 * scale follows the recording level: `1.0 + 0.35 * level`, animated over ~80 ms
 * so the value meter does not flicker.
 *
 * The disc itself is the `bg_mic_ring` shape (oval, 25% primary); this view only
 * scales it.
 */
class LevelRingView @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
    defStyleAttr: Int = 0
) : View(context, attrs, defStyleAttr) {

    private var animator: ValueAnimator? = null

    init {
        setBackgroundResource(R.drawable.bg_mic_ring)
        reset()
    }

    /** Sets the ring scale; [animate] is false only for an immediate reset. */
    fun setLevel(level: Float, animate: Boolean = true) {
        val target = 1f + LEVEL_GAIN * level.coerceIn(0f, 1f)
        if (!animate) {
            scaleX = target
            scaleY = target
            return
        }
        animator?.cancel()
        animator = ValueAnimator.ofFloat(scaleX, target).apply {
            duration = SCALE_MS
            interpolator = LinearInterpolator()
            addUpdateListener { animation ->
                val value = animation.animatedValue as Float
                scaleX = value
                scaleY = value
            }
            start()
        }
    }

    fun reset() {
        animator?.cancel()
        animator = null
        setLevel(0f, animate = false)
    }

    override fun onDetachedFromWindow() {
        animator?.cancel()
        animator = null
        super.onDetachedFromWindow()
    }

    private companion object {
        const val LEVEL_GAIN = 0.35f
        const val SCALE_MS = 80L
    }
}
