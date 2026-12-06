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
}
