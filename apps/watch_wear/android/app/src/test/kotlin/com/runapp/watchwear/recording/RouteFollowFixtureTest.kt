package com.runapp.watchwear.recording

import com.runapp.watchwear.recording.RouteMath.LatLng
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos

/// Replays `fixtures/route_follow_cases.json`, which the web model writes
/// (`pnpm gen:route-follow`), through the Wear OS port: every fix of every
/// case, every column of `answers` and `more`. A change to the model or to
/// the fixture fails here until `RouteFollower.kt` follows.
class RouteFollowFixtureTest {

    private val fixture: JsonObject =
        Json.parseToJsonElement(File("../../../../fixtures/route_follow_cases.json").readText()).jsonObject

    private val cases: List<JsonObject> = fixture["cases"]!!.jsonArray.map { it.jsonObject }

    private val mPerDeg = 6_371_000.0 * PI / 180.0

    private fun toPoint(xy: JsonElement): LatLng {
        val origin = fixture["origin"]!!.jsonObject
        val lat0 = origin["lat"]!!.jsonPrimitive.double
        val lng0 = origin["lng"]!!.jsonPrimitive.double
        val (x, y) = xy.jsonArray.map { it.jsonPrimitive.double }
        return LatLng(lat0 + y / mPerDeg, lng0 + x / (mPerDeg * cos(lat0 * PI / 180.0)))
    }

    private fun follow(case: JsonObject): List<RouteProgress> {
        val line = RouteLine.of(case["line"]!!.jsonArray.map(::toPoint))!!
        val fixes = case["fixes"]!!.jsonArray.map(::toPoint)
        val weak = case["credit"]!!.jsonArray.map { r ->
            r.jsonArray[0].jsonPrimitive.int until r.jsonArray[1].jsonPrimitive.int
        }
        val follower = RouteFollower(line)
        return fixes.indices.map { i ->
            if (weak.any { i in it }) {
                follower.credit(RouteFollow.metresBetween(fixes[i - 1], fixes[i]))!!
            } else {
                follower.update(fixes[i])!!
            }
        }
    }

    private fun metres(at: String, expected: JsonElement, actual: Double?) {
        if (expected is JsonNull) {
            assertNull(at, actual)
        } else {
            assertNotNull(at, actual)
            assertEquals(at, expected.jsonPrimitive.double, actual!!, 0.2)
        }
    }

    private fun degrees(at: String, expected: JsonElement, actual: Double?) {
        if (expected is JsonNull) {
            assertNull(at, actual)
        } else {
            assertNotNull(at, actual)
            val apart = abs(RouteFollow.turnBetween(actual!!, expected.jsonPrimitive.double))
            assertTrue("$at: $actual is not within 0.2 degrees of $expected", apart <= 0.2)
        }
    }

    @Test
    fun `the fixture holds the runs the model is held to`() {
        assertTrue("${cases.size} cases", cases.size >= 22)
        assertTrue(cases.count { it["credit"]!!.jsonArray.isNotEmpty() } >= 2)
        for (case in cases) {
            assertTrue("${case["key"]} has no run in it", case["fixes"]!!.jsonArray.size > 100)
        }
    }

    @Test
    fun `every case gives the model's answer at every fix`() {
        for (case in cases) {
            val key = case["key"]!!.jsonPrimitive.content
            val answers = follow(case)
            val expected = case["answers"]!!.jsonArray
            val more = case["more"]!!.jsonArray
            assertEquals("$key: answers", expected.size, answers.size)
            assertEquals("$key: more", more.size, answers.size)
            for (i in answers.indices) {
                val p = answers[i]
                val a: JsonArray = expected[i].jsonArray
                val at = "$key fix $i"
                assertEquals("$at: joined", a[0].jsonPrimitive.int == 1, p.joined)
                metres("$at: along", a[1], p.alongM)
                metres("$at: to go", a[2], p.remainingM)
                metres("$at: off", a[3], p.offRouteM)
                assertEquals(
                    "$at: direction",
                    when (a[4].jsonPrimitive.content) {
                        "f" -> RouteDirection.FORWARD
                        "r" -> RouteDirection.REVERSE
                        else -> RouteDirection.UNKNOWN
                    },
                    p.direction,
                )
                assertEquals("$at: lap", a[5].jsonPrimitive.int, p.lap)
                assertEquals("$at: complete", a[6].jsonPrimitive.int == 1, p.complete)
                assertEquals("$at: held", a[7].jsonPrimitive.int == 1, p.held)
                val m: JsonArray = more[i].jsonArray
                assertEquals(
                    "$at: state",
                    when (m[0].jsonPrimitive.content) {
                        "a" -> RouteState.APPROACHING
                        "f" -> RouteState.FOLLOWING
                        "o" -> RouteState.OFF_ROUTE
                        else -> RouteState.COMPLETE
                    },
                    p.state,
                )
                assertEquals(
                    "$at: basis",
                    when (m[1].jsonPrimitive.content) {
                        "m" -> ProgressBasis.MATCHED
                        "e" -> ProgressBasis.ESTIMATED
                        else -> ProgressBasis.HELD
                    },
                    p.basis,
                )
                assertEquals("$at: laps done", m[2].jsonPrimitive.int, p.lapsDone)
                degrees("$at: heading", m[3], p.headingDeg)
                metres("$at: back along", m[4], p.back?.alongM)
                metres("$at: back to go", m[5], p.back?.remainingM)
                degrees("$at: back bearing", m[6], p.back?.bearingDeg)
                degrees("$at: back turn", m[7], p.back?.turnDeg)
            }
        }
    }

    @Test
    fun `a replayed run ends where the run it replays ended`() {
        for (case in cases.filter { it["credit"]!!.jsonArray.isEmpty() }) {
            val key = case["key"]!!.jsonPrimitive.content
            val line = RouteLine.of(case["line"]!!.jsonArray.map(::toPoint))!!
            val fixes = case["fixes"]!!.jsonArray.map(::toPoint)
            val live = RouteFollower(line).also { f -> fixes.forEach { f.update(it) } }
            val restored = RouteFollower(line).also { it.replay(fixes) }
            assertEquals(key, live.progress, restored.progress)
        }
    }

    @Test
    fun `a line with nothing to follow is refused and a fix that is no position changes nothing`() {
        assertNull(RouteLine.of(emptyList()))
        assertNull(RouteLine.of(listOf(LatLng(10.0, 20.0))))
        assertNull(RouteLine.of(listOf(LatLng(10.0, 20.0), LatLng(10.0, 20.0))))
        assertNull(RouteLine.of(listOf(LatLng(10.0, 20.0), LatLng(Double.NaN, 20.0))))
        val follower = RouteFollower(RouteLine.of(listOf(LatLng(10.0, 20.0), LatLng(10.01, 20.0)))!!)
        assertNull(follower.credit(25.0))
        val first = follower.update(LatLng(10.0, 20.0))
        assertNull(follower.update(LatLng(Double.NaN, 20.0)))
        assertEquals(first, follower.progress)
    }

    @Test
    fun `a long track on a detailed line is replayed in strides within the budget`() {
        assertEquals(1, RouteFollow.replayStride(5_000, 511))
        assertEquals(4, RouteFollow.replayStride(360_000, 511))
    }
}
