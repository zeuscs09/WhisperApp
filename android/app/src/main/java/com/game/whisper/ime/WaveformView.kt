package com.game.whisper.ime

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.util.AttributeSet
import android.view.View
import androidx.core.content.ContextCompat
import com.game.whisper.R
import kotlin.math.floor

/**
 * Draws microphone levels as rounded vertical bars spanning the full width of the
 * status row (brief 06). Bars are 3dp wide with a 2dp gap, centred vertically,
 * minimum height 2dp, colour `primary`.
 *
 * The bar count is derived from the view width in [onSizeChanged] and the whole
 * block is centred, so the row is filled edge to edge with equal side padding.
 * Slots with no history yet draw at the minimum height: the moment recording
 * starts a flat dotted line spans the row, and real levels scroll in from the
 * right because [LevelHistory] keeps the newest samples.
 */
class WaveformView @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
    defStyleAttr: Int = 0
) : View(context, attrs, defStyleAttr) {

    private var history = LevelHistory()

    private val density = resources.displayMetrics.density
    private val barWidth = BAR_WIDTH_DP * density
    private val barGap = BAR_GAP_DP * density
    private val minBarHeight = MIN_BAR_HEIGHT_DP * density
    private val cornerRadius = CORNER_RADIUS_DP * density
    private val sidePadding = SIDE_PADDING_DP * density

    /** Number of bars that fit the current width. */
    private var barCount = 0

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

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        val usable = w - sidePadding * 2
        val count = if (usable <= 0) {
            0
        } else {
            floor((usable + barGap) / (barWidth + barGap)).toInt().coerceAtLeast(0)
        }
        if (count != barCount) {
            barCount = count
            history.resize(count.coerceAtLeast(1))
        }
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        if (barCount <= 0) return

        val blockWidth = barCount * barWidth + (barCount - 1) * barGap
        // Centre the block; spare pixels split evenly on both sides.
        val startX = (width - blockWidth) / 2f
        val centerY = height / 2f
        val maxBarHeight = height.toFloat()

        val values = history.values()
        // History is oldest → newest and shorter than barCount until it fills:
        // right-align it so new samples appear on the right and older ones move left.
        val offset = barCount - values.size

        for (slot in 0 until barCount) {
            val x = startX + slot * (barWidth + barGap)
            val index = slot - offset
            val level = if (index in values.indices) values[index].coerceIn(0f, 1f) else 0f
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
        }
    }

    private companion object {
        const val BAR_WIDTH_DP = 3f
        const val BAR_GAP_DP = 2f
        const val MIN_BAR_HEIGHT_DP = 2f
        const val CORNER_RADIUS_DP = 1.5f
        const val SIDE_PADDING_DP = 4f
    }
}
