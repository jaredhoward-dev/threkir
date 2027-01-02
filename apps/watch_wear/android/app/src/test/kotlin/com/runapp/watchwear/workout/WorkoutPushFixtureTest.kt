package com.runapp.watchwear.workout

import java.io.File
import java.time.LocalDate
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/// The phone -> watch today's-workout payload, read off the fixture the phone's
/// encoder is held to (`apps/mobile_android/test/watch_workout_push_test.dart`)
/// and the watchOS decoder reads too (`PushedWorkoutTests.swift`). A payload
/// the phone writes must decode here to the same steps; every rejected shape
/// must be refused whole, never partly loaded.
class WorkoutPushFixtureTest {

    private val fixture: JsonObject = run {
        // Gradle runs tests with cwd = `apps/watch_wear/android/app`.
        val f = File("../../../../fixtures/watch_workout_payload.json")
        Json.parseToJsonElement(f.readText()).jsonObject
    }

    private fun decode(payload: JsonObject): WorkoutPush = parseWorkoutPush(payload.toString())

    @Test
    fun `every payload the phone writes decodes to its steps`() {
        val cases = fixture["cases"]!!.jsonArray
        assertTrue("fixture has no cases", cases.isNotEmpty())
        for (c in cases) {
            val case = c.jsonObject
            val payload = case["payload"]!!.jsonObject
            val push = decode(payload)
            assertTrue("${case["name"]}: $push", push is WorkoutPush.Workout)
            val w = (push as WorkoutPush.Workout).workout
            assertEquals(payload["plan_workout_id"]!!.jsonPrimitive.content, w.planWorkoutId)
            assertEquals(
                LocalDate.parse(payload["scheduled_date"]!!.jsonPrimitive.content),
                w.scheduledDate,
            )
            assertEquals(payload["workout_kind"]!!.jsonPrimitive.content, w.workoutKind)
            assertEquals(payload["unpaced"]!!.jsonPrimitive.content.toBoolean(), w.unpaced)
            val want = payload["steps"]!!.jsonArray
            assertEquals(want.size, w.steps.size)
            for ((i, el) in want.withIndex()) {
                val s = el.jsonObject
                val got = w.steps[i]
                assertEquals("step $i kind", s["kind"]!!.jsonPrimitive.content, got.kind.token)
                assertEquals("step $i rep_index", s["rep_index"]?.jsonPrimitive?.int, got.repIndex)
                assertEquals("step $i rep_total", s["rep_total"]?.jsonPrimitive?.int, got.repTotal)
                assertEquals("step $i distance", s["distance_m"]?.jsonPrimitive?.int, got.distanceM)
                assertEquals("step $i duration", s["duration_s"]?.jsonPrimitive?.int, got.durationS)
                assertEquals("step $i pace", s["pace_s_per_km"]!!.jsonPrimitive.int, got.paceSPerKm)
                assertEquals(
                    "step $i tolerance",
                    s["tolerance_s_per_km"]!!.jsonPrimitive.int,
                    got.toleranceSPerKm,
                )
            }
        }
    }

    @Test
    fun `the nothing-today payloads clear rather than reject`() {
        for (p in fixture["none_payloads"]!!.jsonArray) {
            assertEquals("$p", WorkoutPush.None, decode(p.jsonObject))
        }
    }

    @Test
    fun `every rejected shape is refused whole`() {
        val rejected = fixture["rejected_payloads"]!!.jsonArray
        assertTrue(rejected.isNotEmpty())
        for (r in rejected) {
            val entry = r.jsonObject
            assertEquals(
                entry["why"]!!.jsonPrimitive.content,
                WorkoutPush.Rejected,
                decode(entry["payload"]!!.jsonObject),
            )
        }
    }

    @Test
    fun `text that is not a JSON object is rejected`() {
        for (raw in listOf(null, "", "not json", "[1,2]", "1")) {
            assertEquals("$raw", WorkoutPush.Rejected, parseWorkoutPush(raw))
        }
    }

    @Test
    fun `more steps than the cap is rejected rather than truncated`() {
        fun payload(n: Int) = buildJsonObject {
            put("v", 1)
            put("plan_workout_id", "x")
            put("scheduled_date", "2026-10-16")
            put("workout_kind", "interval")
            put("unpaced", false)
            put("steps", buildJsonArray {
                repeat(n) {
                    add(buildJsonObject {
                        put("kind", "rep")
                        put("distance_m", 200)
                        put("pace_s_per_km", 240)
                        put("tolerance_s_per_km", 10)
                    })
                }
            })
        }
        assertTrue(decode(payload(MAX_WORKOUT_STEPS)) is WorkoutPush.Workout)
        assertEquals(WorkoutPush.Rejected, decode(payload(MAX_WORKOUT_STEPS + 1)))
    }

