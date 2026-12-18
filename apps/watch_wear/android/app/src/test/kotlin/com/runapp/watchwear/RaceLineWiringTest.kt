package com.runapp.watchwear

import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/// The parts of timing by the lines (#1307) that live in `RunViewModel` and
/// `RunRecordingService`, which need a device to run: read as source, so a
/// refactor that drops one fails here rather than on the start line. The
/// rules themselves are pinned in `RaceLineTimerTest`,
/// `RaceResultOutboxTest` and `RaceActiveCacheTest`.
class RaceLineWiringTest {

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

    @Test
    fun `every fresh fix goes to the timer from the recording's Start, bound or not`() {
        val advance = body(vm, "private fun maybeAdvanceRaceFinish(")
        assertFalse("the feed must not wait for the bind", advance.contains("boundRace"))
        assertTrue(advance.contains("raceTimer.offer("))
        assertTrue(body(vm, "private fun syncRaceTimerRun(").contains("raceTimer.beginRecording()"))
        val tick = body(vm, "private fun observeRecording(")
        assertTrue(
            "the run is followed before it binds, and the timer updated after",
            Regex("""syncRaceTimerRun\(m\)\s+maybeBindRace\(m\)\s+updateRaceTimer\(\)""").containsMatchIn(tick),
        )
    }

    @Test
    fun `a line finish files at once, pauses, and opens the undo window`() {
        val f = body(vm, "private fun onRaceAutoFinish(")
        assertTrue(f.contains("RaceFinish.FinishDetection.GATE"))
        assertTrue(f.contains("fileLineFinish("))
        assertTrue(f.contains("RunRecordingService.pause("))
        assertTrue(f.contains("RACE_UNDO_WINDOW_MS"))
        assertTrue("the window closing stops the run", f.contains("RunRecordingService.stop("))
        assertTrue(body(vm, "private fun fileLineFinish(").contains("runId = null"))
    }

    @Test
    fun `the resume control inside the window is the undo`() {
        val resume = body(vm, "fun resume(")
        assertTrue(resume.indexOf("undoRaceFinish()") in 0 until resume.indexOf("RunRecordingService.resume("))
        val undo = body(vm, "private fun undoRaceFinish(")
        assertTrue(undo.contains("raceTimer.voidAutoFinish()"))
        assertTrue("an undo waits for the filing in flight", undo.contains("filing?.join()"))
        assertTrue(undo.contains("raceOutbox.void("))
    }

    @Test
    fun `the finished run files the same start the line saw`() {
        val finished = body(vm, "private suspend fun handleFinishedRun(")
        assertTrue(finished.contains("start = start"))
        assertTrue(finished.contains("raceTimer.endRecording()"))
        assertTrue(finished.contains("raceOutbox.file(null, raceResult)"))
    }

    @Test
    fun `the course is cached on the watch and read back with no signal`() {
        val load = body(vm, "private suspend fun loadRaceCourse(")
        assertTrue(load.contains("readRaceCourse("))
        assertTrue(load.contains("raceResults.cachedCourse("))
        val read = body(vm, "private suspend fun readRaceCourse(")
        assertTrue(read.contains("raceResults.cacheCourse("))
        assertTrue(
            "only an answered read is marked, so a failed one is asked again",
            read.indexOf("raceClient.fetchCourse(") in 0 until read.indexOf("raceCourseReadFor = raceCourseReadMark("),
        )
    }

    @Test
    fun `a bound race reads its course again, and a failed read changes nothing`() {
        val bound = body(vm, "private suspend fun refreshBoundRace(")
        val gate = bound.indexOf("if (!rereadBoundRaceCourse(bound, status, raceCourseReadFor,")
        assertTrue("the re-read is decided by the pure rule", gate >= 0)
        val reread = bound.substring(gate)
        assertFalse(
            "the re-read never falls back to the cached copy: that is the one being replaced",
            reread.contains("loadRaceCourse("),
        )
        assertTrue(
            "a failed read is contained and returns before the bound race is touched",
            Regex("""readRaceCourse\([^)]*\)\s+\} catch \(e: Throwable\) \{[^}]*null\s+\} \?: return""")
                .containsMatchIn(reread),
        )
        assertTrue(
            "an unchanged copy, or a race that moved on meanwhile, changes nothing",
            reread.contains("if (boundRace !== bound || course == bound.course) return"),
        )
        assertTrue(reread.contains("boundRace = bound.copy(course = course)"))
        assertTrue(
            "the timer takes the bound race's course on every tick",
            body(vm, "private fun updateRaceTimer(").contains("boundRace?.course"),
        )
    }

