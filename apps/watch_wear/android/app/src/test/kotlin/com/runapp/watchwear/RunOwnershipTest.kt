package com.runapp.watchwear

import com.runapp.watchwear.recording.Checkpoint
import com.runapp.watchwear.recording.RecordingRepository
import com.runapp.watchwear.workout.PushedWorkout
import java.io.File
import java.time.LocalDate
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/// Whose a run is when another account signs in with no sign-out between, as
/// when the phone replaces one data item with the next (decisions § 3759).
class RunOwnershipTest {

    @Before fun setUp() = RecordingRepository.reset()

    @After fun tearDown() = RecordingRepository.reset()

    private fun queued(id: String, owner: String?) = QueuedRun(
        id = id,
        startedAtIso = "2026-01-01T00:00:00Z",
        durationS = 60,
        distanceM = 100.0,
        trackFilePath = "/data/tracks/$id.json",
        ownerUserId = owner,
    )

    private val courses: List<ParkCourse> by lazy {
        val root = Json.parseToJsonElement(File("../../../../fixtures/wear_park_courses_payload.json").readText())
        val raw = root.jsonObject["cases"]!!.jsonArray.first().jsonObject["courses_json"].toString()
        ParkCourseBridge.parseParkCoursesPush(1, raw, 1L)!!.courses
    }

    private val lenient = Json { ignoreUnknownKeys = true }

    private fun checkpoint(extra: String = ""): Checkpoint = lenient.decodeFromString(
        Checkpoint.serializer(),
        """{"runId":"r","startedAtMs":1,"trackFilePath":"/t.json","trackPointCount":3,"distanceM":100.0,"activityType":"run",
            "pausedAccumulatedMs":0,"savedAtMs":2,"bpmSum":0,"bpmCount":0,"laps":[]$extra}""",
    )

    @Test fun `a run is its starter's, whoever is signed in when it is saved`() {
        assertEquals("user-a", runOwner("user-a", "user-b"))
        assertEquals("user-a", runOwner("user-a", null))
    }

    @Test fun `a run started signed out is for whoever signs in`() {
        assertEquals("user-b", runOwner(null, "user-b"))
        assertNull(runOwner(null, null))
        assertEquals(1, runsUploadableBy("user-b", listOf(queued("r", null))).size)
    }

    @Test fun `the account leaving is the applied one, or the stored one before its restore`() {
        assertEquals("user-a", leavingAccount("user-a", "user-old"))
        assertEquals("user-a", leavingAccount(null, "user-a"))
        assertNull(leavingAccount(null, null))
    }

    @Test fun `a sign-out before the restore drops the stored account's runs`() {
        val leaving = leavingAccount(applied = null, stored = "user-a")
        assertEquals(emptyList<QueuedRun>(), runsKeptAtSignOut(listOf(queued("r", "user-a")), leaving, null))
    }

    @Test fun `queued runs that name no account stay with the one being replaced`() {
        val raw = encodeQueue(listOf(queued("none", null), queued("a", "user-a"), queued("c", "user-c")))
        val after = decodeQueue(queueAfterClaim(raw, "user-a"))
        assertEquals(listOf("user-a", "user-a", "user-c"), after.map { it.ownerUserId })
        assertEquals(emptyList<QueuedRun>(), runsUploadableBy("user-b", after))
        assertEquals(listOf("none", "a"), runsUploadableBy("user-a", after).map { it.id })
    }

    @Test fun `a recording that names no account is claimed, and keeps the first claim`() {
        RecordingRepository.update { it.copy(runId = "r", stage = RecordingRepository.Stage.Recording) }
        RecordingRepository.claimFor("user-a")
        RecordingRepository.claimFor("user-b")
        assertEquals("user-a", runOwner(RecordingRepository.metrics.value.ownerUserId, "user-b"))
    }

    @Test fun `with no recording there is nothing to claim`() {
        RecordingRepository.claimFor("user-a")
        assertNull(RecordingRepository.metrics.value.ownerUserId)
    }

    @Test fun `an older checkpoint decodes with no account, and a replaced account keeps it`() {
        val old = checkpoint()
        assertNull(old.ownerUserId)
        assertEquals("user-a", runOwner(old.claimedFor("user-a").ownerUserId, "user-b"))
    }

