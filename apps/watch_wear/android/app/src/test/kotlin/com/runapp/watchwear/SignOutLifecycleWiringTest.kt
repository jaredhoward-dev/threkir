package com.runapp.watchwear

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/// Source-level guard for the sign-out lifecycle (L3 + L4): every
/// per-user cache on the watch must be wiped on sign-out so nothing
/// carries over to the next user. LocalRunStore previously had no
/// clear() at all and was left untouched by `tearDownSession`, so a run
/// queued by user A could upload under user B's credentials on the next
/// drain.
///
/// The stores are DataStore-/Context-bound (not host-JVM-testable
/// without Robolectric), so the contract is pinned with a source grep
/// per the module's convention.
class SignOutLifecycleWiringTest {

    private fun read(rel: String): String =
        File("src/main/kotlin/com/runapp/watchwear/$rel").readText()

    @Test
    fun `LocalRunStore exposes a clear that drops the queue and its track files`() {
        val src = read("LocalRunStore.kt")
        assertTrue("LocalRunStore must expose clear()", src.contains("suspend fun clear("))
        // It must delete the on-disk track files, not just the queue key,
        // so the previous user's GPS traces don't linger in the cache dir.
        assertTrue(
            "clear() must delete the referenced track files",
            Regex("""File\(run\.trackFilePath\)\.delete\(\)""").containsMatchIn(src),
        )
        assertTrue(
            "clear() must drop the queue key",
            src.contains("prefs.remove(KEY_QUEUE)"),
        )
        assertTrue(
            "what stays is decided by the rule LocalRunQueueReducerTest covers",
            src.contains("runsKeptAtSignOut(queued, leavingUserId, cutOffRunId)"),
        )
    }

    /// The next account's sign-in waits for the drain lock, and the run a
    /// sign-out cuts off is owed to the account that left (decisions § 3759).
    @Test
    fun `a sign-out ends the running drain and keeps the run it cut off`() {
        val src = read("RunViewModel.kt")
        val body = tearDownBody(src)
        val end = body.indexOf("val cutOffRunId = endDrains()")
        assertTrue(
            "the drain is ended once no new one can start under the old credentials",
            end > body.indexOf("supabase.clearCredentials()"),
        )
        assertTrue("and before the queue is cleared", end in 0 until body.indexOf("store.clear("))
        assertTrue(
            "the leaving account is read under the lock a restore holds, before it is cleared",
            Regex(
                "val leavingUserId = sessionMutex\\.withLock \\{[^}]*" +
                    "leavingAccount\\(sessionUserId, storedUserIdOrNull\\(\\)\\)\\s+supabase\\.clearCredentials\\(\\)",
            ).containsMatchIn(body),
        )
        assertTrue(functionBody(src, "private fun endDrains(").contains("drains.end()"))
        assertTrue(
            "a drain waiting for the lock is ended with the one holding it",
            functionBody(src, "private suspend fun drainQueue(").contains("drains.run { drainMutex.withLock {"),
        )
        assertTrue(
            "the phone's sign-out is the next event on the collector the drain would hold",
            Regex("""launchGuarded \{\s+drainQueue\(\)\s+checkLastRunDeletedElsewhere\(\)""").containsMatchIn(
                src.substringAfter("is SessionEvent.Updated -> {").substringBefore("SessionEvent.Cleared"),
            ),
        )
    }

    @Test
    fun `a drain uploads only the runs its account may, and stops when the account changes`() {
        val src = read("RunViewModel.kt")
        val drain = functionBody(src, "private suspend fun drainQueueLocked(")
        assertTrue(drain.contains("val snapshot = runsUploadableBy(uid, queued)"))
        val push = functionBody(src, "private suspend fun pushRun(")
        val check = push.indexOf("if (supabase.authedUserId != uid) throw CancellationException(")
        assertTrue("the account is checked right before the save", check in 0 until push.indexOf("supabase.saveRun("))
        assertTrue(
            "nothing may suspend between the check and the save",
            !push.substring(check, push.indexOf("supabase.saveRun(")).contains("withContext"),
        )
        assertEquals(
            "the recovered run is saved with the account it was recorded under",
            1,
            Regex("queueCheckpoint\\(cp, runOwner\\(cp\\.ownerUserId, signedInAtTap\\)\\)").findAll(src).count(),
        )
        val finished = functionBody(src, "private suspend fun handleFinishedRun(")
        assertTrue(finished.contains("val owner = runOwner(m.ownerUserId, sessionUserId)"))
        assertTrue("and so is the finished one", finished.contains("ownerUserId = owner,"))
    }

