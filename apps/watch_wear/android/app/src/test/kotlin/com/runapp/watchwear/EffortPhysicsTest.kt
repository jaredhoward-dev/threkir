package com.runapp.watchwear

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant
import kotlin.math.abs

/// The physics check against `fixtures/segment_effort_physics_cases.json`,
/// case for case with `segments.test.ts` and the phone's `segments_test.dart`:
/// the same refusal for every case, and the same world-best curve.
class EffortPhysicsTest {

    private val root: JsonObject = run {
        val f = WearLocales.findUp("fixtures/segment_effort_physics_cases.json")
            ?: error("fixtures/segment_effort_physics_cases.json not found")
        Json.parseToJsonElement(f.readText()).jsonObject
    }

    @Test
    fun `the world best follows the shared record table`() {
        val rows = root["worldBest"]!!.jsonArray.map { it.jsonObject }
        assertTrue(rows.isNotEmpty())
        for (row in rows) {
            val d = row["distance_m"]!!.jsonPrimitive.double
            val got = effortWorldBestSeconds(d)
            val want = row["seconds"]!!.jsonPrimitive.doubleOrNull
            if (want == null) {
                assertNull("$d m", got)
            } else {
                assertNotNull("$d m", got)
                assertTrue("$d m: $got", abs(got!! - want) < 1e-6)
            }
        }
    }

    @Test
    fun `every case gets the server's refusal`() {
        val cases = root["cases"]!!.jsonArray.map { it.jsonObject }
        assertEquals(27, cases.size)
        for (c in cases) {
            val name = c["name"]!!.jsonPrimitive.content
            val track = c["track"]!!.jsonArray.map {
                val p = it.jsonObject
                EffortFix(
                    lat = p["lat"]!!.jsonPrimitive.double,
                    lng = p["lng"]!!.jsonPrimitive.double,
                    tMs = Instant.parse(p["ts"]!!.jsonPrimitive.content).toEpochMilli().toDouble(),
                    mocked = p["mocked"]?.jsonPrimitive?.booleanOrNull == true,
                    offTrack = p["offTrack"]?.jsonPrimitive?.booleanOrNull == true,
                )
            }
            val refusal = effortPhysicsRefusal(
                track,
                startMs = Instant.parse(c["started_at"]!!.jsonPrimitive.content).toEpochMilli().toDouble(),
                timeSeconds = c["time_seconds"]!!.jsonPrimitive.double,
                segmentDistanceM = c["distance_m"]!!.jsonPrimitive.double,
                activityType = c["activity_type"]!!.jsonPrimitive.contentOrNull,
            )
            val want = c["refusal"]!!.jsonPrimitive.contentOrNull
            assertEquals(name, want, refusal?.wire)
        }
    }

    @Test
    fun `the on-foot sprint ceiling is the client bound held over 30 s`() {
        assertEquals(11.0, EFFORT_SPRINT_CEILING_FOOT_MPS, 0.0)
        assertEquals(30.0, EFFORT_SUSTAINED_WINDOW_S, 0.0)
    }
}
