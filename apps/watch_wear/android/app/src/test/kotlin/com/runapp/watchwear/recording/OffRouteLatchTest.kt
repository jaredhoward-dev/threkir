package com.runapp.watchwear.recording

import com.runapp.watchwear.KotlinSources
import com.runapp.watchwear.recording.RouteMath.LatLng
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.math.PI
import kotlin.math.cos

/// The off-route alert belongs to the recording service: a buzz the run
/// screen made was lost whenever the screen was dimmed or covered.
class OffRouteLatchTest {

    // A kilometre due north from the fixture's origin; `at` is metres
    // along it and metres east of it.
    private val mPerDeg = 6_371_000.0 * PI / 180.0
    private fun at(alongM: Double, eastM: Double = 0.0) =
        LatLng(10.0 + alongM / mPerDeg, 20.0 + eastM / (mPerDeg * cos(10.0 * PI / 180.0)))
    private fun follower() = RouteFollower(RouteLine.of(listOf(at(0.0), at(1000.0)))!!)

    /// Joined and 100 m along, direction known.
    private fun underWay(): RouteFollower = follower().also { f ->
        for (m in 0..100 step 10) f.update(at(m.toDouble()))
    }

    @Test
    fun `it latches past 40 m and reports that fix only`() {
        val f = underWay()
        val latch = OffRouteLatch()
        assertFalse(latch.update(f.update(at(110.0, 39.0))))
        assertFalse(latch.isOff)
        assertTrue(latch.update(f.update(at(120.0, 41.0))))
        assertTrue(latch.isOff)
        assertFalse("a second buzz while still off", latch.update(f.update(at(130.0, 90.0))))
        assertTrue(latch.isOff)
    }

    @Test
    fun `it holds between 20 m and 40 m and clears within 20 m`() {
        val f = underWay()
        val latch = OffRouteLatch()
        latch.update(f.update(at(110.0, 60.0)))
        assertFalse(latch.update(f.update(at(120.0, 25.0))))
        assertTrue(latch.isOff)
        assertFalse(latch.update(f.update(at(130.0, 19.0))))
        assertFalse(latch.isOff)
    }

    @Test
    fun `leaving again buzzes again`() {
        val f = underWay()
        val latch = OffRouteLatch()
        assertTrue(latch.update(f.update(at(110.0, 50.0))))
        latch.update(f.update(at(120.0, 5.0)))
        assertFalse("30 m after a return is inside the limit", latch.update(f.update(at(130.0, 30.0))))
        assertTrue(latch.update(f.update(at(140.0, 41.0))))
    }

    @Test
    fun `a runner on the way to the route is not off it`() {
        val f = follower()
        val latch = OffRouteLatch()
        for (east in listOf(300.0, 200.0, 100.0, 60.0)) {
            val progress = f.update(at(500.0, east))!!
            assertEquals(RouteState.APPROACHING, progress.state)
            assertNull("no \"to go\" before the route is joined", progress.remainingM)
            assertFalse(latch.update(progress))
        }
        assertFalse(latch.isOff)
    }

    @Test
    fun `nothing is off route once the route is complete`() {
        val f = follower()
        val latch = OffRouteLatch()
        for (m in 0..1000 step 10) latch.update(f.update(at(m.toDouble())))
        val home = f.update(at(1000.0, 120.0))!!
        assertEquals(RouteState.COMPLETE, home.state)
        assertEquals(0.0, home.remainingM!!, 0.0)
        assertFalse(latch.update(home))
        assertFalse(latch.isOff)
    }

    @Test
    fun `a fix with no answer changes nothing`() {
        val f = underWay()
        val latch = OffRouteLatch()
        assertFalse(latch.update(null))
        assertFalse(latch.isOff)
        latch.update(f.update(at(110.0, 70.0)))
        assertFalse(latch.update(f.update(LatLng(Double.NaN, 20.0))))
        assertTrue(latch.isOff)
    }

    @Test
    fun `reset clears it for the next run`() {
        val latch = OffRouteLatch()
        latch.update(underWay().update(at(110.0, 70.0)))
        latch.reset()
        assertFalse(latch.isOff)
        assertTrue(latch.update(underWay().update(at(110.0, 70.0))))
    }

    @Test
    fun `the limits are the model's`() {
        assertEquals(40.0, RouteFollow.ON_ROUTE_M, 0.0)
        assertEquals(20.0, RouteFollow.BACK_ON_ROUTE_M, 0.0)
    }

    @Test
    fun `the service buzzes and publishes the latch, and the screen does neither`() {
        val root = KotlinSources.mainRoot()
        val service = KotlinSources.codeView(File(root, "com/runapp/watchwear/recording/RunRecordingService.kt").readText())
        assertTrue(
            "RunRecordingService.onGps must feed OffRouteLatch",
            service.contains("offRouteLatch.update(progress)"),
        )
        assertTrue(
            "the service must buzz on the fix that leaves the route",
            Regex("""if \(leftRoute\) \{\s*try \{\s*vibrate\(VibrationEffect\.createWaveform\(OffRouteLatch\.BUZZ_TIMINGS_MS""")
                .containsMatchIn(service),
        )
        assertTrue(
            "the latch must reach RecordingRepository for the screen and the always-on face",
            service.contains("offRoute = offRouteLatch.isOff"),
        )
        assertTrue("a new run must start on the route", service.contains("offRouteLatch.reset()"))
        assertTrue(
            "the latch and \"to go\" must read the route model, not a second matcher",
            service.contains("follower?.update(RouteMath.LatLng(p.lat, p.lng))") &&
                service.contains("routeRemainingM = progress?.remainingM") &&
                service.contains("routeFollower = RouteLine.of(routeWaypoints)?.let(::RouteFollower)"),
        )

        val screen = KotlinSources.codeView(File(root, "com/runapp/watchwear/ui/RunWatchApp.kt").readText())
        assertFalse(
            "RunningScreen must not keep its own off-route state: it is not composed while the watch is dimmed",
            screen.contains("wasOffRoute") || screen.contains("offRouteDistanceM > 40"),
        )
        val ambient = screen.substring(screen.indexOf("if (ambient) {"))
        val ambientBranch = ambient.substring(0, ambient.indexOf("return"))
        assertTrue("the always-on branch must draw the off-route line", ambientBranch.contains("offRouteLine"))
    }
}
