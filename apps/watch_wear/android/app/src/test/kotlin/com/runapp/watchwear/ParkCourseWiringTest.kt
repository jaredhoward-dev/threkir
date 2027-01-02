package com.runapp.watchwear

import java.io.File
import org.junit.Assert.assertTrue
import org.junit.Test

/// The live course timing wiring (#1446) that lives in `RunViewModel`,
/// `RunRecordingService` and the running screen, which need a device to run:
/// read as source, so a refactor that drops a link fails here. The rule is
/// pinned in `LiveCourseTimerTest`, the payload in `ParkCourseBridgeTest`.
class ParkCourseWiringTest {

    private fun read(rel: String) = File("src/main/kotlin/com/runapp/watchwear/$rel").readText()

    private fun body(src: String, signature: String): String {
        val start = src.indexOf(signature)
        assertTrue("`$signature` not found", start >= 0)
        val open = src.indexOf('{', start)
        var depth = 0
        for (i in open until src.length) {
            when (src[i]) {
                '{' -> depth++
                '}' -> if (--depth == 0) return src.substring(open, i + 1)
            }
        }
        error("unbalanced `$signature`")
    }

    private val vm = read("RunViewModel.kt")
    private val service = read("recording/RunRecordingService.kt")
    private val ui = read("ui/RunWatchApp.kt")

    @Test
    fun `start builds the timer from the picked course, and every stored line fix feeds it at its stored ts`() {
        assertTrue(
            body(vm, "fun start(").contains("courseTimer = courseTimerFor(route, _state.value.courses, _state.value.activityType)"),
        )
        // The service publishes each fix right after the track file stores
        // it, in its own catch, an offTrack one flagged so the timer keeps it
        // off the line it times and reads it for a mocked fix alone.
        val gps = body(service, "private fun onGps(")
        val append = gps.indexOf("trackWriter?.append(p, distM = newDistance, offTrack = !track")
        val publish = gps.indexOf("publishCourseFix(p, offTrack = !track)")
        assertTrue("published right after the append", append >= 0 && publish > append)
        assertTrue("every stored fix, not just the line's", !gps.contains("if (track) publishCourseFix"))
        val pub = body(service, "private fun publishCourseFix(")
        assertTrue(pub.contains("CourseFixFeed.publish(CourseFix.of(runId, p, offTrack))"))
        assertTrue("L4: its own catch", pub.contains("catch (e: Throwable)"))
        // The view model reads the feed, not the conflated metrics, each fix
        // in its own catch, at the fix's stored instant, for this run only.
        assertTrue(body(vm, "init {").contains("observeCourseFixes()"))
        val observe = body(vm, "private fun observeCourseFixes(")
        assertTrue(observe.contains("CourseFixFeed.fixes.collect"))
        assertTrue(Regex("""try \{\s+advanceCourseTimer\(fix\)\s+\} catch""").containsMatchIn(observe))
        val advance = body(vm, "private fun advanceCourseTimer(")
        assertTrue(advance.contains("fix.runId != _state.value.thisRunId"))
        assertTrue(advance.contains("timer.offer(fix.lat, fix.lng, fix.epochMs.toDouble(), fix.mocked, fix.offTrack)"))
        assertTrue("never the latest point alone", !advance.contains("latestPoint"))
        assertTrue("the stage tick no longer feeds it", !body(vm, "private fun observeRecording(").contains("advanceCourseTimer"))
    }

    @Test
    fun `Stop settles the timer before the service stops, and a finished run drops it`() {
        val stop = body(vm, "fun stop(")
        val settle = stop.indexOf("settleCourseTimer()")
        assertTrue(settle >= 0 && settle < stop.indexOf("RunRecordingService.stop("))
        assertTrue(body(vm, "private suspend fun handleFinishedRun(").contains("courseTimer = null"))
    }

    @Test
    fun `every event buzzes and speaks through the service, which keeps each effect apart`() {
        val publish = body(vm, "private fun publishCourseEvents(")
        assertTrue(publish.contains("RunRecordingService.courseCue("))
        assertTrue(publish.contains("courseCueAfter("))
        assertTrue(service.contains("ACTION_COURSE_CUE -> when ("))
        assertTrue(service.contains("else -> courseCue(kind,"))
        val cue = body(service, "private fun courseCue(")
        assertTrue(cue.contains("vibrate("))
        assertTrue(cue.contains("courseCues?.announceCourse("))
        assertTrue("the buzz and the speech each catch", Regex("catch").findAll(cue).count() >= 2)
    }

    /// #1438: a checkpoint passed or missed buzzes and speaks through the
    /// same service path and voice gate, each effect apart, and the timer's
    /// missed checkpoint is restated so a restarted lap drops an old warning.
    @Test
    fun `checkpoint cues buzz and speak through the service, and the missed line follows the timer`() {
        val publish = body(vm, "private fun publishCourseEvents(")
        assertTrue(publish.contains("RunRecordingService.courseCheckpointCue(getApplication(), missed = false"))
        assertTrue(publish.contains("RunRecordingService.courseCheckpointCue(getApplication(), missed = true"))
        assertTrue(publish.contains(".withMissed(missed)"))
        assertTrue(body(vm, "private fun advanceCourseTimer(").contains("timer.missedCheckpoint"))
        assertTrue(service.contains("RACE_CUE_CHECKPOINT, RACE_CUE_MISSED -> courseCheckpointCue("))
        val cue = body(service, "private fun courseCheckpointCue(")
        assertTrue(cue.contains("vibratePaceAlert(tooSlow = true)"))
        assertTrue(cue.contains("vibrate(WorkoutHaptics.STEP"))
        assertTrue(cue.contains("courseCues?.announceCourseCheckpoint("))
        assertTrue("the buzz and the speech each catch", Regex("catch").findAll(cue).count() >= 2)
        assertTrue(read("ParkCourseBridge.kt").contains("line = waypoints.map { GatePoint(it.lat, it.lng) }"))
    }

