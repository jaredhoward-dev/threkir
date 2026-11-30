package com.runapp.watchwear

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant

/// The checkpoint cues on the wrist (#1438, decisions § 2646): "Checkpoint 2
/// of 6" as each is passed and "Missed checkpoint 3" once when the runner
/// gets past one unpassed, by the phone tracker's rule (§ 2642). Over every
/// run in `fixtures/park_course_runs.json` the timer warns exactly where the
/// attempt card reports `skipped_checkpoint`, naming the same checkpoint, and
/// never on a run the board times; plus a straight synthetic course for the
/// once-only, clear-on-return and finish-box rules.
class LiveCourseCheckpointCuesTest {

    private val root: JsonObject = run {
        val f = WearLocales.findUp("fixtures/park_course_runs.json")
            ?: error("fixtures/park_course_runs.json not found")
        Json.parseToJsonElement(f.readText()).jsonObject
    }
    private val baseMs = Instant.parse(root["base_time"]!!.jsonPrimitive.content).toEpochMilli()
    private val courses = root["courses"]!!.jsonArray.map { it.jsonObject }
    private val cases = root["cases"]!!.jsonArray.map { it.jsonObject }

    private fun gate(o: JsonObject) = Gate(
        lat = o["lat"]!!.jsonPrimitive.double,
        lng = o["lng"]!!.jsonPrimitive.double,
        bearingDeg = o["bearing_deg"]!!.jsonPrimitive.double,
        halfWidthM = o["half_width_m"]!!.jsonPrimitive.double,
    )

    private fun line(c: JsonObject): List<GatePoint> {
        val f = WearLocales.findUp(c["geojson"]!!.jsonPrimitive.content) ?: error("geojson not found")
        val gj = Json.parseToJsonElement(f.readText()).jsonObject
        val feature = gj["features"]!!.jsonArray.map { it.jsonObject }
            .first { it["geometry"]!!.jsonObject["type"]!!.jsonPrimitive.content == "LineString" }
        return feature["geometry"]!!.jsonObject["coordinates"]!!.jsonArray.map {
            val p = it.jsonArray
            GatePoint(p[1].jsonPrimitive.double, p[0].jsonPrimitive.double)
        }
    }

    private fun spec(c: JsonObject) = CourseTimingSpec(
        distanceM = c["distance_m"]!!.jsonPrimitive.double,
        startGate = gate(c["start_gate"]!!.jsonObject),
        endGate = gate(c["end_gate"]!!.jsonObject),
        checkpoints = c["checkpoints"]!!.jsonArray.map {
            val p = it.jsonObject
            GatePoint(p["lat"]!!.jsonPrimitive.double, p["lng"]!!.jsonPrimitive.double)
        },
        line = line(c),
    )

    private data class Fix(val lat: Double, val lng: Double, val tMs: Double)

    private fun decode(track: JsonObject): List<Fix> {
        val first = track["first"]!!.jsonArray.map { it.jsonPrimitive.long }
        val d = track["d"]!!.jsonArray.map { it.jsonPrimitive.long }
        val gaps = track["gaps"]!!.jsonArray.associate {
            val g = it.jsonArray
            g[0].jsonPrimitive.int to g[1].jsonPrimitive.int
        }
        var lat = first[0]
        var lng = first[1]
        var t = 0L
        val out = mutableListOf(Fix(lat / 1e6, lng / 1e6, baseMs.toDouble()))
        for (i in 1..d.size / 2) {
            lat += d[2 * i - 2]
            lng += d[2 * i - 1]
            t += (gaps[i] ?: 1)
            out.add(Fix(lat / 1e6, lng / 1e6, (baseMs + t * 1000).toDouble()))
        }
        return out
    }

    private fun feed(timer: LiveCourseTimer, fixes: List<Fix>): List<CourseEvent> {
        val events = mutableListOf<CourseEvent>()
        for (f in fixes) events += timer.offer(f.lat, f.lng, f.tMs)
        return events
    }

