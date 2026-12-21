package com.runapp.watchwear

import com.runapp.watchwear.recording.TrackWriter
import java.io.File
import java.io.StringReader
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/// The shared cases of `run_altitude_test.dart` (core_models) for a watch run.
class TrackClimbTest {

    private fun climb(vararg eles: Double?, offTrackAt: Int = -1): Double? {
        val file = File.createTempFile("climb", ".json")
        try {
            val writer = TrackWriter(file)
            writer.open()
            eles.forEachIndexed { i, ele ->
                writer.append(
                    GpsPoint(lat = 47.37, lng = 8.54 + i * 0.0001, ele = ele, epochMs = 1_000L * i),
                    distM = i * 7.5,
                    offTrack = i == offTrackAt,
                )
            }
            writer.close()
            return file.reader().use { trackClimbMetres(it) }
        } finally {
            file.delete()
        }
    }

    @Test fun `counts a climb through the three metre band`() {
        assertEquals(24.0, climb(400.0, 408.0, 400.0, 408.0, 400.0, 408.0, 400.0)!!, 0.0)
        assertEquals(0.0, climb(400.0, 402.0, 400.0, 402.0)!!, 0.0)
        assertEquals(11.0, climb(0.0, 10.6)!!, 0.0)
        assertEquals(5.0, climb(-10.0, -5.0)!!, 0.0)
    }

    @Test fun `carries the last reading across a fix with no altitude`() {
        assertEquals(20.0, climb(400.0, null, 420.0)!!, 0.0)
    }

    @Test fun `an off-track fix is not on the line`() {
        assertEquals(5.0, climb(400.0, 480.0, 405.0, offTrackAt = 1)!!, 0.0)
    }

    @Test fun `no altitude is unknown, never zero`() {
        assertNull(climb(null, null))
        assertNull(climb())
        assertNull(climb(400.0, offTrackAt = 0))
        assertNull(trackClimbMetres(StringReader("")))
    }

    @Test fun `a track longer than one read is read whole`() {
        val eles = Array<Double?>(2_000) { 400.0 + it }
        assertEquals(1_998.0, climb(*eles)!!, 0.0)
    }
}
