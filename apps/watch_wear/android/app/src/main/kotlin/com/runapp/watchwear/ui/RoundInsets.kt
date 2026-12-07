package com.runapp.watchwear.ui

import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.Dp
import kotlin.math.max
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
