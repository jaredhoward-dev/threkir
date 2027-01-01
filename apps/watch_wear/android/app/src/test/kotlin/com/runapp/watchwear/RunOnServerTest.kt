package com.runapp.watchwear

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/// What the watch asks the server about a run deleted elsewhere, and how it
/// reads the answer (decisions § 3621). Only a record of the deletion AND an
/// absent run is `Deleted`; an answer that cannot be read is `Unknown`.
class RunOnServerTest {

    private val uid = "0b9d7c1e-0000-4000-8000-000000000001"
    private val runId = "5f0c2a44-0000-4000-8000-000000000002"

    @Test
    fun `the deletion read names the owner and the one run`() {
        assertEquals(
            "https://x.supabase.co/rest/v1/run_deletions?select=run_id" +
                "&user_id=eq.$uid&run_id=eq.$runId&limit=1",
            buildRunDeletionUrl("https://x.supabase.co", uid, runId),
        )
    }

    @Test
    fun `the presence read names the owner and the one run`() {
        assertEquals(
            "https://x.supabase.co/rest/v1/runs?select=id" +
                "&user_id=eq.$uid&id=eq.$runId&limit=1",
            buildRunPresenceUrl("https://x.supabase.co", uid, runId),
        )
    }

    @Test
    fun `an id cannot add a filter of its own`() {
        val url = buildRunDeletionUrl("https://x.supabase.co", uid, "a&user_id=neq.b")
        assertTrue(url, url.endsWith("&run_id=eq.a%26user_id%3Dneq.b&limit=1"))
    }

    @Test
    fun `a list answer is read for rows`() {
        assertEquals(true, hasRows("""[{"run_id":"$runId"}]"""))
        assertEquals(false, hasRows("[]"))
    }

    @Test
    fun `anything but a list is no answer`() {
        assertNull(hasRows(""))
        assertNull(hasRows("<html>captive portal</html>"))
        assertNull(hasRows("""{"message":"JWT expired"}"""))
        assertNull(hasRows("null"))
    }

    private fun decide(recorded: Boolean?, stillThere: Boolean?): Pair<RunOnServer, Int> = runBlocking {
        var asked = 0
        val answer = runOnServerFrom(recorded) {
            asked++
            stillThere
        }
        answer to asked
    }

    @Test
    fun `a record and no run is deleted`() {
        assertEquals(RunOnServer.Deleted to 1, decide(recorded = true, stillThere = false))
    }

    @Test
    fun `a record beside a run that is back is present`() {
        assertEquals(RunOnServer.Present to 1, decide(recorded = true, stillThere = true))
    }

    @Test
    fun `no record is present, and the run is not read`() {
        assertEquals(RunOnServer.Present to 0, decide(recorded = false, stillThere = false))
    }

    @Test
    fun `an unreadable record is unknown, and the run is not read`() {
        assertEquals(RunOnServer.Unknown to 0, decide(recorded = null, stillThere = false))
    }

    @Test
    fun `a record with an unreadable run read is unknown`() {
        assertEquals(RunOnServer.Unknown to 1, decide(recorded = true, stillThere = null))
    }
}
