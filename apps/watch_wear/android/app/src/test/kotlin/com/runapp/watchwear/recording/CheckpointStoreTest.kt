package com.runapp.watchwear.recording

import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/// One account's crashed run on a watch another account is using (decisions
/// § 3759), against a real file store.
class CheckpointStoreTest {

    @get:Rule
    val folder = TemporaryFolder()

    private fun withStore(test: suspend (CheckpointStore, DataStore<Preferences>) -> Unit) = runBlocking {
        val job = Job()
        val file = File(folder.root, "checkpoint.preferences_pb")
        val prefs = PreferenceDataStoreFactory.create(scope = CoroutineScope(Dispatchers.IO + job)) { file }
        try {
            test(CheckpointStore(prefs), prefs)
        } finally {
            job.cancelAndJoin()
        }
    }

    private fun cp(runId: String, owner: String?, distanceM: Double = 100.0) = Checkpoint(
        runId = runId,
        startedAtMs = 1,
        savedAtMs = 2,
        distanceM = distanceM,
        trackFilePath = "/t/$runId.json",
        trackPointCount = 3,
        ownerUserId = owner,
    )

    private suspend fun CheckpointStore.ids() = all().map { it.runId }

    @Test fun `the next account's recording does not overwrite a crashed run`() = withStore { store, _ ->
        store.save(cp("a-run", "user-a"))
        store.save(cp("b-run", "user-b"))
        store.save(cp("b-run", "user-b", distanceM = 200.0))
        assertEquals(listOf("b-run", "a-run"), store.ids())
        assertEquals(200.0, store.all().first().distanceM, 0.0)
    }

    @Test fun `nor does a run started signed out`() = withStore { store, _ ->
        store.save(cp("a-run", "user-a"))
        store.save(cp("run", null))
        assertEquals(listOf("run", "a-run"), store.ids())
    }

    @Test fun `an account's own next run replaces its checkpoint, as before`() = withStore { store, _ ->
        store.save(cp("old", "user-a"))
        store.save(cp("new", "user-a"))
        assertEquals(listOf("new"), store.ids())
    }

    @Test fun `a sign-out leaves another account's crashed run`() = withStore { store, _ ->
        store.save(cp("a-run", "user-a"))
        assertEquals(emptyList<Checkpoint>(), store.clearFor("user-b"))
        assertEquals(listOf("a-run"), store.ids())

        store.save(cp("b-run", "user-b"))
        assertEquals(listOf("b-run"), store.clearFor("user-b").map { it.runId })
        assertEquals(listOf("a-run"), store.ids())

        assertEquals(listOf("a-run"), store.clearFor("user-a").map { it.runId })
        assertEquals(emptyList<String>(), store.ids())
    }

    @Test fun `a sign-out drops a run that names no account`() = withStore { store, _ ->
        store.save(cp("run", null))
        assertEquals(listOf("run"), store.clearFor("user-b").map { it.runId })
        assertEquals(emptyList<String>(), store.ids())
    }

    @Test fun `clearing one run leaves the others, live or waiting`() = withStore { store, _ ->
        store.save(cp("a-run", "user-a"))
        store.save(cp("b-run", "user-b"))
        store.clearIfFor("b-run")
        assertEquals(listOf("a-run"), store.ids())
        store.save(cp("b-2", "user-b"))
        store.clearIfFor("a-run")
        assertEquals(listOf("b-2"), store.ids())
    }

    @Test fun `a claimed checkpoint is the claiming account's from then on`() = withStore { store, _ ->
        store.save(cp("run", null))
        store.claimFor("user-a")
        store.clearFor("user-b")
        assertEquals("user-a", store.all().single().ownerUserId)
    }

    @Test fun `an unreadable checkpoint is replaced, not fatal`() = withStore { store, prefs ->
        prefs.edit { it[stringPreferencesKey("checkpoint_v2")] = "{" }
        assertTrue(store.all().isEmpty())
        store.save(cp("run", "user-a"))
        assertEquals(listOf("run"), store.ids())
    }
}