    @Test
    fun `the missed-checkpoint warning agrees with the attempt card on every fixture run`() {
        val bySlug = courses.associate { it["slug"]!!.jsonPrimitive.content to spec(it) }
        var warned = 0
        for (c in cases) {
            val key = c["key"]!!.jsonPrimitive.content
            val slug = c["course"]!!.jsonPrimitive.content
            val timer = LiveCourseTimer(bySlug.getValue(slug))
            val events = feed(timer, decode(c["track"]!!.jsonObject))
            val missed = events.filterIsInstance<CourseEvent.MissedCheckpoint>().map { it.number }
            val attempt = c["attempts"]!!.jsonObject[slug]?.jsonObject
            val skipped = attempt?.get("outcome")?.jsonPrimitive?.content == "skipped_checkpoint"
            val want = if (skipped) listOf(attempt!!["missed_checkpoint"]!!.jsonPrimitive.intOrNull!!) else emptyList()
            assertEquals("$key: missed", want, missed)
            if (c["matched"]!!.jsonObject[slug] != null) assertTrue("$key: warned on a timed run", missed.isEmpty())
            warned += missed.size
        }
        assertEquals("the three skipped-checkpoint runs", 3, warned)
    }

    @Test
    fun `a clean run says each checkpoint once, in order, between the start and the finish`() {
        for (c in cases.filter { it["key"]!!.jsonPrimitive.content.endsWith("_clean") }) {
            val key = c["key"]!!.jsonPrimitive.content
            val course = courses.first { it["slug"] == c["course"] }
            val s = spec(course)
            val events = feed(LiveCourseTimer(s), decode(c["track"]!!.jsonObject))
            val said = events.filterIsInstance<CourseEvent.Checkpoint>()
            assertTrue("$key: none said", said.isNotEmpty())
            assertEquals(key, said.map { it.number }.sorted().distinct(), said.map { it.number })
            assertTrue(key, said.all { it.count == s.checkpoints.size })
            val start = events.indexOfFirst { it is CourseEvent.Started }
            val finish = events.indexOfFirst { it is CourseEvent.Finished }
            for ((i, e) in events.withIndex()) {
                if (e !is CourseEvent.Checkpoint) continue
                assertTrue("$key: before the start", i > start)
                assertTrue("$key: after the finish", i < finish)
            }
        }
    }

    // A straight 1 km course due north from (0, 0): start line at 0 m, finish
    // at 1000 m, checkpoints at 250, 500 and 750 m.
    private val mPerDeg = 111_195.0
    private fun at(northM: Double, eastM: Double = 0.0) = GatePoint(northM / mPerDeg, eastM / mPerDeg)
    private val straight = CourseTimingSpec(
        distanceM = 1000.0,
        startGate = Gate(lat = 0.0, lng = 0.0, bearingDeg = 0.0, halfWidthM = 15.0),
        endGate = Gate(lat = 1000.0 / mPerDeg, lng = 0.0, bearingDeg = 0.0, halfWidthM = 15.0),
        checkpoints = listOf(at(250.0), at(500.0), at(750.0)),
        line = (0..20).map { at(it * 50.0) },
    )

    /// 1 Hz fixes at 4 m/s along [legs] of (north, east) waypoints.
    private fun path(vararg legs: Pair<Double, Double>): List<Fix> {
        val out = mutableListOf<Fix>()
        var t = 0.0
        for (k in 0 until legs.size - 1) {
            val (n0, e0) = legs[k]
            val (n1, e1) = legs[k + 1]
            val len = Math.hypot(n1 - n0, e1 - e0)
            val steps = maxOf(1, (len / 4.0).toInt())
            for (s in (if (k == 0) 0 else 1)..steps) {
                val f = s.toDouble() / steps
                val p = at(n0 + f * (n1 - n0), e0 + f * (e1 - e0))
                out.add(Fix(p.lat, p.lng, t))
                t += 1000.0
            }
        }
        return out
    }

    @Test
    fun `every checkpoint passed is said once and the run finishes`() {
        val timer = LiveCourseTimer(straight)
        val events = feed(timer, path(-30.0 to 0.0, 1040.0 to 0.0))
        assertEquals(listOf(1, 2, 3), events.filterIsInstance<CourseEvent.Checkpoint>().map { it.number })
        assertTrue(events.none { it is CourseEvent.MissedCheckpoint })
        assertEquals(1, events.count { it is CourseEvent.Finished })
        assertNull(timer.missedCheckpoint)
    }

