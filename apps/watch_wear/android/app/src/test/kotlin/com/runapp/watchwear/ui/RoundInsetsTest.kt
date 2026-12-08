package com.runapp.watchwear.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.hypot

class RoundInsetsTest {

    private val chip = 52f

    /// The furthest point of a chip's end circle from the screen centre, for a
    /// full-width chip whose top is at [top].
    private fun farthest(screen: Float, side: Float, top: Float): Float {
        val r = screen / 2f
        val cap = chip / 2f
        return hypot(r - side - cap, r - top - cap) + cap
    }

    @Test
    fun `the first chip's ends touch the bezel and no more, on every Wear size`() {
        // Small round (192 dp), Pixel Watch (~205 dp), large round (227 dp,
        // the 454 px face Play reviewed on).
        for (screen in listOf(192f, 205f, 227f)) {
            val side = screen * LIST_SIDE_FRACTION
            val top = roundTopInsetDp(screen, side, chip)
            assertEquals("screen $screen dp", screen / 2f, farthest(screen, side, top), 0.01f)
            assertTrue(
                "an inset 1 dp higher must put the corners past the bezel on $screen dp",
                farthest(screen, side, top - 1f) > screen / 2f,
            )
        }
    }

    @Test
    fun `the old fixed 30 dp top clipped the first chip on the large round face`() {
        assertTrue(farthest(227f, 10f, 30f) > 227f / 2f)
        assertTrue(roundTopInsetDp(227f, 227f * LIST_SIDE_FRACTION, chip) > 30f)
    }

    @Test
    fun `a chip no wider than its own ends needs no inset`() {
        assertEquals(0f, roundTopInsetDp(100f, 30f, chip), 0f)
    }

    @Test
    fun `the side inset is the top inset read the other way`() {
        for (screen in listOf(192f, 205f, 227f)) {
            for (height in listOf(36f, 44f, 52f)) {
                val side = screen * 0.1f
                val top = roundTopInsetDp(screen, side, height)
                assertEquals("screen $screen, row $height", side, roundSideInsetDp(screen, top, height), 0.01f)
            }
        }
    }

    @Test
    fun `a controls row sits as low as its outer buttons allow, and no lower`() {
        for (screen in listOf(192f, 205f, 227f)) {
            val c = roundControls(screen, count = 3)
            val d = c.diameter.value
            assertTrue("a $d dp control on $screen dp is under the touch target", d >= MIN_CONTROL_DP)
            val r = screen / 2f
            val centreY = c.top.value + d / 2f
            val outerX = d + c.gap.value
            val safe = r - ROUND_SAFE_INSET.value
            assertEquals("screen $screen", safe, hypot(outerX, centreY - r) + d / 2f, 0.01f)
            assertTrue(hypot(outerX, centreY + 1f - r) + d / 2f > safe)
        }
    }

    @Test
    fun `one control sits on the bottom of the safe circle`() {
        val c = roundControls(227f, count = 1)
        assertEquals(227f - ROUND_SAFE_INSET.value, c.top.value + c.diameter.value, 0.01f)
    }

    /// Every corner of every line of a fitted stack, as distances from the
    /// face's centre, plus the stack's bottom edge.
    private fun placed(lines: List<Pair<Float, Float>>, screen: Float, fit: RoundFit): Pair<Float, Float> {
        val r = screen / 2f
        var y = fit.top
        var far = 0f
        for ((w, h) in lines) {
            val half = fit.scale * w / 2f
            far = maxOf(far, hypot(half, y - r), hypot(half, y + fit.scale * h - r))
            y += fit.scale * h
        }
        return far to y
    }

    @Test
    fun `a stack that fits is left at its own size and centred in its slack`() {
        val lines = listOf(40f to 14f, 120f to 40f, 90f to 22f)
        val fit = roundFit(lines, gap = 0f, screen = 227f, safeInset = 7f, minTop = 7f, bottom = 146f)
        assertEquals(1f, fit.scale, 0f)
        val (far, end) = placed(lines, 227f, fit)
        assertTrue(far <= 227f / 2f - 7f)
        assertTrue(end <= 146f)
        assertTrue("the stack is pinned to an edge instead of centred", fit.top > 7f && end < 146f)
    }

    @Test
    fun `a stack too big for the face shrinks until every corner is inside`() {
        // A ten-hour elapsed time at Wear's largest font on a small round watch.
        val lines = listOf(50f to 20f, 205f to 60f, 130f to 32f, 190f to 24f, 185f to 24f)
        val fit = roundFit(lines, gap = 0f, screen = 192f, safeInset = 7f, minTop = 7f, bottom = 119f)
        assertTrue("an oversize stack was not shrunk", fit.scale < 1f)
        assertTrue("shrunk past readable", fit.scale > ROUND_FIT_MIN_SCALE)
        val (far, end) = placed(lines, 192f, fit)
        assertTrue("a corner is ${far - (96f - 7f)} dp past the safe circle", far <= 96f - 7f + 0.01f)
        assertTrue("the stack ends ${end - 119f} dp into the controls", end <= 119f + 0.01f)
        assertTrue(fit.top >= 7f)
        val looser = RoundFit(fit.scale + 0.02f, fit.top)
        val (farLooser, endLooser) = placed(lines, 192f, looser)
        assertTrue(
            "the stack was shrunk further than it had to be",
            farLooser > 96f - 7f || endLooser > 119f,
        )
    }

    @Test
    fun `three 44 dp rows fit above Start on the large face, whole and inside the bezel`() {
        val rows = preRunRows(227f, startHeightDp = 56f, round = true)
        assertTrue(rows.fits)
        assertEquals(PRE_RUN_ROW_DP, rows.rowHeight, 0f)
        val end = rows.top + 3 * rows.rowHeight + 2 * rows.gap
        assertTrue("Route ends ${end - (227f - 56f)} dp into Start", end <= 227f - 56f)
        chipFits(227f, rows)
        assertTrue(
            "what follows Route starts above the fold",
            end + 2 * rows.gap + rows.foldDp >= 227f - 56f,
        )
    }

    @Test
    fun `a small face gives up row height before it gives up a row`() {
        val rows = preRunRows(192f, startHeightDp = 48f, round = true)
        assertTrue(rows.fits)
        assertTrue(rows.rowHeight < PRE_RUN_ROW_DP && rows.rowHeight >= PRE_RUN_ROW_MIN_DP)
        assertTrue(rows.top + 3 * rows.rowHeight + 2 * rows.gap <= 192f - 48f)
        chipFits(192f, rows)
    }

    @Test
    fun `when three rows cannot fit the list scrolls at full row height`() {
        val rows = preRunRows(192f, startHeightDp = 72f, round = true)
        assertTrue(!rows.fits)
        assertEquals(PRE_RUN_ROW_DP, rows.rowHeight, 0f)
        chipFits(192f, rows)
    }

    private fun chipFits(screen: Float, rows: PreRunRows) {
        val r = screen / 2f
        val cap = rows.rowHeight / 2f
        val reach = hypot(r - rows.side - cap, r - rows.top - cap) + cap
        assertTrue("the first row's ends are ${reach - r} dp past the bezel on $screen dp", reach <= r)
        assertTrue(rows.side >= screen * LIST_SIDE_FRACTION)
    }
}
