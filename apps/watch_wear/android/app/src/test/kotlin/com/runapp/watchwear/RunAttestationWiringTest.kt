package com.runapp.watchwear

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/// Source-level guard for where run attestation hooks into the upload
/// (decisions § 2682). `pushRun` is DataStore- and OkHttp-bound, so per this
/// module's convention the wiring is pinned by reading the source; the
/// attestor itself is covered by `RunAttestationTest`.
///
/// Attestation must follow the save (`run-attest` reads the row and the
/// stored object, so a token asked for first vouches for nothing the server
/// can find) and must only run when this push uploaded a track (a run posted
/// with a null `track_url` has no bytes to bind a token to).
class RunAttestationWiringTest {

    private val source: String by lazy {
        KotlinSources.codeView(File(KotlinSources.mainRoot(), "com/runapp/watchwear/RunViewModel.kt").readText())
    }

    private fun body(signature: String): String {
        val structure = KotlinSources.structureView(
            File(KotlinSources.mainRoot(), "com/runapp/watchwear/RunViewModel.kt").readText(),
        )
        val start = structure.indexOf(signature)
        assertTrue("expected `$signature` in RunViewModel.kt", start >= 0)
        val open = structure.indexOf('{', start)
        val close = KotlinSources.blockEnd(structure, open)
        assertTrue("unbalanced braces after `$signature`", close > open)
        return source.substring(open, close + 1)
    }

    @Test fun `pushRun attests after the save, and only when a track was uploaded`() {
        val push = body("private suspend fun pushRun(")
        val save = push.indexOf("supabase.saveRun(")
        assertTrue("pushRun must call supabase.saveRun(", save >= 0)
        assertTrue("the save must upload the same trackFile the attestation hashes", push.contains("trackFile = trackFile,"))

        val calls = Regex("""attestUploadedRun\(""").findAll(push).toList()
        assertEquals("pushRun calls attestUploadedRun exactly once", 1, calls.size)
        val call = calls.single().range.first
        assertTrue("attestUploadedRun must run after supabase.saveRun( returns", call > save)

        val line = push.substring(push.lastIndexOf('\n', call) + 1, push.indexOf('\n', call))
        assertTrue(
            "attestUploadedRun must be guarded by `if (trackFile != null)` and given that file, got: ${line.trim()}",
            Regex("""^\s*if \(trackFile != null\) attestUploadedRun\(run\.id, trackFile\)\s*$""").matches(line),
        )
    }

    @Test fun `the track is hashed inside the drain and the token is asked for off it`() {
        val attest = body("private suspend fun attestUploadedRun(")
        val hash = attest.indexOf("sha256HexOfFile(trackFile)")
        val launch = attest.indexOf("launchGuarded {")
        assertTrue("attestUploadedRun must hash the track file", hash >= 0)
        assertTrue("attestUploadedRun must hand the run to a guarded coroutine", launch >= 0)
        assertTrue(
            "the hash must be taken before the launch: the drain deletes the file once the entry is gone",
            hash < launch,
        )
        assertTrue(
            "only the attestor call runs in the launched coroutine",
            attest.substring(launch).contains("attestor.attest(runId, trackSha)"),
        )
    }
}