    @Test
    fun `a checkpoint skipped is warned once, and going back for it clears it`() {
        // Out round checkpoint 2 by 120 m east, back onto the line by 650 m,
        // then on to 720 m: past checkpoint 2 by more than the tolerance.
        val timer = LiveCourseTimer(straight)
        val skip = path(-30.0 to 0.0, 400.0 to 0.0, 500.0 to 120.0, 620.0 to 0.0, 720.0 to 0.0, 700.0 to 0.0, 720.0 to 0.0)
        val events = feed(timer, skip)
        assertEquals(listOf(2), events.filterIsInstance<CourseEvent.MissedCheckpoint>().map { it.number })
        assertEquals(listOf(1), events.filterIsInstance<CourseEvent.Checkpoint>().map { it.number })
        assertEquals(2, timer.missedCheckpoint)

        // Back to checkpoint 2 and on (the detour puts it past the length
        // guard, so the board would not time it; the cues still follow).
        val tail = path(720.0 to 0.0, 500.0 to 0.0, 1040.0 to 0.0).drop(1)
            .map { it.copy(tMs = skip.last().tMs + 1000.0 + it.tMs) }
        val more = feed(timer, tail)
        assertEquals(listOf(2, 3), more.filterIsInstance<CourseEvent.Checkpoint>().map { it.number })
        assertTrue(more.none { it is CourseEvent.MissedCheckpoint })
        assertNull(timer.missedCheckpoint)
    }

    @Test
    fun `entering the finish box without the last checkpoint warns`() {
        // Round checkpoint 3 by 120 m east, back on the line only 20 m before
        // the finish line: within the tolerance of nothing past it until the box.
        val timer = LiveCourseTimer(straight)
        val events = feed(timer, path(-30.0 to 0.0, 650.0 to 0.0, 750.0 to 120.0, 1010.0 to 0.0))
        val missed = events.filterIsInstance<CourseEvent.MissedCheckpoint>()
        assertEquals(listOf(3), missed.map { it.number })
        assertTrue(events.none { it is CourseEvent.Finished })
    }

    @Test
    fun `a course with no line still warns at the finish box`() {
        val timer = LiveCourseTimer(straight.copy(line = emptyList()))
        val events = feed(timer, path(-30.0 to 0.0, 650.0 to 0.0, 750.0 to 120.0, 1010.0 to 0.0))
        assertEquals(listOf(3), events.filterIsInstance<CourseEvent.MissedCheckpoint>().map { it.number })
    }

    @Test
    fun `nothing about checkpoints is said after the first finish`() {
        // A loop course whose finish is its start: two laps.
        val loop = straight.copy(
            endGate = straight.startGate,
            checkpoints = listOf(at(300.0, 0.0), at(300.0, 300.0)),
            distanceM = 1200.0,
            line = listOf(at(0.0), at(300.0), at(300.0, 300.0), at(0.0, 300.0), at(0.0)),
        )
        val lap = arrayOf(-20.0 to 0.0, 300.0 to 0.0, 300.0 to 300.0, 0.0 to 300.0, -20.0 to 0.0)
        val timer = LiveCourseTimer(loop)
        val events = feed(timer, path(*lap, *lap.drop(1).toTypedArray()))
        val first = events.indexOfFirst { it is CourseEvent.Finished }
        assertTrue("one lap finished", first >= 0)
        assertTrue(events.drop(first + 1).none { it is CourseEvent.Checkpoint || it is CourseEvent.MissedCheckpoint })
    }

    @Test
    fun `the running line says the checkpoint, then a missed one until it is passed, and the finish wins`() {
        var cue = courseCueAfter(null, listOf(CourseEvent.Started(0.0)))
        cue = courseCueAfter(cue, listOf(CourseEvent.Checkpoint(1, 3)))
        assertEquals(CourseCueView(finishedS = null, checkpoint = 1, checkpointCount = 3), cue)
        cue = courseCueAfter(cue, listOf(CourseEvent.MissedCheckpoint(2, 3)))
        assertEquals(2, cue!!.missed)
        cue = courseCueAfter(cue, listOf(CourseEvent.Checkpoint(2, 3)))
        assertNull(cue!!.missed)
        assertEquals(null, cue.withMissed(null)!!.missed)
        assertEquals(3, cue.withMissed(3)!!.missed)
        cue = courseCueAfter(cue, listOf(CourseEvent.Finished(0.0, 600_000.0)))
        assertEquals(600.0, cue!!.finishedS!!, 0.0)
        assertEquals(cue, courseCueAfter(cue, listOf(CourseEvent.MissedCheckpoint(1, 3))))
        assertEquals(cue, cue.withMissed(1))

        val strings = mapOf(
            R.string.course_timing_started to "Timing started",
            R.string.course_checkpoint to "Checkpoint %d of %d",
            R.string.course_missed_checkpoint to "Missed checkpoint %d",
            R.string.course_finished to "Finished! %s",
            R.string.course_finished_best to "Finished! Best %s",
        )
        val get = { id: Int, args: Array<out Any> -> String.format(strings.getValue(id), *args) }
        assertEquals("Timing started", courseCueLabel(CourseCueView(finishedS = null), get))
        assertEquals("Checkpoint 2 of 3", courseCueLabel(CourseCueView(null, checkpoint = 2, checkpointCount = 3), get))
        assertEquals(
            "Missed checkpoint 3",
            courseCueLabel(CourseCueView(null, checkpoint = 2, checkpointCount = 3, missed = 3), get),
        )
        assertEquals("Finished! 10:00", courseCueLabel(CourseCueView(600.0, laps = 1, missed = 3), get))
    }