    /// What an account change does to a run is `RunOwnershipTest`; this pins
    /// that it happens before the next account can upload one.
    @Test
    fun `an account that replaces another claims for it before taking over`() {
        val src = read("RunViewModel.kt")
        val adopt = functionBody(src, "private suspend fun adoptSession(")
        assertTrue(
            adopt.indexOf("claimForReplacedAccount(s.userId)") in
                adopt.indexOf("sessionMutex.withLock {") until adopt.indexOf("sessionStore.save("),
        )
        val claim = functionBody(src, "private suspend fun claimForReplacedAccount(")
        for (holder in listOf("RecordingRepository", "checkpoints", "store")) {
            assertTrue("$holder must be claimed", claim.contains("$holder.claimFor(leaving)"))
        }
        assertTrue(
            "a crashed run is settled once the next account is in",
            adopt.indexOf("checkRecovery()") > adopt.indexOf("applySession("),
        )
        assertTrue(
            "a late settings answer must not give the next account a public default",
            functionBody(src, "private fun applyUniversalPrefsAsync(")
                .contains("accountEpoch.answer { supabase.fetchUniversalSettings() } ?: return"),
        )
        for (reader in listOf("fun refreshRoutes(", "private suspend fun refreshRace(")) {
            assertTrue(reader, functionBody(src, reader).contains("accountEpoch.isLate(asked)"))
        }
        assertTrue(
            "no drain runs between a direct sign-in and its adoption",
            functionBody(src, "private suspend fun drainQueueLocked(")
                .contains("val uid = sessionUserId?.takeIf { it == supabase.authedUserId } ?: return"),
        )
        assertTrue(
            functionBody(src, "fun start(").contains("ownerUserId = sessionUserId,"),
        )
        val service = read("recording/RunRecordingService.kt")
        assertTrue(
            "the checkpoint names the recording's account as it is now, a claim included",
            service.contains("ownerUserId = RecordingRepository.metrics.value.ownerUserId,"),
        )
    }

    @Test
    fun `tearDownSession wipes every per-user cache including the run queue`() {
        val src = read("RunViewModel.kt")
        val body = tearDownBody(src)
        assertTrue("must clear the session store", body.contains("sessionStore.clear()"))
        assertTrue("must clear the route store", body.contains("routeStore.clear()"))
        assertTrue("must clear the run queue", body.contains("store.clear(leavingUserId, cutOffRunId)"))
        assertTrue(
            "must clear the pending race results, or the next account replays them",
            body.contains("raceResults.clearFor(leavingUserId)"),
        )
        assertTrue(
            "must clear the tile cache",
            Regex("""TileSource\.get\(.*\)\.clear\(\)""").containsMatchIn(body),
        )
        assertTrue(
            "must clear the complication's last run, or the next account's watch " +
                "face shows the previous one's distance",
            body.contains("lastRunStore.clear()"),
        )
    }

    /// The checkpoint is the same run payload as a queued run, reached by a
    /// different door, and it used to survive the wipe the queue gets. Its
    /// track file survives too — `sweepOrphanTracks` deliberately keeps the
    /// file a checkpoint names — so `gradeRecovery` still graded `Offer` after
    /// a sign-out and the next user to sign in could upload the previous
    /// user's GPS trace into their own account.
    @Test
    fun `tearDownSession disarms the crash checkpoint and its track file`() {
        val src = read("RunViewModel.kt")
        val body = tearDownBody(src)
        assertTrue("must clear the crash checkpoint", body.contains("val stranded = checkpoints.clearFor(leavingUserId)"))
        assertTrue(
            "must delete the checkpoint's own track file",
            Regex("""File\(\w+\.trackFilePath\)\.delete\(\)""").containsMatchIn(body),
        )
        assertTrue(
            "must drop a recovery prompt already on screen",
            Regex("""pendingRecovery\s*=\s*null""").containsMatchIn(body),
        )
    }

