package com.runapp.watchwear

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.IOException
import java.nio.file.Files

/// The watch's half of run attestation (decisions § 2670, § 2677, § 2682):
/// the request hash the server recomputes, the `run-attest` body, the gate
/// and the attestor's failure handling.
class RunAttestationTest {

    private val runId = "8d3b2a10-0000-4000-8000-00000000000a"

    /// sha256("[]"), the hex of an empty track's inflated bytes.
    private val emptyTrackSha = "4f53cda18c2baa0c0354bb5f9a3ecbe5ed12ab4d8e11ba873c2f11161202b945"

    private fun repoFile(rel: String): File =
        WearLocales.findUp(rel) ?: error("could not locate $rel from the test working dir")

    @Test fun `request hash is the documented derivation, pinned to a vector`() {
        assertEquals(emptyTrackSha, sha256Hex("[]".toByteArray()))
        // python3: sha256(f"threkir-run-attest-v1:{run_id}:{sha256(b'[]')}")
        assertEquals(
            "d3f81decc2f40b26a60198c1ff832c5c4bd70c084bc55a228294ec44e932e228",
            attestRequestHash(runId, emptyTrackSha),
        )
    }

    @Test fun `request hash lower-cases the run id as the server does`() {
        assertEquals(attestRequestHash(runId, emptyTrackSha), attestRequestHash(runId.uppercase(), emptyTrackSha))
    }

    @Test fun `the hash prefix is the server's`() {
        val lib = repoFile("apps/backend/supabase/functions/run-attest/lib.ts").readText()
        val server = Regex("""export const ATTEST_HASH_PREFIX = '([^']+)';""").find(lib)?.groupValues?.get(1)
        assertEquals(RUN_ATTEST_HASH_PREFIX, server)
    }

