package com.game.whisper.ime

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.util.AttributeSet
import android.view.View
import androidx.core.content.ContextCompat
import com.game.whisper.R

/**
 * Draws the last [LevelHistory] levels as rounded vertical bars, newest on the
 * right (brief 04 status row). Bars are 3dp wide with a 2dp gap, centred
 * vertically, minimum height 2dp, colour `primary`.
 */
class WaveformView @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
    defStyleAttr: Int = 0
) : View(context, attrs, defStyleAttr) {

    private val history = LevelHistory()

    private val density = resources.displayMetrics.density
    private val barWidth = 3f * density
    private val barGap = 2f * density
    private val minBarHeight = 2f * density
    private val cornerRadius = 1.5f * density

    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = ContextCompat.getColor(context, R.color.primary)
        style = Paint.Style.FILL
    }

    fun pushLevel(level: Float) {
        history.push(level.coerceIn(0f, 1f))
        invalidate()
    }

    fun clearLevels() {
        history.clear()
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val values = history.values()
        if (values.isEmpty()) return

        val centerY = height / 2f
        val maxBarHeight = height.toFloat()

        // Right-align the newest sample so bars grow leftwards as history fills.
        var x = width - barWidth
        for (i in values.indices.reversed()) {
            val level = values[i].coerceIn(0f, 1f)
            val barHeight = (minBarHeight + level * (maxBarHeight - minBarHeight))
                .coerceAtMost(maxBarHeight)
            val top = centerY - barHeight / 2f
            canvas.drawRoundRect(
                x,
                top,
                x + barWidth,
                top + barHeight,
                cornerRadius,
                cornerRadius,
                paint
            )
            x -= (barWidth + barGap)
            if (x < -barWidth) break
        }
    }
}