    @Test
    fun `a poll's failed course read keeps the course held and is asked again`() {
        val refresh = body(vm, "private suspend fun refreshRace(")
        assertTrue(
            "the course held is the same race's, and the poll reads through pollRaceCourse",
            refresh.contains("val held = previous?.course?.takeIf { sameRace }") &&
                refresh.contains("held?.takeIf { keepCourse } ?: pollRaceCourse(token, uid, it, held)"),
        )
        val poll = body(vm, "private suspend fun pollRaceCourse(")
        assertTrue(
            "with nothing held the watch's cached copy stands in",
            poll.contains("if (held == null) return loadRaceCourse("),
        )
        assertTrue(
            "a failed read is contained and answers the course held",
            Regex("""readRaceCourse\([^)]*\)\s+\} catch \(e: Throwable\) \{[^}]*\sheld\s+\}""").containsMatchIn(poll),
        )
        assertFalse("a failed read marks nothing, so the next poll asks again", poll.contains("raceCourseReadFor ="))
    }

    @Test
    fun `an answered course read refreshes every in-memory copy`() {
        val read = body(vm, "private suspend fun readRaceCourse(")
        assertTrue(
            "the timer's last source takes the answer",
            read.indexOf("raceClient.fetchCourse(") in
                0 until read.indexOf("cachedRaceCourse = raceCourseCacheAfterAnswer(cachedRaceCourse,"),
        )
        assertTrue(
            "a cache read landing late does not put the older copy back",
            body(vm, "private fun loadCachedRaceCourse(")
                .contains("cachedRaceCourse = raceCourseCacheAfterDiskRead(cachedRaceCourse, target.key, course)"),
        )
        val bound = body(vm, "private suspend fun refreshBoundRace(")
        assertTrue(
            "a bound re-read reaches the race the next poll starts from",
            Regex(
                """boundRace = bound\.copy\(course = course\)\s+_state\.value\.activeRace\s+""" +
                    """\?\.takeIf \{ it\.eventId == bound\.eventId && it\.instanceStart == bound\.instanceStart \}\s+""" +
                    """\?\.let \{ _state\.value = _state\.value\.copy\(activeRace = it\.copy\(course = course\)\) \}""",
            ).containsMatchIn(bound),
        )
        val teardown = body(vm, "private suspend fun tearDownSession(")
        assertTrue(
            "sign-out drops them: the course is the one the account leaving chose",
            teardown.contains("cachedRaceCourse = null") &&
                teardown.contains("cachedRaceCourseAsked = null") &&
                teardown.contains("raceCourseReadFor = null"),
        )
    }

    @Test
    fun `the race is kept on the watch and restored after a restart with no signal`() {
        val poll = body(vm, "private fun observeRace(")
        assertTrue(
            "the cached race is read before the first poll",
            poll.indexOf("restoreCachedRace()") in 0 until poll.indexOf("refreshRace()"),
        )
        val refresh = body(vm, "private suspend fun refreshRace(")
        assertTrue("every answered poll keeps or forgets it", refresh.contains("cacheActiveRace(uid, newState)"))
        assertTrue("a failed poll falls back to it", refresh.contains("restoreCachedRace()"))
        assertTrue(
            "a poll reads the course again when the race or its status moves",
            refresh.contains("keepPolledRaceCourse(previous, it, raceCourseFromCacheKey, raceCourseReadFor)"),
        )
        assertTrue(body(vm, "private suspend fun restoreCachedRace(").contains("raceResults.restoreActiveRace("))
        assertTrue(body(vm, "private suspend fun cacheActiveRace(").contains("activeRaceCacheEntry("))
        assertTrue("a host's End forgets it", body(vm, "private fun onRaceEndedByHost(").contains("forgetCachedRace()"))
        assertTrue(body(vm, "private fun onRaceEndedAfterStop(").contains("forgetCachedRace()"))
        val teardown = body(vm, "private suspend fun tearDownSession(")
        assertTrue("sign-out drops the race in memory too", teardown.contains("activeRace = null"))
        assertTrue(teardown.contains("raceRestoreTried = false"))
    }

    @Test
    fun `each crossing cue is its own L4 effect in the service`() {
        val svc = read("recording/RunRecordingService.kt")
        val cue = body(svc, "private fun raceCue(")
        assertTrue(Regex("""try \{\s+vibrate\(""").containsMatchIn(cue))
        assertTrue(Regex("""try \{\s+cues\?\.announceRaceCrossing\(""").containsMatchIn(cue))
        assertTrue(svc.contains("ACTION_RACE_CUE -> raceCue("))
        assertTrue(body(vm, "private fun cueRaceCrossing(").contains("catch (e: Throwable)"))
    }
}