    // The three measurements decisions § 2648 aligned with the attempt card.

    /// A fix at (north, east) metres at second [t].
    private fun fix(north: Double, east: Double, t: Double): Fix {
        val p = at(north, east)
        return Fix(p.lat, p.lng, t * 1000.0)
    }

    @Test
    fun `a fix on a repeated timestamp is placed on the course line, as the card places it`() {
        // Round checkpoint 2 and back near the line at 520 m, 30 m east (36 m
        // from the checkpoint, so not passed, and placed short of 535 m).
        // Two fixes on the next fix's timestamp sit at 560 and 600 m on the
        // line: the timer skips them, the card does not, and 600 m is past
        // checkpoint 2 by more than the tolerance.
        val fixes = path(-30.0 to 0.0, 400.0 to 0.0, 460.0 to 100.0, 520.0 to 30.0).toMutableList()
        val t = fixes.last().tMs
        fixes += Fix(at(560.0).lat, at(560.0).lng, t)
        fixes += Fix(at(600.0).lat, at(600.0).lng, t)
        fixes += fix(520.0, 30.0, t / 1000.0 + 15)
        val timer = LiveCourseTimer(straight)
        val events = feed(timer, fixes)
        assertEquals(listOf(2), events.filterIsInstance<CourseEvent.MissedCheckpoint>().map { it.number })
        // Without the two, nothing places the runner past it.
        val without = feed(LiveCourseTimer(straight), fixes.filterIndexed { k, _ -> k != fixes.size - 3 && k != fixes.size - 2 })
        assertTrue(without.none { it is CourseEvent.MissedCheckpoint })
    }

    /// Checkpoint 3 off the straight path, so a straight run never passes it,
    /// and no line, so only the finish entry can warn.
    private val offPath = straight.copy(checkpoints = listOf(at(250.0), at(500.0), at(750.0, 60.0)), line = emptyList())

    @Test
    fun `the length guard runs from the start crossing to the finish crossing, as the card measures`() {
        // Fixes every 9 s: 38 m behind the start line, 2 m past it, on in
        // 40 m steps to 962 m, then 999 m and 1037 m. The card measures start
        // edge to finish edge, 1000 m; the fix after the start to the fix
        // after the finish would be 1035 m. A lower bound of 1020 m is
        // between the two: the card does not report the miss, so the wrist
        // must not either; at 990 m both do.
        val north = listOf(-38.0) + (0..24).map { 2.0 + 40.0 * it } + listOf(999.0, 1037.0)
        val fixes = north.mapIndexed { k, n -> fix(n, 0.0, 9.0 * k) }
        fun missed(bound: Double) = feed(
            LiveCourseTimer(offPath.copy(distanceM = bound / (1 - COURSE_LENGTH_TOLERANCE))),
            fixes,
        ).also { ev ->
            assertTrue(ev.any { it is CourseEvent.Started })
            assertTrue(ev.none { it is CourseEvent.Finished })
        }.filterIsInstance<CourseEvent.MissedCheckpoint>().map { it.number }
        assertEquals(emptyList<Int>(), missed(1020.0))
        assertEquals(listOf(3), missed(990.0))
    }

    @Test
    fun `a finish entered across a GPS dropout without the last checkpoint warns`() {
        // 4 m/s to 900 m, then 90 s with no fix, then 30 m past the finish
        // line: past the box's depth, across a gap the line rule refuses.
        val fixes = path(-30.0 to 0.0, 900.0 to 0.0).toMutableList()
        fixes += fix(1030.0, 0.0, fixes.last().tMs / 1000.0 + 90)
        val events = feed(LiveCourseTimer(offPath), fixes)
        assertTrue(events.none { it is CourseEvent.Finished })
        assertEquals(listOf(3), events.filterIsInstance<CourseEvent.MissedCheckpoint>().map { it.number })
    }
}
