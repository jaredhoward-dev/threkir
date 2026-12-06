package com.runapp.watchwear.ui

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
