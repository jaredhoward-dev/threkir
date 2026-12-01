package com.runapp.watchwear

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.io.File
import java.security.MessageDigest

/// Run attestation on the watch (issue #1455, decisions § 2670, § 2677,
/// § 2682). A Wear OS watch uploads its own runs straight to Supabase, so no
/// phone can attest them; the watch asks Play Integrity's Standard API for a
/// token bound to the run's stored bytes and posts it to the `run-attest`
/// Edge Function, as the Android phone does (`lib/run_attestation.dart`,
/// `PlayIntegrityBridge.kt`). The body carries no `via`: the server records
/// the verdict as `recorder` `watch`, `attested_by` `recorder`.
///
/// Only while the server's `park_course_attestation` gate is on
/// (`run_attestation_enabled`), and only in a build that carries a Cloud
/// project number (`BuildConfig.PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER`, the
/// same number the phone's `--dart-define` names).

/// The server's copy is `ATTEST_HASH_PREFIX` in
/// `apps/backend/supabase/functions/run-attest/lib.ts`; `RunAttestationTest`
/// reads it from there.
internal const val RUN_ATTEST_HASH_PREFIX = "threkir-run-attest-v1"

/// The `platform` value of a Play Integrity token in a `run-attest` body.
internal const val RUN_ATTEST_PLATFORM = "play_integrity"

/// Lower-case hex SHA-256 of [bytes].
internal fun sha256Hex(bytes: ByteArray): String =
    MessageDigest.getInstance("SHA-256").digest(bytes).toHex()

/// Lower-case hex SHA-256 of [file]'s bytes, streamed. The watch uploads the
/// track file gzipped, and the server inflates the stored object before
/// hashing it, so this is the `trackSha256` the server recomputes.
internal fun sha256HexOfFile(file: File): String {
    val digest = MessageDigest.getInstance("SHA-256")
    file.inputStream().use { input ->
        val buf = ByteArray(8192)
        while (true) {
            val n = input.read(buf)
            if (n < 0) break
            digest.update(buf, 0, n)
        }
    }
    return digest.digest().toHex()
}

private fun ByteArray.toHex(): String = joinToString("") { "%02x".format(it) }

/// The value a token is bound to for one uploaded run (decisions § 2670):
/// hex SHA-256 of `threkir-run-attest-v1:<run id>:<track sha256>`, the run id
/// lower-cased as the server does.
internal fun attestRequestHash(runId: String, trackSha256: String): String =
    sha256Hex("$RUN_ATTEST_HASH_PREFIX:${runId.lowercase()}:$trackSha256".toByteArray(Charsets.UTF_8))

/// The `run-attest` body for a watch's own run: no `via`, because the watch
/// that recorded the run is the one vouching for it (decisions § 2677).
internal fun buildRunAttestBody(runId: String, token: String): String =
    buildJsonObject {
        put("run_id", runId)
        put("platform", RUN_ATTEST_PLATFORM)
        put("token", token)
    }.toString()

/// The build's Cloud project number, or null when the build carries none (or
/// one that is not a positive number), in which case nothing is installed and
/// nothing reaches Google.
internal fun parseCloudProjectNumber(raw: String): Long? =
    raw.trim().toLongOrNull()?.takeIf { it > 0 }

/// What [RunAttestor.attest] did with one run.
internal enum class AttestOutcome { GateClosed, NoToken, Submitted, Failed }

/// Asks for a token for each uploaded run and posts it.
///
/// Layered resilience: this is an auxiliary effect on an upload that has
/// already landed. Every step is caught and reported through [onFailure]; a
/// failure leaves the run unattested, which only matters while the gate is
/// on, and never touches the run, the queue or the recorder. Calls run one
/// after another, so the token provider is never prepared twice at once.
internal class RunAttestor(
    private val gateOpen: suspend () -> Boolean,
    private val requestToken: suspend (requestHash: String) -> String?,
    private val submit: suspend (body: String) -> Unit,
    private val onFailure: (what: String, e: Throwable) -> Unit,
    private val gateTtlMs: Long = 60 * 60 * 1000L,
    private val gateFailureTtlMs: Long = 5 * 60 * 1000L,
    private val nowMs: () -> Long = System::currentTimeMillis,
) {
    private val mutex = Mutex()
    private var gate: Boolean? = null
    private var gateReadAtMs = 0L
    private var gateHeldForMs = 0L

    /// A gate the server answered is held for [gateTtlMs]. A failed read
    /// counts as closed for only [gateFailureTtlMs]: a watch that synced its
    /// first run on a flaky link would otherwise leave every run of the next
    /// hour unattested.
    private suspend fun gateIsOpen(): Boolean {
        val cached = gate
        if (cached != null && nowMs() - gateReadAtMs < gateHeldForMs) return cached
        var heldFor = gateTtlMs
        val open = try {
            gateOpen()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            onFailure("run attestation gate not read; treated as off", e)
            heldFor = gateFailureTtlMs
            false
        }
        gate = open
        gateReadAtMs = nowMs()
        gateHeldForMs = heldFor
        return open
    }

    /// Attest [runId], whose uploaded track hashes to [trackSha256]. Never
    /// throws except to cancel.
    suspend fun attest(runId: String, trackSha256: String): AttestOutcome = mutex.withLock {
        if (!gateIsOpen()) return@withLock AttestOutcome.GateClosed
        try {
            val token = requestToken(attestRequestHash(runId, trackSha256))
            if (token.isNullOrEmpty()) return@withLock AttestOutcome.NoToken
            submit(buildRunAttestBody(runId, token))
            AttestOutcome.Submitted
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            onFailure("run $runId not attested", e)
            AttestOutcome.Failed
        }
    }
}
