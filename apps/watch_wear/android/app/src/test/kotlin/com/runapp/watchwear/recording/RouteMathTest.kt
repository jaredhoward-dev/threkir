package com.runapp.watchwear.recording

import com.runapp.watchwear.recording.RouteMath.LatLng
import org.junit.Assert.assertEquals
import org.junit.Test

/// The route's length and the share of it covered, which the progress ring
/// is drawn from. Where the runner is on the route is `RouteFollower`'s,
/// held to the shared fixture by `RouteFollowFixtureTest`.
class RouteMathTest {

    private val metreTolerance = 1.0

    private val berlinA = LatLng(52.5200, 13.4050)
    private val berlinB = LatLng(52.5200, 13.4065)

    @Test
    fun `haversineM matches equirectangular within tolerance for short segments`() {
        val h = RouteMath.haversineM(berlinA.lat, berlinA.lng, berlinB.lat, berlinB.lng)
        // ~1.5e-3 degrees at lat 52.52 × ~67,800 m/°lng ≈ 101 m.
        assertEquals(101.7, h, metreTolerance)
    }

    @Test
    fun `lengthM sums the legs and is zero for less than a line`() {
        val leg = RouteMath.haversineM(0.0, 0.0, 0.0, 0.01)
        val line = listOf(RouteMath.LatLng(0.0, 0.0), RouteMath.LatLng(0.0, 0.01), RouteMath.LatLng(0.0, 0.03))
        assertEquals(3 * leg, RouteMath.lengthM(line), 0.01)
        assertEquals(0.0, RouteMath.lengthM(line.take(1)), 0.0)
        assertEquals(0.0, RouteMath.lengthM(emptyList()), 0.0)
    }

    @Test
    fun `coveredFraction is the share of the route behind the runner`() {
        assertEquals(0.64f, RouteMath.coveredFraction(10_000.0, 3_600.0)!!, 1e-6f)
        assertEquals(0f, RouteMath.coveredFraction(10_000.0, 10_000.0)!!, 0f)
        assertEquals(1f, RouteMath.coveredFraction(10_000.0, 0.0)!!, 0f)
    }

    @Test
    fun `coveredFraction stays in range when the match overshoots either end`() {
        assertEquals(0f, RouteMath.coveredFraction(10_000.0, 10_250.0)!!, 0f)
        assertEquals(1f, RouteMath.coveredFraction(10_000.0, -3.0)!!, 0f)
    }

    @Test
    fun `coveredFraction is null with no route or no match, so no ring is drawn`() {
        assertEquals(null, RouteMath.coveredFraction(0.0, 0.0))
        assertEquals(null, RouteMath.coveredFraction(10_000.0, null))
        assertEquals(null, RouteMath.coveredFraction(10_000.0, Double.NaN))
    }
}
