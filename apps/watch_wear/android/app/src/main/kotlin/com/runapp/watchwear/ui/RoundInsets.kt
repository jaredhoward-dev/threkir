package com.runapp.watchwear.ui

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/// Wear's list margin: 5.2% of the screen width each side.
internal const val LIST_SIDE_FRACTION = 0.052f

/// How far below the top of a round screen a full-width chip has to start so
/// that its rounded ends stay inside the display.
///
/// A chip is a stadium: its ends are half-circles of radius `height / 2`. The
/// chip fits while each end circle sits inside the screen circle, so the end
/// circle's centre may be at most `r - cap` from the screen centre. With the
/// chip spanning the width less `sidePadding` each side, that fixes how high
/// the centre can be, and the chip's top is one `cap` above it. A pre-run list
/// that started at a fixed 30 dp put its first chip's corners past the bezel
/// on a 454 px round watch, which is what Play's "watch shapes" check rejected
/// on 2026-12-06.
internal fun roundTopInsetDp(screenDp: Float, sidePaddingDp: Float, chipHeightDp: Float): Float {
    val r = screenDp / 2f
    val cap = chipHeightDp / 2f
    val reach = r - cap
    val across = r - sidePaddingDp - cap
    if (across <= 0f) return 0f
    if (across >= reach) return r
    val down = sqrt(reach * reach - across * across)
    return max(0f, r - cap - down)
}

/// The side padding a full-width chip needs so that its rounded ends stay
/// inside a round display when its top sits [topDp] below the top edge: the
/// inverse of [roundTopInsetDp], for a list whose first row has to start at a
/// set height (under the clock) rather than wherever a set width allows.
internal fun roundSideInsetDp(screenDp: Float, topDp: Float, chipHeightDp: Float): Float {
    val r = screenDp / 2f
    val cap = chipHeightDp / 2f
    val reach = r - cap
    val down = r - cap - topDp
    if (down <= 0f) return 0f
    if (down >= reach) return r
    return max(0f, r - cap - sqrt(reach * reach - down * down))
}

/// The pre-run setting rows on a face: where the first starts, how tall each
/// is, the space between them and beside them, whether all three fit above
/// Start, and the space after the third that keeps what follows below the
/// fold.
internal data class PreRunRows(
    val top: Float,
    val rowHeight: Float,
    val gap: Float,
    val side: Float,
    val fits: Boolean,
    val foldDp: Float,
)

/// Lays out Activity, Pace and Route above a Start button [startHeightDp]
/// tall. Rows are [PRE_RUN_ROW_DP] tall where three of them fit between the
/// clock and Start; on a smaller face they give up height, down to
/// [PRE_RUN_ROW_MIN_DP], before the list is left to scroll at full height.
/// The side padding is what keeps the first row's rounded ends inside a round
/// bezel at that height, never less than Wear's list margin.
internal fun preRunRows(screenDp: Float, startHeightDp: Float, round: Boolean): PreRunRows {
    val gap = 3f
    val room = screenDp - startHeightDp - PRE_RUN_START_CLEARANCE_DP - PRE_RUN_CLOCK_DP - 2 * gap
    val fitHeight = room / 3f
    val fits = fitHeight >= PRE_RUN_ROW_MIN_DP
    val rowHeight = if (fits) min(PRE_RUN_ROW_DP, fitHeight) else PRE_RUN_ROW_DP
    val slack = if (fits) room - 3 * rowHeight else 0f
    val top = PRE_RUN_CLOCK_DP + slack / 2f
    val margin = screenDp * LIST_SIDE_FRACTION
    val side = if (round) max(margin, roundSideInsetDp(screenDp, top, rowHeight) + 1f) else margin
    val rowsEnd = top + 3 * rowHeight + 2 * gap
    val fold = max(0f, screenDp - startHeightDp - rowsEnd - 2 * gap + 1f)
    return PreRunRows(top, rowHeight, gap, side, fits, fold)
}

internal const val PRE_RUN_ROW_DP = 44f
internal const val PRE_RUN_ROW_MIN_DP = 36f

/// The curved clock's depth at the top of the face.
private const val PRE_RUN_CLOCK_DP = 24f
private const val PRE_RUN_START_CLEARANCE_DP = 2f

/// Below this width Start takes its compact height.
internal const val COMPACT_FACE_DP = 210f

/// The lowest centre line, measured from the top of a round display, for a
/// row of [count] equal circles of [diameter] spaced [gap] apart, such that
/// the outer two stay [safeInset] inside the bezel. One row at a fixed
/// distance from the bottom edge puts its outer buttons past the curve; this
/// is how far down the row can go before that happens.
internal fun roundRowCentreY(screen: Float, safeInset: Float, diameter: Float, gap: Float, count: Int): Float {
    val r = screen / 2f
    val reach = r - safeInset - diameter / 2f
    val outer = (count - 1) * (diameter + gap) / 2f
    if (reach <= 0f || outer >= reach) return r
    return r + sqrt(reach * reach - outer * outer)
}

/// One row of round buttons on a round face: their size, spacing, and the row's
/// top edge.
internal data class RoundControls(val diameter: Dp, val gap: Dp, val top: Dp)

/// The controls row for a face [screenDp] across: buttons a little under a
/// quarter of the face (never below the 44 dp touch target, never above the
/// standard 52 dp button), as low as [roundRowCentreY] lets [count] of them
/// sit.
internal fun roundControls(screenDp: Float, count: Int): RoundControls {
    val diameter = (screenDp * 0.23f).coerceIn(MIN_CONTROL_DP, 52f)
    val centre = roundRowCentreY(screenDp, ROUND_SAFE_INSET.value, diameter, CONTROL_GAP_DP, count)
    return RoundControls(diameter.dp, CONTROL_GAP_DP.dp, (centre - diameter / 2f).dp)
}

