package com.runapp.watchwear

import android.content.Context
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import com.runapp.watchwear.recording.GnssSignalSummary
import com.runapp.watchwear.recording.migrateQueuedTracks
import com.runapp.watchwear.workout.WorkoutReview
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import java.io.File

@Serializable
data class QueuedLap(val number: Int, val atMs: Long, val distanceM: Double)

@Serializable
data class QueuedRun(
    val id: String,
    val startedAtIso: String,
    val durationS: Int,
    val distanceM: Double,
    /// Absolute path on local disk to the streamed track file produced by
    /// `TrackWriter`. Holding only the path (not the JSON body) keeps the
    /// DataStore payload tiny regardless of run length — critical for
    /// ultra-length runs where the track file can be multiple megabytes.
    val trackFilePath: String,
    val avgBpm: Double? = null,
    /// Share of the run's active time the heart-rate sensor covered, 0..1.
    /// Uploaded as `metadata.hr_coverage`; null omits the key — a run queued
    /// before the field existed says nothing rather than claiming zero.
    val hrCoverage: Double? = null,
    val activityType: String = "run",
    val laps: List<QueuedLap> = emptyList(),
    /// Cumulative step count for the run — captured from the
    /// `TYPE_STEP_COUNTER` sensor during recording. Written to
    /// `run.metadata.steps` on upload. Null when the device has no
    /// pedometer or the sensor never emitted.
    val steps: Int? = null,
    /// Snapshot of the universal `privacy_default` at stop time,
    /// mapped to a boolean: `public → true`; `followers` /
    /// `private` / not-yet-fetched → false. Null omits the column
    /// on upload so the DB default (`false`) wins — preserves the
    /// pre-change behaviour for runs queued before this field
    /// existed (kotlinx-serialization fills the default on decode).
    val isPublic: Boolean? = null,
    /// `metadata.distance_estimator` / `metadata.distance_step_filled_m` /
    /// `metadata.distance_step_over_chord_m` / `metadata.distance_segments`.
    /// Null on a run queued by a build that summed raw hops, so it uploads
    /// without claiming an estimator it never ran.
    val distanceEstimator: String? = null,
    val distanceStepFilledM: Double? = null,
    val distanceStepOverChordM: Double? = null,
    val distanceSegments: Int? = null,
    /// `metadata.location_provider`. Null on a run queued before the watch
    /// recorded on the receiver, or with no track, and the key is omitted.
    val locationProvider: String? = null,
    /// `metadata.gnss_signal`. Null on a run queued before the watch read
    /// satellite status, or with no reading, and the key is omitted.
    val gnssSignal: GnssSignalSummary? = null,
    /// `metadata.track_complete`. False on a run queued before the watch
    /// stored its off-track fixes, and the key is omitted.
    val trackComplete: Boolean = false,
    /// `metadata.race_undone_finish_at`: the latest line finish the runner
    /// took back on this recording, on the server clock. Null when none was.
    val raceUndoneFinishAt: String? = null,
    /// The planned-vs-actual review of a run started from today's workout:
    /// `metadata.plan_workout_id`, `workout_step_results`,
    /// `workout_adherence`. Null on a free run, and on a run queued before
    /// the watch ran workouts.
    val workoutReview: WorkoutReview? = null,
    /// `runs.route_id`: the saved route the run followed. Null on a free run,
    /// a park course, or a run queued before the watch linked its runs.
    val routeId: String? = null,
    /// The account the run was recorded under ([runOwner]). Only that account
    /// uploads it. Null on a run saved signed out or queued before the field
    /// existed: whoever is signed in uploads it, and an account that is replaced
    /// by another keeps it ([queueAfterClaim]).
    val ownerUserId: String? = null,
)

private val Context.dataStore by preferencesDataStore(name = "watch_wear")
private val KEY_QUEUE: Preferences.Key<String> = stringPreferencesKey("queued_runs_v2")

private val queueJson = Json { ignoreUnknownKeys = true }
private val queueSerializer = ListSerializer(QueuedRun.serializer())

internal fun decodeQueue(raw: String?): List<QueuedRun> = runCatching {
    queueJson.decodeFromString(queueSerializer, raw ?: "[]")
}.getOrDefault(emptyList())

internal fun encodeQueue(runs: List<QueuedRun>): String =
    queueJson.encodeToString(queueSerializer, runs)

/// The three queue mutations, as pure `raw JSON -> raw JSON` reductions.
///
/// They exist so the read half of each read-modify-write can happen against
/// the `Preferences` snapshot **inside** DataStore's `edit` transaction. The
/// previous shape read through `queue.first()` outside it, so a drain that
/// removed an uploaded run and a concurrent `save` could each write a whole
/// list built from a stale snapshot: the removed run reappeared after its
/// track file had already been deleted, and every later drain then failed on
/// the missing payload with the entry stuck in the queue forever.
internal fun queueAfterSave(raw: String?, run: QueuedRun): String =
    encodeQueue(decodeQueue(raw).filter { it.id != run.id } + run)