    @Test
    fun `an open session runs until the runner stops it`() {
        val case = fixture["cases"]!!.jsonArray.map { it.jsonObject }
            .first { it["name"]!!.jsonPrimitive.content == "open_note_only" }
        val w = (decode(case["payload"]!!.jsonObject) as WorkoutPush.Workout).workout
        assertTrue(w.steps.single().isOpen)
        val runner = WorkoutRunner(w)
        runner.onTotals(0.0, 0.0, 0L)
        assertEquals(emptyList<WorkoutEvent>(), runner.onTotals(30_000.0, 10_800.0, 1_000L))
        assertFalse(runner.isComplete)
        assertEquals("completed", runner.adherence())
    }

    @Test
    fun `a shortened session keeps its full step count`() {
        val payload = buildJsonObject {
            fixture["cases"]!!.jsonArray.first().jsonObject["payload"]!!.jsonObject
                .forEach { (k, v) -> put(k, v) }
            put("total_steps", 81)
        }
        val w = (decode(payload) as WorkoutPush.Workout).workout
        assertEquals(81, w.totalSteps)
        // Every step the watch holds, run in full, is still not the session.
        val runner = WorkoutRunner(w)
        runner.onTotals(0.0, 0.0, 0L)
        runner.onTotals(100_000.0, 30_000.0, 1_000L)
        assertTrue(runner.isComplete)
        assertEquals("partial", runner.adherence())
        val full = WorkoutRunner(w.copy(totalSteps = null))
        full.onTotals(0.0, 0.0, 0L)
        full.onTotals(100_000.0, 30_000.0, 1_000L)
        assertEquals("completed", full.adherence())
    }

    @Test
    fun `the review carries the workout's date in the phone's key and format`() {
        val payload = fixture["cases"]!!.jsonArray.first().jsonObject["payload"]!!.jsonObject
        val w = (decode(payload) as WorkoutPush.Workout).workout
        val entries = WorkoutRunner(w).review().metadataEntries()
        assertEquals(
            payload["scheduled_date"]!!.jsonPrimitive.content,
            entries["plan_workout_date"]!!.jsonPrimitive.content,
        )
        assertEquals(w.planWorkoutId, entries["plan_workout_id"]!!.jsonPrimitive.content)
    }

    @Test
    fun `a workout is offered only on its own day`() {
        val payload = fixture["cases"]!!.jsonArray.first().jsonObject["payload"]!!.jsonObject
        val w = (decode(payload) as WorkoutPush.Workout).workout
        assertTrue(w.isFor(w.scheduledDate))
        assertFalse(w.isFor(w.scheduledDate.plusDays(1)))
        assertFalse(w.isFor(w.scheduledDate.minusDays(1)))
    }

    @Test
    fun `only a workout for today is offered`() {
        val payload = fixture["cases"]!!.jsonArray.first().jsonObject["payload"]!!.jsonObject
        val push = decode(payload)
        val day = (push as WorkoutPush.Workout).workout.scheduledDate
        assertEquals(push.workout, offeredWorkout(push, day, "runner-1"))
        assertEquals(null, offeredWorkout(push, day.plusDays(1), "runner-1"))
        assertEquals(null, offeredWorkout(WorkoutPush.None, day, "runner-1"))
        assertEquals(null, offeredWorkout(WorkoutPush.Rejected, day, "runner-1"))
        assertEquals(null, offeredWorkout(null, day, "runner-1"))
    }

    @Test
    fun `a workout is offered only to the account whose plan it is`() {
        val payload = fixture["cases"]!!.jsonArray.first().jsonObject["payload"]!!.jsonObject
        val push = decode(payload) as WorkoutPush.Workout
        val day = push.workout.scheduledDate
        assertEquals("runner-1", push.workout.ownerUserId)
        assertEquals(null, offeredWorkout(push, day, "runner-2"))
        assertEquals("nobody is signed in", null, offeredWorkout(push, day, null))
        val unnamed = decode(JsonObject(payload - "user_id")) as WorkoutPush.Workout
        assertEquals("one that names no account is nobody's", null, offeredWorkout(unnamed, day, "runner-1"))
        assertEquals(null, offeredWorkout(unnamed, day, null))
    }

    @Test
    fun `the payload version matches the phone writer`() {
        val src = File("../../../../apps/mobile_android/lib/watch_workout_push.dart").readText()
        val phone = Regex("""const int kWatchWorkoutPayloadVersion = (\d+);""").find(src)
            ?.groupValues?.get(1)?.toInt()
        assertEquals(phone, WORKOUT_PAYLOAD_VERSION)
    }
}
