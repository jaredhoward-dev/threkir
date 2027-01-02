package com.runapp.watchwear

import com.runapp.watchwear.generated.RunRow
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.asRequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.File
import java.util.zip.GZIPOutputStream

/// Pure helpers that build the PostgREST / GoTrue URLs + bodies the
/// watch's [SupabaseClient] POSTs and GETs. Lifted out of the HTTP-
/// bound methods so the wire shape — query string, body keys, the
/// starred-first-then-fallback decision — can be unit-tested without
/// booting OkHttp.

// ───────────────────────── fetchRoutes ─────────────────────────

/// Query-string predicate for the "starred only, recent first" pass.
/// Backed by the partial index `idx_routes_user_starred` (user_id,
/// updated_at desc) WHERE is_starred → O(starred) read. Cap at 30
/// for the rare power user.
///
/// Scoped to the signed-in runner's own rows by `user_id=eq.`. RLS lets a
/// club member read a club route, and `is_starred` is the OWNER's curation,
/// so without the filter a route a club admin starred reached a member's
/// wrist with its raw waypoints, past the privacy-zone clipping a non-owner
/// read gets everywhere else (decisions § 33). The phone applies the same
/// owner-only rule before its push (`watch_route_visibility.dart`).
internal fun fetchRoutesStarredQuery(userId: String): String =
    "select=id,name,waypoints,distance_m&user_id=eq.${encodeQueryValue(userId)}" +
        "&is_starred=eq.true&order=updated_at.desc&limit=30"

/// Query-string for the first-launch fallback: 10 most-recently-
/// updated owned routes. A new user without starred routes still
/// needs *something* in the watch picker. Capped tighter than the
/// starred path because this is undirected — better to show too few
/// than fill the picker with stale GPX imports. Owner-scoped for the
/// reason [fetchRoutesStarredQuery] is: RLS alone returns club routes too.
internal fun fetchRoutesFallbackQuery(userId: String): String =
    "select=id,name,waypoints,distance_m&user_id=eq.${encodeQueryValue(userId)}" +
        "&order=updated_at.desc&limit=10"

private fun encodeQueryValue(value: String): String =
    java.net.URLEncoder.encode(value, Charsets.UTF_8.name())

/// Compose the absolute URL the OkHttp request hits, given a base
/// supabase URL + a query-string predicate from above.
internal fun buildFetchRoutesUrl(baseUrl: String, query: String): String =
    "$baseUrl/rest/v1/routes?$query"

/// Decide which routes query to fire FIRST for [userId]. Pure logic so
/// the starred-vs-fallback decision is testable.
///
/// Returns the starred query unconditionally — the production code
/// then inspects the result and falls back to [chooseFallbackRoutesQuery]
/// when the starred result is empty. Splitting the decision in two
/// pure helpers lets tests pin both paths independently.
internal fun chooseFirstRoutesQuery(userId: String): String = fetchRoutesStarredQuery(userId)

internal fun chooseFallbackRoutesQuery(userId: String): String = fetchRoutesFallbackQuery(userId)

// ───────────────────────── refreshAccessToken ─────────────────────────

/// Body the GoTrue `POST /auth/v1/token?grant_type=refresh_token`
/// endpoint expects. Single field; we set ONLY refresh_token so a
/// future refactor can't accidentally leak the access_token through
/// the wire (the access token is what we're trying to REPLACE).
internal fun buildRefreshTokenBody(refreshToken: String): String =
    buildJsonObject {
        put("refresh_token", refreshToken)
    }.toString()

/// Compose the refresh-token URL from a base supabase URL. The
/// `grant_type=refresh_token` query is mandatory — GoTrue's same
/// endpoint also handles `grant_type=password` for direct sign-in,
/// and omitting the grant_type misroutes the request to password-
/// grant where it 400s on the missing email+password fields.
internal fun buildRefreshTokenUrl(baseUrl: String): String =
    "$baseUrl/auth/v1/token?grant_type=refresh_token"

/// Compute the absolute expiry timestamp (epoch ms) from a GoTrue
/// `expires_in` (seconds-from-now). Falls back to 1 hour if the
/// response is missing the field — GoTrue's default token lifetime
/// is 3600 s so this is the right default-on-missing.
internal fun computeRefreshExpiryMs(
    nowMs: Long,
    expiresInSec: Long?,
): Long = nowMs + (expiresInSec ?: 3600L) * 1000L

// ───────────────────────── uploadTrack ─────────────────────────