    @Test fun `track sha streams the file the upload gzips`() {
        val dir = Files.createTempDirectory("attest").toFile()
        try {
            // Larger than the 8 KiB read buffer, so more than one chunk.
            val bytes = buildString { repeat(2_000) { append("""{"lat":38.1,"lng":-78.2},""") } }.toByteArray()
            val f = File(dir, "track.json").apply { writeBytes(bytes) }
            assertEquals(sha256Hex(bytes), sha256HexOfFile(f))
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test fun `body names the run, Play Integrity and the token, and no relay`() {
        val body = Json.parseToJsonElement(buildRunAttestBody(runId, "tok\"en")).jsonObject
        assertEquals(setOf("run_id", "platform", "token"), body.keys)
        assertEquals(runId, body["run_id"]!!.jsonPrimitive.content)
        assertEquals("play_integrity", body["platform"]!!.jsonPrimitive.content)
        assertEquals("tok\"en", body["token"]!!.jsonPrimitive.content)
    }

    @Test fun `the phone and the watch pin one Play Integrity version`() {
        val dep = Regex(""""com\.google\.android\.play:integrity:([^"]+)"""")
        val phone = dep.find(repoFile("apps/mobile_android/android/app/build.gradle.kts").readText())?.groupValues?.get(1)
        val watch = dep.find(repoFile("apps/watch_wear/android/app/build.gradle.kts").readText())?.groupValues?.get(1)
        assertTrue(phone != null)
        assertEquals(phone, watch)
    }

    @Test fun `cloud project number must be a positive number`() {
        assertEquals(123456789012L, parseCloudProjectNumber("123456789012"))
        assertEquals(42L, parseCloudProjectNumber(" 42 "))
        assertNull(parseCloudProjectNumber(""))
        assertNull(parseCloudProjectNumber("0"))
        assertNull(parseCloudProjectNumber("-5"))
        assertNull(parseCloudProjectNumber("abc"))
    }

    @Test fun `requests hit the gate RPC and the run-attest function with the session`() {
        val gate = buildRunAttestationEnabledRequest("https://x.supabase.co", "anon", "jwt")
        assertEquals("https://x.supabase.co/rest/v1/rpc/run_attestation_enabled", gate.url.toString())
        assertEquals("POST", gate.method)
        assertEquals("Bearer jwt", gate.header("Authorization"))
        assertEquals("anon", gate.header("apikey"))

        val body = buildRunAttestBody(runId, "t")
        val post = buildRunAttestRequest("https://x.supabase.co", "anon", "jwt", body)
        assertEquals("https://x.supabase.co/functions/v1/run-attest", post.url.toString())
        assertEquals("POST", post.method)
        assertEquals("Bearer jwt", post.header("Authorization"))
        assertEquals("anon", post.header("apikey"))
        val sent = Buffer().also { post.body!!.writeTo(it) }.readUtf8()
        assertEquals(body, sent)
    }

    @Test fun `only a JSON true opens the gate`() {
        assertTrue(parseRunAttestationEnabled("true"))
        assertTrue(parseRunAttestationEnabled(" true\n"))
        assertFalse(parseRunAttestationEnabled("false"))
        assertFalse(parseRunAttestationEnabled("null"))
        assertFalse(parseRunAttestationEnabled(""))
    }

    private class Harness(
        var gate: () -> Boolean = { true },
        var token: (String) -> String? = { "token-for-$it" },
        var submitFails: Boolean = false,
    ) {
        var now = 0L
        var gateReads = 0
        val requested = mutableListOf<String>()
        val submitted = mutableListOf<String>()
        val failures = mutableListOf<String>()
        val attestor = RunAttestor(
            gateOpen = { gateReads++; gate() },
            requestToken = { h -> requested += h; token(h) },
            submit = { b -> if (submitFails) throw IOException("HTTP 503") else submitted += b },
            onFailure = { what, _ -> failures += what },
            gateTtlMs = 1_000L,
            gateFailureTtlMs = 100L,
            nowMs = { now },
        )
    }

    @Test fun `binds the token to the run's track and posts it`() = runBlocking {
        val h = Harness()
        assertEquals(AttestOutcome.Submitted, h.attestor.attest(runId, emptyTrackSha))
        val hash = attestRequestHash(runId, emptyTrackSha)
        assertEquals(listOf(hash), h.requested)
        assertEquals(listOf(buildRunAttestBody(runId, "token-for-$hash")), h.submitted)
        assertTrue(h.failures.isEmpty())
    }

    @Test fun `gate closed asks Google for nothing`() = runBlocking {
        val h = Harness(gate = { false })
        assertEquals(AttestOutcome.GateClosed, h.attestor.attest(runId, emptyTrackSha))
        assertTrue(h.requested.isEmpty())
        assertTrue(h.submitted.isEmpty())
    }

    @Test fun `the gate is read once per TTL`() = runBlocking {
        val h = Harness()
        h.attestor.attest(runId, emptyTrackSha)
        h.attestor.attest(runId, emptyTrackSha)
        assertEquals(1, h.gateReads)
        h.now = 1_000L
        h.attestor.attest(runId, emptyTrackSha)
        assertEquals(2, h.gateReads)
    }

    @Test fun `a gate that cannot be read counts as closed and is reported`() = runBlocking {
        val h = Harness(gate = { throw IOException("offline") })
        assertEquals(AttestOutcome.GateClosed, h.attestor.attest(runId, emptyTrackSha))
        assertTrue(h.requested.isEmpty())
        assertEquals(1, h.failures.size)
    }

    @Test fun `a failed gate read is retried after the short window, a successful one after the TTL`() = runBlocking {
        val h = Harness(gate = { throw IOException("offline") })
        h.attestor.attest(runId, emptyTrackSha)
        h.now = 99L
        assertEquals(AttestOutcome.GateClosed, h.attestor.attest(runId, emptyTrackSha))
        assertEquals(1, h.gateReads)
        // The link is back: the next run after the short window reads the gate again.
        h.gate = { true }
        h.now = 100L
        assertEquals(AttestOutcome.Submitted, h.attestor.attest(runId, emptyTrackSha))
        assertEquals(2, h.gateReads)
        // That answer is held for the full TTL, well past the failure window.
        h.now = 1_099L
        h.attestor.attest(runId, emptyTrackSha)
        assertEquals(2, h.gateReads)
        h.now = 1_100L
        h.attestor.attest(runId, emptyTrackSha)
        assertEquals(3, h.gateReads)
    }

    @Test fun `no token, nothing posted`() = runBlocking {
        val h = Harness(token = { null })
        assertEquals(AttestOutcome.NoToken, h.attestor.attest(runId, emptyTrackSha))
        assertTrue(h.submitted.isEmpty())
        h.token = { "" }
        assertEquals(AttestOutcome.NoToken, h.attestor.attest(runId, emptyTrackSha))
        assertTrue(h.submitted.isEmpty())
    }

    @Test fun `a token or post failure is reported, never thrown, and the next run still attests`() = runBlocking {
        val h = Harness(token = { throw IllegalStateException("INTEGRITY_TOKEN_PROVIDER_INVALID") })
        assertEquals(AttestOutcome.Failed, h.attestor.attest(runId, emptyTrackSha))
        h.token = { "t" }
        h.submitFails = true
        assertEquals(AttestOutcome.Failed, h.attestor.attest(runId, emptyTrackSha))
        assertEquals(2, h.failures.size)
        h.submitFails = false
        assertEquals(AttestOutcome.Submitted, h.attestor.attest(runId, emptyTrackSha))
    }
}
