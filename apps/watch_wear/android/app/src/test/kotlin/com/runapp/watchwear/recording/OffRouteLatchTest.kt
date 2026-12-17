package com.runapp.watchwear.recording

import com.runapp.watchwear.KotlinSources
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/// The off-route alert belongs to the recording service: a buzz the run
/// screen made was lost whenever the screen was dimmed or covered.
class OffRouteLatchTest {

    @Test
    fun `it latches past 40 m and reports that fix only`() {
        val latch = OffRouteLatch()
        assertFalse(latch.update(40.0))
        assertFalse(latch.isOff)
        assertTrue(latch.update(40.1))
        assertTrue(latch.isOff)
        assertFalse("a second buzz while still off", latch.update(90.0))
        assertTrue(latch.isOff)
    }

    @Test
    fun `it holds between 20 m and 40 m and clears under 20 m`() {
        val latch = OffRouteLatch()
        latch.update(60.0)
        assertFalse(latch.update(25.0))
        assertTrue(latch.isOff)
        assertFalse(latch.update(20.0))
        assertTrue(latch.isOff)
        assertFalse(latch.update(19.9))
        assertFalse(latch.isOff)
    }

    @Test
    fun `leaving again buzzes again`() {
        val latch = OffRouteLatch()
        assertTrue(latch.update(50.0))
        latch.update(5.0)
        assertFalse("30 m after a return is inside the limit", latch.update(30.0))
        assertTrue(latch.update(41.0))
    }

    @Test
    fun `a fix with no distance changes nothing`() {
        val latch = OffRouteLatch()
        assertFalse(latch.update(null))
        assertFalse(latch.update(Double.NaN))
        assertFalse(latch.isOff)
        latch.update(70.0)
        assertFalse(latch.update(null))
        assertFalse(latch.update(Double.POSITIVE_INFINITY))
        assertTrue(latch.isOff)
    }

    @Test
    fun `reset clears it for the next run`() {
        val latch = OffRouteLatch()
        latch.update(70.0)
        latch.reset()
        assertFalse(latch.isOff)
        assertTrue(latch.update(70.0))
    }

    @Test
    fun `the limits are the phone's`() {
        assertEquals(40.0, OffRouteLatch.OFF_ROUTE_TRIGGER_M, 0.0)
        assertEquals(20.0, OffRouteLatch.OFF_ROUTE_REARM_M, 0.0)
    }

    @Test
    fun `the service buzzes and publishes the latch, and the screen does neither`() {
        val root = KotlinSources.mainRoot()
        val service = KotlinSources.codeView(File(root, "com/runapp/watchwear/recording/RunRecordingService.kt").readText())
        assertTrue(
            "RunRecordingService.onGps must feed OffRouteLatch",
            service.contains("offRouteLatch.update(offRoute)"),
        )
        assertTrue(
            "the service must buzz on the fix that leaves the route",
            Regex("""if \(leftRoute\) \{\s*try \{\s*vibrate\(VibrationEffect\.createWaveform\(OffRouteLatch\.BUZZ_TIMINGS_MS""")
                .containsMatchIn(service),
        )
        assertTrue(
            "the latch must reach RecordingRepository for the screen and the always-on face",
            service.contains("offRoute = isOffRoute"),
        )
        assertTrue("a new run must start on the route", service.contains("offRouteLatch.reset()"))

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
