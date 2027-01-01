package com.runapp.watchwear.complications

import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import com.runapp.watchwear.RunOnServer
import java.io.File
import java.io.IOException
import java.nio.file.Files
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/// A run deleted on the web or the phone leaves the watch face and the tile,
/// and only on the server's word: every other answer keeps the summary
/// (decisions § 3621). Pinned against a real file-backed DataStore.
class LastRunDeletionTest {

    private val run = LastRun(
        runId = "r1",
        distanceM = 5_123.0,
        durationS = 1_574,
        unit = "km",
        finishedAtMs = 1_800_000_000_000L,
    )

    private fun withStore(block: suspend (LastRunStore) -> Unit) = runBlocking {
        val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())
        val dir = Files.createTempDirectory("last-run-deletion").toFile()
        try {
            val store = LastRunStore(
                PreferenceDataStoreFactory.create(scope = scope) {
                    File(dir, "last_run.preferences_pb")
                },
            )
            block(store)
        } finally {
            scope.cancel()
            dir.deleteRecursively()
        }
    }

    @Test
    fun `a run the server deleted is dropped`() {
        withStore { store ->
            store.save(run)
            val asked = mutableListOf<String>()
            val forgotten = forgetLastRunIfDeleted(store, { emptySet() }) {
                asked += it
                RunOnServer.Deleted
            }
            assertTrue(forgotten)
            assertEquals(listOf("r1"), asked)
            assertNull(store.current())
        }
    }

    @Test
    fun `a run the server still has stays`() {
        withStore { store ->
            store.save(run)
            assertFalse(forgetLastRunIfDeleted(store, { emptySet() }) { RunOnServer.Present })
            assertEquals(run, store.current())
        }
    }

    @Test
    fun `an answer that could not be read keeps the run`() {
        withStore { store ->
            store.save(run)
            assertFalse(forgetLastRunIfDeleted(store, { emptySet() }) { RunOnServer.Unknown })
            assertEquals(run, store.current())
        }
    }

    @Test
    fun `a failed read keeps the run`() {
        withStore { store ->
            store.save(run)
            val outcome = runCatching {
                forgetLastRunIfDeleted(store, { emptySet() }) { throw IOException("offline") }
            }
            assertTrue(outcome.exceptionOrNull() is IOException)
            assertEquals(run, store.current())
        }
    }

    @Test
    fun `a run still waiting to upload is not asked about`() {
        withStore { store ->
            store.save(run)
            var asked = 0
            val forgotten = forgetLastRunIfDeleted(store, { setOf("r1") }) {
                asked++
                RunOnServer.Deleted
            }
            assertFalse(forgotten)
            assertEquals(0, asked)
            assertEquals(run, store.current())
        }
    }

    @Test
    fun `an unreadable queue keeps the run and asks nothing`() {
        withStore { store ->
            store.save(run)
            var asked = 0
            val outcome = runCatching {
                forgetLastRunIfDeleted(store, { throw IOException("queue unreadable") }) {
                    asked++
                    RunOnServer.Deleted
                }
            }
            assertTrue(outcome.exceptionOrNull() is IOException)
            assertEquals(0, asked)
            assertEquals(run, store.current())
        }
    }

    @Test
    fun `with no last run nothing is asked`() {
        withStore { store ->
            var asked = 0
            val forgotten = forgetLastRunIfDeleted(store, { emptySet() }) {
                asked++
                RunOnServer.Deleted
            }
            assertFalse(forgotten)
            assertEquals(0, asked)
        }
    }

    @Test
    fun `a newer run saved while the server answered is not dropped`() {
        withStore { store ->
            store.save(run)
            val next = run.copy(runId = "r2")
            forgetLastRunIfDeleted(store, { emptySet() }) {
                store.save(next)
                RunOnServer.Deleted
            }
            assertEquals(next, store.current())
        }
    }
}
