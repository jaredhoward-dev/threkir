package com.runapp.watchwear

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

/// A run deleted on another device leaves the summary screen without moving
/// the runner off it (decisions § 3649).
class PostRunDeletedRunTest {

    private val summary = FinishedSummary(distanceM = 5_123.0, durationS = 1_574, avgBpm = 151.0)

    @Test
    fun `the deleted run's summary goes and the screen stays`() {
        val shown = UiState(stage = Stage.PostRun, thisRunId = "r1", thisRunSynced = true, lastRunSummary = summary)
        val after = shown.withoutDeletedRun("r1")
        assertNull(after.lastRunSummary)
        assertEquals(Stage.PostRun, after.stage)
        assertEquals("r1", after.thisRunId)
        assertEquals(true, after.thisRunSynced)
    }

    @Test
    fun `it goes while the runner is on the sign-in screen too, which keeps its place`() {
        val typing = UiState(stage = Stage.SignIn, thisRunId = "r1", lastRunSummary = summary)
        val after = typing.withoutDeletedRun("r1")
        assertNull(after.lastRunSummary)
        assertEquals(Stage.SignIn, after.stage)
    }

    @Test
    fun `another run's summary is left alone`() {
        val shown = UiState(stage = Stage.PostRun, thisRunId = "r2", lastRunSummary = summary)
        assertSame(shown, shown.withoutDeletedRun("r1"))
    }

    @Test
    fun `with no run on screen nothing changes`() {
        val idle = UiState()
        assertSame(idle, idle.withoutDeletedRun("r1"))
    }
}