internal const val MIN_CONTROL_DP = 44f
private const val CONTROL_GAP_DP = 6f

/// Where a centred stack of lines goes on a round display, and how much it
/// has to shrink to get there. [top] is the stack's top edge; every line is
/// drawn at [scale] of its measured size.
internal data class RoundFit(val scale: Float, val top: Float)

/// Fits a stack of centred lines (each a measured width and height, [gap]
/// apart) between [minTop] and [bottom] on a round display of [screen] across,
/// with every corner of every line at least [safeInset] inside the bezel.
///
/// The stack is drawn at the largest scale, never above 1, at which such a
/// place exists, and centred in the slack it has there. A stack that fits as
/// measured is not enlarged. Font scale, a long elapsed time and an extra
/// status line all make the stack bigger than the face; this is what keeps
/// them on it instead of under the buttons or past the bezel.
internal fun roundFit(
    lines: List<Pair<Float, Float>>,
    gap: Float,
    screen: Float,
    safeInset: Float,
    minTop: Float,
    bottom: Float,
): RoundFit {
    if (lines.isEmpty()) return RoundFit(1f, minTop)
    val r = screen / 2f
    val safe = r - safeInset
    val total = lines.sumOf { it.second.toDouble() }.toFloat() + gap * (lines.size - 1)

    fun range(scale: Float): Pair<Float, Float>? {
        var lo = minTop
        var hi = bottom - scale * total
        var offset = 0f
        for ((w, h) in lines) {
            val half = scale * w / 2f
            if (half > safe) return null
            val dy = sqrt(safe * safe - half * half)
            lo = max(lo, r - dy - scale * offset)
            hi = min(hi, r + dy - scale * (offset + h))
            offset += h + gap
        }
        return if (lo <= hi) lo to hi else null
    }

    var scale = 1f
    while (scale > ROUND_FIT_MIN_SCALE) {
        range(scale)?.let { (lo, hi) -> return RoundFit(scale, (lo + hi) / 2f) }
        scale -= 0.01f
    }
    return RoundFit(ROUND_FIT_MIN_SCALE, max(minTop, bottom - ROUND_FIT_MIN_SCALE * total))
}

/// Below this the stack is unreadable whatever it holds; a face that needs
/// less has too many lines on it, which the round-fit tests refuse.
internal const val ROUND_FIT_MIN_SCALE = 0.4f

/// A centred column for a round face: its children stack top to bottom and
/// are placed by [roundFit], so they end above [bottom], start below [minTop]
/// and stay [safeInset] inside the bezel at any font scale. Fills its parent,
/// which has to be the whole display.
@Composable
internal fun RoundFitColumn(
    bottom: Dp,
    modifier: Modifier = Modifier,
    minTop: Dp = 0.dp,
    safeInset: Dp = ROUND_SAFE_INSET,
    content: @Composable () -> Unit,
) {
    Layout(content = content, modifier = modifier) { measurables, constraints ->
        val width = constraints.maxWidth
        val widest = width * ROUND_FIT_LINE_FRACTION
        // A line is measured at its natural width, so a figure is never cut
        // short; a sentence (`roundFitWrap`) wraps at the widest a line may be.
        val placeables = measurables.map {
            it.measure(if (it.layoutId == ROUND_FIT_WRAP) Constraints(maxWidth = widest.roundToInt()) else Constraints())
        }
        // One long line gives up its own size before the whole stack does, so
        // "152 bpm · Zone 3 · Lap 16" at a large font does not shrink the time.
        val own = placeables.map { min(1f, widest / it.width.coerceAtLeast(1)) }
        val fit = roundFit(
            lines = placeables.mapIndexed { i, p -> p.width * own[i] to p.height * own[i] },
            gap = 0f,
            screen = width.toFloat(),
            safeInset = safeInset.toPx(),
            minTop = minTop.toPx(),
            bottom = bottom.toPx(),
        )
        layout(width, constraints.maxHeight) {
            var offset = 0f
            placeables.forEachIndexed { i, p ->
                p.placeWithLayer(
                    x = (width - p.width) / 2,
                    y = (fit.top + fit.scale * offset).roundToInt(),
                ) {
                    scaleX = fit.scale * own[i]
                    scaleY = fit.scale * own[i]
                    transformOrigin = TransformOrigin(0.5f, 0f)
                }
                offset += p.height * own[i]
            }
        }
    }
}

/// Marks a [RoundFitColumn] child as a sentence that may wrap.
internal fun Modifier.roundFitWrap(): Modifier = layoutId(ROUND_FIT_WRAP)

private const val ROUND_FIT_WRAP = "round-fit-wrap"

/// The widest a single line of the stack may be, as a share of the face.
private const val ROUND_FIT_LINE_FRACTION = 0.8f

/// How far inside the bezel the running and summary faces keep everything:
/// clear of the route-progress ring and of the display's own edge.
internal val ROUND_SAFE_INSET = 7.dp

/// Fades this content to nothing over its bottom [length], so a list that
/// stops above a pinned control ends softly instead of on a hard cut through a
/// line of text. An alpha mask (`DstIn`): the gradient's colour is never
/// drawn, only its alpha, so it is no theme colour.
internal fun Modifier.fadeOutBottom(length: Dp): Modifier =
    graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
        .drawWithContent {
            drawContent()
            val fade = (length.toPx() / size.height).coerceIn(0f, 1f)
            drawRect(
                Brush.verticalGradient(
                    0f to Color.Black,
                    1f - fade to Color.Black,
                    1f to Color.Transparent,
                ),
                blendMode = BlendMode.DstIn,
            )
        }