    /// `sweepOrphanTracks` keeping the checkpoint's file is what makes the
    /// leak above reachable rather than self-healing, so it is pinned here
    /// too: were it ever to start deleting that file, this guard's reasoning
    /// would need re-deriving rather than silently becoming redundant.
    @Test
    fun `the orphan sweep spares the file the checkpoint names`() {
        val src = read("RunViewModel.kt")
        assertTrue(
            "expected sweepOrphanTracks to exempt the live checkpoint's track file",
            Regex("""checkpoints\.all\(\)\.forEach \{ add\(it\.trackFilePath\) \}""").containsMatchIn(src),
        )
    }

    @Test
    fun `a token refresh that outlives a sign-out is not saved and shows no fault`() {
        val body = Regex("""private suspend fun refreshIfExpired\([\s\S]*?\n    \}""")
            .find(read("RunViewModel.kt"))?.value
            ?: error("no refreshIfExpired in RunViewModel")
        val gone = "if (supabase.authedUserId != s.userId) return"
        assertTrue(
            "saving it unchecked would sign the account back in at the next start",
            body.contains("saveRenewedSession(supabase.refreshAccessToken())"),
        )
        val failed = body.substring(body.indexOf("catch (e: Throwable)"))
        assertTrue(
            "a departed account's spent session is not the next one's fault",
            failed.indexOf(gone) in 0 until failed.indexOf("refreshFaultFor("),
        )
    }

    /// The drain's renewal after a 401 used to save without asking who was
    /// signed in, so a sign-out in the middle of it was undone at the next
    /// start. Which renewals may be saved is `RenewedSessionTest`; this pins
    /// that nothing saves one around that rule.
    @Test
    fun `every renewal is saved through the check, under the lock a sign-out takes`() {
        val src = read("RunViewModel.kt")
        val renewals = Regex("""supabase\.refreshAccessToken\(\)""").findAll(src).count()
        assertEquals("one in the drain, one in refreshIfExpired", 2, renewals)
        assertEquals(
            renewals,
            Regex("""saveRenewedSession\(supabase\.refreshAccessToken\(\)\)""").findAll(src).count(),
        )
        assertEquals(
            "a session is written by a sign-in and by a checked renewal only",
            2,
            Regex("""sessionStore\.save\(""").findAll(src).count(),
        )
        val lock = "sessionMutex.withLock {"
        val save = functionBody(src, "private suspend fun saveRenewedSession(")
        assertTrue(save.indexOf(lock) in 0 until save.indexOf("sessionStore.current()"))
        assertTrue(
            "who is signed in is read after the stored session, with nothing to wait for before the save",
            save.indexOf("sessionStore.current()") in 0 until save.indexOf("supabase.authedUserId"),
        )
        assertTrue(save.indexOf("supabase.authedUserId") in 0 until save.indexOf("sessionStore.save("))

        val adopt = functionBody(src, "private suspend fun adoptSession(")
        assertTrue(adopt.indexOf(lock) in 0 until adopt.indexOf("sessionStore.save("))
        assertTrue(adopt.indexOf("sessionStore.save(") in 0 until adopt.indexOf("applySession("))

        val wipe = tearDownBody(src).substringAfter(lock, "").substringBefore("}")
        assertTrue(wipe.contains("supabase.clearCredentials()"))
        assertTrue(wipe.contains("sessionStore.clear()"))
    }

    private fun functionBody(src: String, signature: String): String {
        val start = src.indexOf(signature)
        assertTrue("expected `$signature` in RunViewModel", start >= 0)
        return src.substring(start, src.indexOf("\n    }\n", start))
    }

    private fun tearDownBody(src: String): String {
        val block = Regex("""private suspend fun tearDownSession\(\)\s*\{([\s\S]*?)\n    \}""")
            .find(src)?.groupValues?.get(1)
        assertTrue("expected a tearDownSession body", block != null)
        return block!!
    }
}