    /// The phone's "Park courses" voice toggle (`voice_cue_types.park_course`)
    /// reaches the wrist: read from the universal bag, overridden by the
    /// phone's own value on the `/park_courses` push, carried through
    /// ACTION_START, and every spoken course line (start, checkpoint, missed,
    /// finish) goes through the gated announcer while the buzzes do not.
    @Test
    fun `every spoken course line is gated on the park_course cue toggle, and no buzz is`() {
        val settings = body(vm, "private fun applyUniversalPrefsAsync(")
        assertTrue(settings.contains("parkCourseCuesEnabled = settings.parkCourseCuesEnabled"))
        // The phone's own switch, carried by the `/park_courses` push, wins
        // over the universal bag at the start (decisions § 2652).
        assertTrue(body(vm, "private fun refreshParkCourses(").contains("phoneParkCourseVoice = push?.parkCourseVoice"))
        val start = body(vm, "fun start(")
        assertTrue(start.contains("parkCourseCuesEnabled = parkCourseCuesEnabled("))
        assertTrue(start.contains("phoneVoice = _state.value.phoneParkCourseVoice"))
        assertTrue(start.contains("universal = _state.value.parkCourseCuesEnabled"))
        // The phone's master switch rides the same push and wins over the
        // universal `voice_feedback_enabled` at the start (decisions § 2656).
        assertTrue(body(vm, "private fun refreshParkCourses(").contains("phoneVoiceFeedbackEnabled = push?.voiceFeedbackEnabled"))
        assertTrue(start.contains("voiceFeedbackEnabled = masterVoiceEnabled("))
        assertTrue(start.contains("phoneVoice = _state.value.phoneVoiceFeedbackEnabled"))
        assertTrue(start.contains("universal = _state.value.voiceFeedbackEnabled"))
        assertTrue(service.contains("parkCourseCuesEnabled = intent.getBooleanExtra(EXTRA_PARK_COURSE_CUES, true)"))
        assertTrue(service.contains("putExtra(EXTRA_PARK_COURSE_CUES, parkCourseCuesEnabled)"))
        assertTrue(Regex("""get\(\) = if \(parkCourseCuesEnabled\) cues else null""").containsMatchIn(service))
        for (sig in listOf("private fun courseCue(", "private fun courseCheckpointCue(")) {
            val cue = body(service, sig)
            assertTrue("$sig speaks only through courseCues", cue.contains("courseCues?.announce"))
            assertTrue("$sig never through the ungated announcer", !cue.replace("courseCues?.", "").contains("cues?.announce"))
            assertTrue("$sig: the buzz is not gated", !cue.contains("parkCourseCuesEnabled"))
        }
    }

    @Test
    fun `the picker lists the courses first and the running screen shows the cue, ambient too`() {
        assertTrue(ui.contains("routes = state.courses.map { it.asRoute() } + state.routes"))
        assertTrue(ui.contains("courseCue = state.courseCue"))
        assertTrue("shown in the ambient branch and the live one", Regex("courseCueText\\(courseCue\\)").findAll(ui).count() >= 2)
        assertTrue(body(vm, "private fun observeParkCourses(").contains("parkCourseBridge.current()"))
    }

    @Test
    fun `the course line reaches the active-run tile, scoped to this run`() {
        val publish = body(vm, "private fun publishCourseEvents(")
        assertTrue(publish.contains("publishCourseGlance(_state.value.thisRunId, cue)"))
        val glance = body(vm, "private fun publishCourseGlance(")
        assertTrue(glance.contains("it.runId == runId) it.copy(courseCue = cue) else it"))
        assertTrue(glance.contains("ActiveRunTileService.requestUpdate(getApplication())"))
        assertTrue(glance.contains("catch (e: Throwable)"))
        assertTrue(read("tiles/ActiveRunTileService.kt").contains("activeStatusLabel(metrics)"))
    }

    @Test
    fun `the running screen and the summary say the best lap once there are two, from the cue`() {
        assertTrue("one wording for the screen and the tile", body(ui, "private fun courseCueText(").contains("courseCueLabel(cue)"))
        assertTrue(read("LiveCourseTimer.kt").contains("if (cue.laps > 1) R.string.course_finished_best else R.string.course_finished"))
        val call = ui.indexOf("Stage.PostRun -> PostRunScreen(")
        assertTrue(call >= 0)
        assertTrue("the summary gets the cue", ui.substring(call, ui.indexOf("Stage.RoutePicker", call)).contains("courseCue = state.courseCue"))
        val post = body(ui, "internal fun PostRunScreen(")
        // A refused effort too, so the summary says it won't count, as the
        // phone's does (decisions § 2707).
        assertTrue("a finished or refused course on the summary", post.contains("if (courseCue?.closed == true)"))
    }
}
