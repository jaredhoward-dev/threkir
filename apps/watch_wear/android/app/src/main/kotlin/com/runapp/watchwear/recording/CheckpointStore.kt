package com.runapp.watchwear.recording

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import com.runapp.watchwear.claimedFor
import com.runapp.watchwear.owedToAnother
import kotlinx.coroutines.flow.first
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json

@Serializable
data class Checkpoint(
    val runId: String,
    val startedAtMs: Long,
    val savedAtMs: Long,
    val distanceM: Double,
    /// Path to the JSON-array track file on disk. `TrackWriter` owns the
    /// file; checkpoints just reference it. Full track is never stored
    /// in DataStore — which is critical for a 10-hour run because
    /// DataStore rewrites its full backing file on every commit.
    val trackFilePath: String,
    val trackPointCount: Int,
    // Forward-compat defaults: these fields were added after v1. A v1
    // checkpoint written by an older build must decode cleanly so that
    // a user who upgrades the watch app mid-recording (background
    // install, or install just after a crash but before recovery) can
    // still recover the run. Without defaults `runCatching { ... }
    // .getOrNull()` in `CheckpointStore.all` would silently drop
    // the snapshot and the runner would lose the in-flight run.
    val bpmSum: Long = 0L,
    val bpmCount: Long = 0L,
    // Active milliseconds the heart-rate sensor was delivering by `savedAtMs`.
    // NULL, not 0, when nothing measured it — a checkpoint written by a build
    // predating the field would otherwise recover as zero coverage and suppress
    // an average that build would have saved (decisions § 1083).
    val hrAvailableMs: Long? = null,
    val activityType: String = "run",
    val laps: List<CheckpointLap> = emptyList(),
    // Cumulative pedometer steps for the in-flight run, and the runner's
    // universal `privacy_default` ("public" / "followers" / "private")
    // snapshotted at write time. Both are what the NORMAL stop path
    // (`RunViewModel.handleFinishedRun`) stamps onto `QueuedRun`; a
    // crash-recovered run must carry them too or it silently uploads with
    // no step count and always non-public. Null `steps` ⇒ omit
    // `metadata.steps`; null `privacyDefault` ⇒ DB default (`false`,
    // non-public) — the fail-closed choice when the pref never loaded.
    val steps: Int? = null,
    val privacyDefault: String? = null,
    // The saved route the run follows, so a recovered run keeps its link.
    // Null on a free run, a park course or an older checkpoint.
    val routeId: String? = null,
    // Total paused time (ms) accumulated by `savedAtMs`, folding any
    // in-progress pause at write time. Recovery subtracts it from the
    // wall-clock span to get active duration. Defaults to 0 so a v1
    // checkpoint (no paused field) recovers the raw span exactly as it
    // did before the field existed — see the forward-compat note above.
    val pausedAccumulatedMs: Long = 0L,
    // Which estimator produced [distanceM], and how much of it the pedometer
    // filled across GPS gaps. Null on a checkpoint written by a build that
    // summed raw hops, so a recovered run of that vintage claims no estimator.
    val distanceEstimator: String? = null,
    val distanceStepFilledM: Double? = null,
    // What of [distanceStepFilledM] the gaps' chords would not have credited.
    // Null on an older checkpoint, whose run uploads without it.
    val distanceStepOverChordM: Double? = null,
    // Which stream recorded the fixes so far, so a recovered run says what
    // the normal stop path would. Null on an older checkpoint, or before the
    // run has a track.
    val locationProvider: String? = null,
    // The receiver's signal-quality summary so far, so a recovered run keeps
    // `metadata.gnss_signal`. Null on an older checkpoint or before a reading.
    val gnssSignal: GnssSignalSummary? = null,
    // Whether the track file holds every fix the estimator took, off-track
    // ones flagged. False on a checkpoint from a build that stored only the
    // fixes inside the 30 m gate, so its recovered run claims nothing.
    val trackComplete: Boolean = false,
    // The workout review so far, the step in progress as a skipped row, so a
    // recovered run keeps its link to the plan workout and reads `partial`.
    // Null on a free run or an older checkpoint.
    val workoutReview: com.runapp.watchwear.workout.WorkoutReview? = null,
    // The account signed in when the recording started, so a recovered run
    // uploads to it and no other. Null on a run started signed out or an older
    // checkpoint: see `runOwner`.
    val ownerUserId: String? = null,
)

@Serializable
data class CheckpointLap(val number: Int, val atMs: Long, val distanceM: Double)

/// Active recording duration (seconds) a recovered checkpoint uploads as:
/// the wall-clock span from start to the last saved snapshot, minus the
/// paused time banked by then. A v1 checkpoint with no `pausedAccumulatedMs`
/// subtracts 0 and recovers the raw span — matching pre-field behaviour.
internal fun checkpointActiveDurationS(cp: Checkpoint): Int =
    (((cp.savedAtMs - cp.startedAtMs) - cp.pausedAccumulatedMs) / 1000).toInt()