    @Test fun `a crashed run is offered to its own account only`() {
        val mine = checkpoint(""","ownerUserId":"user-a"""")
        assertEquals(CrashedRunFate.Offer, crashedRunFate(mine, "user-a", null))
        assertEquals(CrashedRunFate.Queue, crashedRunFate(mine, "user-b", null))
        assertEquals("signed out, it waits", CrashedRunFate.Leave, crashedRunFate(mine, null, null))
        assertEquals(CrashedRunFate.Offer, crashedRunFate(checkpoint(), "user-b", null))
        assertEquals(CrashedRunFate.Offer, crashedRunFate(checkpoint(), null, null))
    }

    @Test fun `a run still recording is left alone, and does not stop another being queued`() {
        val mine = checkpoint(""","ownerUserId":"user-a"""")
        assertEquals(CrashedRunFate.Leave, crashedRunFate(mine, "user-b", mine.runId))
        assertEquals(CrashedRunFate.Queue, crashedRunFate(mine, "user-b", "other-run"))
    }

    @Test fun `an answer for an account that has gone is dropped`() = runBlocking {
        val epoch = AccountEpoch()
        assertEquals("public", epoch.answer { "public" })
        assertNull(epoch.answer { epoch.accountChanged(); "public" })
        assertEquals("the next account's own answer is taken", "private", epoch.answer { "private" })
    }

    @Test fun `the next account starts from none of the last one's settings`() {
        val shown = UiState(
            stage = Stage.PostRun,
            thisRunId = "a-run",
            pendingRecovery = checkpoint(),
            hrZoneCutoffs = listOf(100, 120),
            bodyWeightKg = 70.0,
            rejectedRunIds = setOf("a-run"),
            routesLoading = true,
            voiceFeedbackEnabled = false,
            batteryPercent = 50,
            todaysWorkout = PushedWorkout(
                "pw", LocalDate.of(2027, 1, 2), "easy", unpaced = false, steps = emptyList(), ownerUserId = "user-a",
            ),
            followWorkout = false,
            courses = courses,
            phoneParkCourseVoice = false,
            phoneVoiceFeedbackEnabled = false,
            targetPaceSecPerKm = 300,
            activityType = "walk",
            preferredUnit = com.runapp.watchwear.recording.DistanceUnit.MI,
        )
        assertEquals(UiState(batteryPercent = 50), shown.forNextAccount())
    }

    @Test fun `a value is shown only to the account it names`() {
        assertTrue(ownedBy("user-a", "user-a"))
        assertFalse(ownedBy("user-a", "user-b"))
        assertFalse(ownedBy("user-a", null))
        assertFalse(ownedBy(null, "user-a"))
        assertFalse("no account is not the signed-out one", ownedBy(null, null))
    }

    @Test fun `only another account's value outlives a sign-out`() {
        assertTrue(staysThroughSignOut("user-a", "user-b"))
        assertFalse(staysThroughSignOut("user-a", "user-a"))
        assertFalse(staysThroughSignOut(null, "user-b"))
    }

    @Test fun `every phone push is held to the account it names`() {
        val vm = File("src/main/kotlin/com/runapp/watchwear/RunViewModel.kt").readText()
        fun body(sig: String) = vm.substringAfter(sig, "").also { assertTrue(sig, it.isNotEmpty()) }.substringBefore("\n    }\n")
        assertTrue(Regex("""offeredWorkout\([\s\S]*?sessionUserId,\s*\)""").containsMatchIn(body("private fun refreshTodaysWorkout()")))
        for (sig in listOf("private fun refreshParkCourses()", "private suspend fun takePushedRoutes()")) {
            assertTrue(sig, body(sig).contains("ownedBy(it.ownerUserId, sessionUserId)"))
        }
        assertTrue("a switch cannot clear between the check and the write", body("private suspend fun takePushedRoutes()").contains("sessionMutex.withLock"))
        val arrive = body("private fun applySession(")
        for (call in listOf("refreshTodaysWorkout()", "refreshParkCourses()", "takePushedRoutes()")) {
            assertTrue("$call at sign-in", arrive.indexOf(call) > arrive.indexOf("sessionUserId = s.userId"))
        }
        assertTrue(body("private suspend fun adoptSession(").contains("if (arrived) requestGlanceUpdates()"))
        val last = body("private suspend fun rememberLastRun(")
        assertTrue(last.indexOf("staysThroughSignOut(owner, sessionUserId)") in 0 until last.indexOf("lastRunStore.save("))
    }

    @Test fun `a recording goes on through an account change`() {
        val next = UiState(stage = Stage.Running, thisRunId = "r", distanceM = 5.0).forNextAccount()
        assertEquals(Stage.Running, next.stage)
        assertEquals("r", next.thisRunId)
        assertEquals(5.0, next.distanceM, 0.0)
    }

    @Test fun `a checkpoint that names its account is not claimed by another`() {
        val cp = checkpoint(""","ownerUserId":"user-a"""")
        assertEquals("user-a", cp.claimedFor("user-b").ownerUserId)
    }
}
