package com.runapp.watchwear

import com.runapp.watchwear.recording.Checkpoint
import com.runapp.watchwear.recording.RecordingRepository
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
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
        )
        assertEquals(UiState(batteryPercent = 50), shown.forNextAccount())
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