private val Context.checkpointDataStore by preferencesDataStore(name = "watch_wear_checkpoint")
private val KEY_CHECKPOINT: Preferences.Key<String> = stringPreferencesKey("checkpoint_v2")
private val KEY_PARKED: Preferences.Key<String> = stringPreferencesKey("checkpoints_parked_v1")

/// Periodic snapshot metadata of an in-progress run. The track itself
/// lives in a streaming file written by `TrackWriter`; the checkpoint
/// just captures the summary every 15s so a crashed process can be
/// recovered. DataStore writes stay tiny (< 1KB) regardless of run
/// length — a 10-hour run checkpoints with the same payload size as a
/// 10-minute one.
///
/// A crashed run another account owes is never overwritten: the next account's
/// first save parks it, and it waits beside the live checkpoint until the
/// watch has queued it for its owner (decisions § 3759).
class CheckpointStore internal constructor(private val dataStore: DataStore<Preferences>) {

    constructor(context: Context) : this(context.checkpointDataStore)

    /// Every checkpoint held, the latest first.
    suspend fun all(): List<Checkpoint> = read(dataStore.data.first()).all

    suspend fun save(checkpoint: Checkpoint) = edit { it.afterSave(checkpoint) }

    /// Name the account another one is replacing on a checkpoint that names none.
    suspend fun claimFor(leavingUserId: String) =
        edit { it.copy(current = it.current?.claimedFor(leavingUserId)) }

    /// Drops [runId]'s checkpoint only, in one edit. The finished-run cleanup
    /// runs after the queue write, by which time the next run may have written
    /// its own checkpoint, and that one is its only crash protection.
    suspend fun clearIfFor(runId: String) = edit { slots ->
        CheckpointSlots(
            current = slots.current?.takeUnless { checkpointClearableFor(it, runId) },
            parked = slots.parked.filterNot { it.runId == runId },
        )
    }

    /// Drops what a sign-out of [leavingUserId] may, and returns it: another
    /// account's crashed run is not this one's to erase.
    suspend fun clearFor(leavingUserId: String?): List<Checkpoint> {
        var dropped = emptyList<Checkpoint>()
        edit { slots ->
            dropped = slots.all.filterNot { it.owedToAnother(leavingUserId) }
            CheckpointSlots(
                current = slots.current?.takeIf { it.owedToAnother(leavingUserId) },
                parked = slots.parked.filter { it.owedToAnother(leavingUserId) },
            )
        }
        return dropped
    }

    private suspend fun edit(change: (CheckpointSlots) -> CheckpointSlots) {
        dataStore.edit { prefs ->
            val next = change(read(prefs))
            if (next.current == null) {
                prefs.remove(KEY_CHECKPOINT)
            } else {
                prefs[KEY_CHECKPOINT] = checkpointJson.encodeToString(Checkpoint.serializer(), next.current)
            }
            if (next.parked.isEmpty()) {
                prefs.remove(KEY_PARKED)
            } else {
                prefs[KEY_PARKED] = checkpointJson.encodeToString(parkedSerializer, next.parked)
            }
        }
    }

    private fun read(prefs: Preferences) = CheckpointSlots(
        current = prefs[KEY_CHECKPOINT]?.let {
            runCatching { checkpointJson.decodeFromString(Checkpoint.serializer(), it) }.getOrNull()
        },
        parked = prefs[KEY_PARKED]?.let {
            runCatching { checkpointJson.decodeFromString(parkedSerializer, it) }.getOrNull()
        }.orEmpty(),
    )
}

private val checkpointJson = Json { ignoreUnknownKeys = true }
private val parkedSerializer = ListSerializer(Checkpoint.serializer())

/// The checkpoint of the latest recording, and the crashed runs of other
/// accounts it would have overwritten.
internal data class CheckpointSlots(val current: Checkpoint?, val parked: List<Checkpoint> = emptyList()) {
    val all: List<Checkpoint> get() = listOfNotNull(current) + parked

    fun afterSave(next: Checkpoint): CheckpointSlots {
        val before = current?.takeIf { it.runId != next.runId && it.owedToAnother(next.ownerUserId) }
        return CheckpointSlots(next, parked.filterNot { it.runId == next.runId } + listOfNotNull(before))
    }
}

/// An unreadable checkpoint recovers nothing, so it goes; a readable one goes
/// only when it belongs to the run being cleaned up.
internal fun checkpointClearableFor(stored: Checkpoint?, runId: String): Boolean =
    stored == null || stored.runId == runId