/// Build the Storage request that uploads a run's gzipped track to
/// `runs/{userId}/{runId}.json.gz`. The track object is keyed
/// deterministically, so a retry after a partial-success save (track
/// uploaded, row POST failed) re-uploads an object that already
/// exists. `x-upsert: true` makes Storage overwrite it instead of
/// returning `409 Duplicate` — the same idempotent-overwrite intent
/// the row POST expresses with `resolution=merge-duplicates` and that
/// mobile's `ApiClient.uploadTrackBytes` expresses with `upsert: true`.
/// Without it, a track-already-there run wedges the offline queue
/// forever (issue #455).
///
/// Extracted so the header set — the load-bearing idempotency
/// guarantee — is unit-testable without booting OkHttp's network.
///
/// The body is built here rather than passed in because OkHttp sends the
/// BODY's media type as `Content-Type`, whatever the header says. The
/// caller used to pass an `application/json` body, which the `runs`
/// bucket's `allowed_mime_types` refuses (`invalid_mime_type`), so no
/// watch-recorded run ever synced. The object is a gzip file, not a
/// gzip-encoded JSON entity, so there is no `Content-Encoding` either —
/// an intermediary honouring one could store the inflated JSON under a
/// `.json.gz` key.
internal fun buildUploadTrackRequest(
    baseUrl: String,
    path: String,
    anonKey: String,
    token: String,
    gzFile: File,
): Request =
    Request.Builder()
        .url("$baseUrl/storage/v1/object/runs/$path")
        .header("apikey", anonKey)
        .header("Authorization", "Bearer $token")
        .header("Content-Type", TRACK_UPLOAD_CONTENT_TYPE)
        .header("x-upsert", "true")
        .post(gzFile.asRequestBody(TRACK_UPLOAD_CONTENT_TYPE.toMediaType()))
        .build()

/// The content type of a track object in the `runs` bucket. The phone,
/// the web and the Strava importer upload the same bytes under the same
/// type, and `scripts/check_shared_constants.mjs` holds every one of them
/// to the bucket's `allowed_mime_types`.
internal const val TRACK_UPLOAD_CONTENT_TYPE = "application/gzip"

/// Gzip `src` into a sibling temp file and return the temp file. Caller
/// owns the returned file and must delete it. Streams 8 KiB at a time
/// so peak memory is O(buffer) regardless of track size.
internal fun gzipTrackToTempFile(src: File): File {
    val out = File.createTempFile("track_", ".gz", src.parentFile)
    try {
        src.inputStream().use { input ->
            GZIPOutputStream(out.outputStream().buffered()).use { gz ->
                input.copyTo(gz, bufferSize = 8192)
            }
        }
    } catch (e: Throwable) {
        out.delete()
        throw e
    }
    return out
}

// ───────────────────────── run attestation ─────────────────────────

/// `run_attestation_enabled()`: the server's `park_course_attestation` gate,
/// readable by any signed-in user (decisions § 2670).
internal fun buildRunAttestationEnabledRequest(baseUrl: String, anonKey: String, token: String): Request =
    Request.Builder()
        .url("$baseUrl/rest/v1/rpc/run_attestation_enabled")
        .header("apikey", anonKey)
        .header("Authorization", "Bearer $token")
        .header("Content-Type", "application/json")
        .post("{}".toRequestBody("application/json".toMediaType()))
        .build()

/// The `run-attest` Edge Function call, with a [buildRunAttestBody] body.
internal fun buildRunAttestRequest(baseUrl: String, anonKey: String, token: String, body: String): Request =
    Request.Builder()
        .url("$baseUrl/functions/v1/run-attest")
        .header("apikey", anonKey)
        .header("Authorization", "Bearer $token")
        .header("Content-Type", "application/json")
        .post(body.toRequestBody("application/json".toMediaType()))
        .build()

/// PostgREST answers a scalar function with its JSON value; only `true` opens
/// the gate.
internal fun parseRunAttestationEnabled(body: String): Boolean = body.trim() == "true"

// ───────────────────────── runs deleted elsewhere ─────────────────────────

/// What the server says about one of this account's runs. [Unknown] is every
/// answer that is not an answer: nothing may be removed on it.
internal enum class RunOnServer { Deleted, Present, Unknown }

/// The account's `run_deletions` record for [runId], if it has one (decisions
/// § 3160). Owner-filtered as well as RLS-scoped, like every read here.
internal fun buildRunDeletionUrl(baseUrl: String, userId: String, runId: String): String =
    "$baseUrl/rest/v1/run_deletions?select=run_id" +
        "&user_id=eq.${encodeQueryValue(userId)}&run_id=eq.${encodeQueryValue(runId)}&limit=1"

/// The run itself: the record says it was deleted, not that it is still gone.
internal fun buildRunPresenceUrl(baseUrl: String, userId: String, runId: String): String =
    "$baseUrl/rest/v1/${RunRow.TABLE}?select=${RunRow.COL_ID}" +
        "&${RunRow.COL_USER_ID}=eq.${encodeQueryValue(userId)}" +
        "&${RunRow.COL_ID}=eq.${encodeQueryValue(runId)}&limit=1"

/// Whether a PostgREST list answer holds a row. Null when [body] is not a
/// JSON array, which is not the same as an empty one.
internal fun hasRows(body: String): Boolean? =
    (runCatching { Json.parseToJsonElement(body) }.getOrNull() as? JsonArray)?.isNotEmpty()

/// Deleted only when the record is there and the run is not. [runStillThere]
/// is asked only once the record is found, so the usual answer costs one read.
internal suspend fun runOnServerFrom(
    deletionRecorded: Boolean?,
    runStillThere: suspend () -> Boolean?,
): RunOnServer = when (deletionRecorded) {
    null -> RunOnServer.Unknown
    false -> RunOnServer.Present
    true -> when (runStillThere()) {
        null -> RunOnServer.Unknown
        true -> RunOnServer.Present
        false -> RunOnServer.Deleted
    }
}