internal fun queueAfterRemove(raw: String?, id: String): String =
    encodeQueue(decodeQueue(raw).filter { it.id != id })

/// The queued runs [userId] may upload: its own and those no account is named on.
internal fun runsUploadableBy(userId: String?, runs: List<QueuedRun>): List<QueuedRun> =
    runs.filter { it.ownerUserId == null || it.ownerUserId == userId }

/// What a sign-out of [leavingUserId] leaves in the queue: another account's
/// runs, and the one whose upload the sign-out cut off, named as the leaving
/// account's so no other can upload it.
internal fun runsKeptAtSignOut(
    runs: List<QueuedRun>,
    leavingUserId: String?,
    cutOffRunId: String?,
): List<QueuedRun> = runs.mapNotNull { run ->
    val owner = run.ownerUserId ?: leavingUserId
    when {
        owner == null -> null
        owner != leavingUserId -> run
        run.id == cutOffRunId -> run.copy(ownerUserId = owner)
        else -> null
    }
}

/// DataStore-backed queue of finished runs awaiting upload.
class LocalRunStore(private val context: Context) {

    val queue: Flow<List<QueuedRun>> = context.dataStore.data.map { prefs ->
        decodeQueue(prefs[KEY_QUEUE])
    }

    suspend fun save(run: QueuedRun) {
        context.dataStore.edit { prefs ->
            prefs[KEY_QUEUE] = queueAfterSave(prefs[KEY_QUEUE], run)
        }
    }

    suspend fun remove(id: String) {
        context.dataStore.edit { prefs ->
            prefs[KEY_QUEUE] = queueAfterRemove(prefs[KEY_QUEUE], id)
        }
    }

    suspend fun contains(id: String): Boolean =
        queue.first().any { it.id == id }

    /// Name the account another one is replacing on every run that names none.
    suspend fun claimFor(leavingUserId: String) {
        context.dataStore.edit { prefs ->
            prefs[KEY_QUEUE]?.let { prefs[KEY_QUEUE] = queueAfterClaim(it, leavingUserId) }
        }
    }

    /// Move any queued run whose track still sits in the pre-migration cache
    /// directory into [durableDir], rewriting the queue entry in the same
    /// transaction so the pair can never disagree about where the payload is.
    /// Returns the queue as it stands afterwards.
    suspend fun migrateTrackFiles(legacyDir: File, durableDir: File): List<QueuedRun> {
        var migrated: List<QueuedRun> = emptyList()
        context.dataStore.edit { prefs ->
            migrated = migrateQueuedTracks(decodeQueue(prefs[KEY_QUEUE]), legacyDir, durableDir)
            prefs[KEY_QUEUE] = encodeQueue(migrated)
        }
        return migrated
    }

    /// Drop the leaving account's runs and their on-disk track files. Returns
    /// what stays: see [runsKeptAtSignOut].
    ///
    /// Called from sign-out teardown ([RunViewModel.tearDownSession]). The
    /// trade-off is that a run recorded offline and not yet synced is dropped
    /// on sign-out; in practice the queue is drained on every run-stop and
    /// every offline→online edge, so it's normally empty before a deliberate
    /// sign-out. Deleting the track files too keeps the previous user's
    /// traces from lingering recoverably on disk. The one exception is the run
    /// whose upload this sign-out cut off: it would have been saved had the
    /// sign-out not ended the request (decisions § 3759).
    suspend fun clear(leavingUserId: String?, cutOffRunId: String?): List<QueuedRun> {
        var dropped: List<QueuedRun> = emptyList()
        var kept: List<QueuedRun> = emptyList()
        context.dataStore.edit { prefs ->
            val queued = decodeQueue(prefs[KEY_QUEUE])
            kept = runsKeptAtSignOut(queued, leavingUserId, cutOffRunId)
            val keptIds = kept.map { it.id }.toSet()
            dropped = queued.filter { it.id !in keptIds }
            if (kept.isEmpty()) {
                prefs.remove(KEY_QUEUE)
            } else {
                prefs[KEY_QUEUE] = encodeQueue(kept)
            }
        }
        for (run in dropped) {
            // `delete()` answers false rather than throwing on a file that is
            // already gone, so what this swallows is an I/O fault on a file the
            // queue entry above no longer names — there is no record left to
            // retry against. `sweepOrphanTracks` collects whatever survives, so
            // the previous user's trace is not left on disk indefinitely.
            runCatching { File(run.trackFilePath).delete() }
        }
        return kept
    }
}
