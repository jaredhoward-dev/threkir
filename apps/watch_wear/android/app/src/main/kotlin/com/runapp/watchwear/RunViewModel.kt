package com.runapp.watchwear

import android.app.Application
import android.os.SystemClock
import android.util.Log
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.runapp.watchwear.recording.Checkpoint
import com.runapp.watchwear.recording.CourseFix
import com.runapp.watchwear.recording.CourseFixFeed
import com.runapp.watchwear.recording.CheckpointStore
import com.runapp.watchwear.recording.checkpointActiveDurationS
import com.runapp.watchwear.recording.GpsDistanceEstimator
import com.runapp.watchwear.recording.heartRateClaim
import com.runapp.watchwear.recording.RecordingRepository
import com.runapp.watchwear.recording.RecoveryAction
import com.runapp.watchwear.recording.recoveryActionFor
import com.runapp.watchwear.recording.sealTrackFileOrNull
import com.runapp.watchwear.recording.trackFileSegmentCount
import com.runapp.watchwear.recording.RunRecordingService
import com.runapp.watchwear.recording.TrackStorage
import com.runapp.watchwear.recording.sweepOrphanTracks
import com.runapp.watchwear.system.BatteryOptimization
import com.runapp.watchwear.system.BatteryStatus
import com.runapp.watchwear.system.NetworkWatcher
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.retryWhen
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonObject
import java.time.Instant
import java.util.UUID

enum class Stage { PreRun, Running, Paused, PostRun, SignIn, RoutePicker }

/// What `drainQueue` should do with a single failed run.
internal sealed class DrainAction {
    /// 401 — refresh access token, then retry this run once.
    data object RetryAfterRefresh : DrainAction()
    /// 5xx / network drop / timeout. Bail out of the loop; let the next
    /// drain signal retry the whole queue.
    data object StopAndRetryLater : DrainAction()
    /// 400 / 404 / 409 / 422 / unknown 4xx — leave queued, skip to next run.
    data object SkipAndContinue : DrainAction()
}

/// Classify a drain failure by its type, not its stringified message.
/// 401s previously fell into `SkipAndContinue` because the substring
/// match in `drainQueue` was looking for `"HTTP 401"` while
/// `SupabaseClient` was throwing the body's `msg` field instead — so
/// the refresh-and-retry path never fired. With `HttpException` carrying
/// the status code, we can branch correctly.
internal fun classifyDrainError(e: Throwable): DrainAction {
    if (e is HttpException) {
        return when {
            e.code == 401 -> DrainAction.RetryAfterRefresh
            e.code in 500..599 -> DrainAction.StopAndRetryLater
            // 409 sits with the other permanent 4xx (decisions.md §17): a
            // duplicate-key insert leaves the queued run in place to be
            // discarded manually, never silently dropped. It is NOT an
            // idempotent-success signal — the watch's own retries never 409
            // (same run id re-POSTs merge on the PK via
            // `Prefer: resolution=merge-duplicates`, returning 200), so the
            // only 409 the drain path can see is a genuine conflict whose row
            // may never have been inserted.
            e.code == 400 || e.code == 404 || e.code == 409 || e.code == 422 ->
                DrainAction.SkipAndContinue
            else -> DrainAction.SkipAndContinue
        }
    }
    return if (isTransientNetworkFailure(e)) {
        DrainAction.StopAndRetryLater
    } else {
        DrainAction.SkipAndContinue
    }
}

/// Did the request fail below HTTP — before any server had a chance to answer?
///
/// Network-layer failures must classify transient so the drain loop
/// short-circuits and arms backoff, mirroring the Go worker's isTransient
/// (apps/job_worker/internal/worker.go). OkHttp / java.net surface a dropped
/// connection as "Failed to connect to …", "ECONNREFUSED (Connection
/// refused)", "Connection reset", or a truncated body as "unexpected end of
/// stream" — none of which match a bare "timeout", so without these markers a
/// real outage was mis-classified permanent, hammered every queued run, and
/// reset backoff via onSuccess.
///
/// One home for the marker list because the sign-in path asks the same
/// question of the same OkHttp stack, and a second copy would answer it
/// differently the first time a marker was added to only one of them.
internal fun isTransientNetworkFailure(e: Throwable): Boolean {
    val msg = e.message.orEmpty()
    val markers = listOf(
        "timeout",
        "Unable to resolve",
        "Software caused",
        "connection refused",
        "connection reset",
        "failed to connect",
        "no such host",
        "unexpected end of stream",
    )
    return markers.any { msg.contains(it, ignoreCase = true) }
}

data class UiState(
    val stage: Stage = Stage.PreRun,
    val elapsedMs: Long = 0,
    val distanceM: Double = 0.0,
    val paceSecPerKm: Double? = null,
    val bpm: Int? = null,
    /// Why [bpm] is what it is. Threaded through so `RunningScreen` can
    /// tell "waiting for the first sample" from "there will be none"
    /// (decisions § 1052).
    val hrAvailability: HeartRateAvailability = HeartRateAvailability.Off,
    val locationAvailable: Boolean = true,
    val online: Boolean = true,
    val queuedCount: Int = 0,
    /// The last read of the run queue failed, so [queuedCount] is stale rather
    /// than current. DataStore reports a corrupt or unreadable file by failing
    /// the read, and the two facts are orthogonal: the count is the last figure
    /// anyone saw, this is whether it still stands (decisions § 1104).
    ///
    /// A failed queue MUTATION raises it too, and for the same reason rather
    /// than by analogy: DataStore applies a write by reading the file, editing
    /// and replacing it, so an `edit` that throws has failed on the same file
    /// this flag is about, and the count on the arc no longer stands either
    /// way. That is how the PostRun discard reports a drop it could not make
    /// (decisions § 1491).
    val queueUnreadable: Boolean = false,
    /// Queue entries the server has permanently REFUSED — a 400/404/409/422
    /// that no retry will ever move. They stay in the queue by design (§ 17:
    /// dropping one silently loses a run), so without this the count on the
    /// PreRun chip never falls while every Sync tap reports success
    /// (decisions § 1347).
    ///
    /// Ids rather than a count, because the only remedy is destructive and a
    /// discard must name exactly the entries the last pass judged — not
    /// "however many are queued now", which would take a run that has never
    /// been tried with it.
    ///
    /// Not persisted. A cold start starts empty and the first drain pass
    /// re-derives it, which is honest: the fact is a server verdict, not a
    /// property of the file.
    val rejectedRunIds: Set<String> = emptySet(),
    val authed: Boolean = false,
    /// Why the watch could not authenticate, as a member of a catalogued
    /// vocabulary rather than as the throwable's own message.
    ///
    /// The same defect § 1490 closed one screen over: it held GoTrue's own
    /// English error prose, or — on the refresh path — that prose interpolated
    /// into a translated frame, so the half of the sentence carrying the
    /// meaning was in nobody's language but English. The raw text goes to
    /// `Log.e` where a bug report can reach it (decisions § 1492).
    val authFault: AuthFault? = null,
    val signInLoading: Boolean = false,
    val syncing: Boolean = false,
    /// Why the last sync attempt did not get through, as a member of a
    /// catalogued vocabulary rather than as the throwable's own message.
    ///
    /// It held `e.message ?: e.javaClass.simpleName` — English, technical and
    /// unbounded, on a 1.4-inch display where every other caption is a
    /// `caption3` resource, and in all seven locales alike. The raw text is
    /// still what a bug report needs, so it goes to `Log.e` at the point of
    /// failure instead of to the wrist (decisions § 1490).
    val syncFault: SyncFault? = null,
    /// What stopped the last COMPLETED drain pass, or null if it got through.
    /// Non-null is also what armed `drainBackoff`.
    ///
    /// Deliberately not carried on [syncFault], which is the PostRun banner
    /// and a fact about one pass: `startNextRun` clears it, and PreRun is the
    /// screen the runner is on for every drain but the first, so the banner's
    /// lifetime is exactly wrong for the surface that needed it. This is the
    /// same split § 1347 drew for [rejectedRunIds] — a standing fact about the
    /// queue rather than about a pass (decisions § 1390).
    ///
    /// A fault rather than the boolean it replaced, because "Retry N" is an
    /// affordance that can never succeed when what stopped the pass was a
    /// session the server will not renew: it is enabled, it fires, and every
    /// tap re-runs the same drain, 401s again and fails the same refresh. The arc needs to offer the sign-in instead, and the
    /// only thing that separates the two cases is which fault it was
    /// (decisions § 1544).
    ///
    /// Not persisted, and re-derived by the next completed pass in both
    /// directions: a pass that gets through clears it.
    val syncBlockedBy: SyncFault? = null,
    val thisRunId: String? = null,
    val thisRunSynced: Boolean = false,
    val lastRunSummary: FinishedSummary? = null,
    val batteryOptimised: Boolean = true,
    val batteryPercent: Int? = null,
    val pendingRecovery: Checkpoint? = null,
    val activityType: String = "run",
    val lapCount: Int = 0,
    val activeRace: ActiveRaceState? = null,
    /// Metres to the centre of the race's start line while a recording is
    /// being timed by the lines and its start is not yet committed (#1307).
    val raceToStartM: Double? = null,
    /// Race mode for the run being recorded, or null for an ordinary run.
    /// Drives the running screen's gun clock and the Stop button's
    /// pause-then-finish meaning.
    val raceRun: RaceRunState? = null,
    /// Routes the user has saved, populated from `LocalRouteStore` on
    /// launch and refreshed from Supabase whenever PreRun is entered.
    val routes: List<SavedRoute> = emptyList(),
    /// The route the runner picked on the PreRun screen, if any. Flows
    /// into `RunRecordingService` at `start()` time so the off-route
    /// banner + "X to go" badge have a polyline to work against.
    val selectedRoute: SavedRoute? = null,
    val routesLoading: Boolean = false,
    /// The last attempt to load the route list did not produce one — no
    /// session yet, or the fetch threw. Distinct from "this runner has
    /// saved no routes", which is what the picker used to say either way:
    /// a signed-out or offline watch told a runner with fifty saved routes
    /// to go and build one.
    val routesUnavailable: Boolean = false,
    /// Distance to the nearest point of the route in metres. Null when no
    /// route is loaded. Published by the recording service per GPS sample
    /// from its `RouteFollower`.
    val offRouteDistanceM: Double? = null,
    /// Off the route by the route model: past 40 m once joined, until back
    /// within 20 m.
    val offRoute: Boolean = false,
    /// Route left to the end the runner is heading for, in metres. Null with
    /// no route and until the route is joined; zero once it is complete.
    val routeRemainingM: Double? = null,
    /// Resolved zone upper-bound cutoffs (5 strictly-ascending BPMs).
    /// Null until `applyUniversalPrefsAsync` lands the user's
    /// `hr_zones` / `max_hr_bpm` / `date_of_birth` from the bag.
    /// Drives the "Z3" badge next to the live BPM on the RunningScreen.
    val hrZoneCutoffs: List<Int>? = null,
    /// Body weight (kg) from `user_settings.prefs.body_weight_kg`, for
    /// the PostRun calorie estimate (persona samsung #34). Null → the
    /// shared 70 kg default applies, and the figure renders with the
    /// "(est)" cue so the guess is never presented as measured.
    val bodyWeightKg: Double? = null,
    /// Universal `show_calories` opt-out (default on). When false the
    /// PostRun summary renders no calorie line at all.
    val showCalories: Boolean = true,
    /// Universal `voice_feedback_enabled` (default on) — whether the watch
    /// speaks split / pace cues at all, unless the phone's own master switch
    /// ([phoneVoiceFeedbackEnabled]) says otherwise. Flows through
    /// `ACTION_START` to the recording service, which owns the TTS engine;
    /// nothing on the watch itself can set it, because the watch has no
    /// settings screen.
    val voiceFeedbackEnabled: Boolean = true,
    /// Universal `voice_feedback_verbosity`, handed to the recording service
    /// with [voiceFeedbackEnabled] so a spoken workout cue is gated the way
    /// the phone gates it.
    val voiceFeedbackVerbosity: com.runapp.watchwear.workout.VoiceVerbosity =
        com.runapp.watchwear.workout.VoiceVerbosity.FULL,
    /// `voice_cue_types.workout_steps` from the universal bag (absent = on).
    val workoutStepCuesEnabled: Boolean = true,
    /// `voice_cue_types.park_course` from the universal bag (absent = on):
    /// whether a live park course's start, checkpoint and finish lines speak,
    /// unless the phone's own switch ([phoneParkCourseVoice]) says otherwise.
    val parkCourseCuesEnabled: Boolean = true,
    /// The phone's effective park course voice switch, from the last
    /// `/park_courses` push; null from a phone that does not send it. Wins
    /// over [parkCourseCuesEnabled] at the start (decisions § 2652).
    val phoneParkCourseVoice: Boolean? = null,
    /// The phone's effective master voice switch, from the last
    /// `/park_courses` push; null from a phone that does not send it. Wins
    /// over [voiceFeedbackEnabled] at the start (decisions § 2656).
    val phoneVoiceFeedbackEnabled: Boolean? = null,
    /// Distance-display unit resolved from `user_settings.prefs
    /// .preferred_unit`. Drives the distance / pace read-outs on the
    /// running + post-run screens and the route "to go" badge. Defaults
    /// to kilometres until `applyUniversalPrefsAsync` lands the pref.
    val preferredUnit: com.runapp.watchwear.recording.DistanceUnit =
        com.runapp.watchwear.recording.DistanceUnit.KM,
    /// Route polyline currently loaded into the recording service: the
    /// running screen's progress ring measures the route from it.
    val routeWaypoints: List<com.runapp.watchwear.recording.RouteMath.LatLng> = emptyList(),
    /// User-picked target pace for this run, in seconds per kilometre.
    /// Null means "no target — don't fire pace alerts". Set via the
    /// pre-run Pace chip; flows through `ACTION_START` to the service.
    val targetPaceSecPerKm: Int? = null,
    /// Today's planned workout as the phone last pushed it, on the watch's
    /// own calendar day. Null: no push, nothing today, or a push from
    /// another day.
    val todaysWorkout: com.runapp.watchwear.workout.PushedWorkout? = null,
    /// Whether Start runs [todaysWorkout]. On by default, so a runner with a
    /// session today gets it without a tap; the pre-run chip turns it off
    /// for a free run.
    val followWorkout: Boolean = true,
    /// The live step, while a run follows a workout.
    val workoutView: com.runapp.watchwear.workout.WorkoutView? = null,
    /// Park courses the phone put on the watch (`/park_courses`), listed
    /// first in the route picker; picking one times the run on it live.
    val courses: List<ParkCourse> = emptyList(),
    /// What the running screen says about the course being timed: "Timing
    /// started" or "Finished!" with the time. Null on any other run.
    val courseCue: CourseCueView? = null,
    /// Live step count for the current run from the pedometer. Null
    /// when the device has no step sensor or no samples have arrived.
    val steps: Int? = null,
)

data class RaceRunState(
    /// The gun on the DEVICE clock (server `started_at` less the measured
    /// offset), so the running screen can tick it from `currentTimeMillis`.
    val gunStartDeviceMs: Long?,
    /// The host pressed End before this runner finished: no result is owed,
    /// and Stop means Stop again.
    val ended: Boolean = false,
    /// The End arrived after the runner pressed Stop: the paused screen still
    /// offers Finish, filed at that Stop (decisions § 1857).
    val finishPending: Boolean = false,
    /// Started more than five minutes after GO, or the first fix was more than
    /// 200 m from the course's start point ([raceLateStart]). Shown on the
    /// running screen; not carried on the result, as on the phone
    /// (decisions § 1843).
    val lateStart: Boolean = false,
    /// A finish-line crossing filed the result and paused the run: "Not
    /// finished? Resume" is open for [RACE_UNDO_WINDOW_MS] (#1307 m11).
    val undoOpen: Boolean = false,
)

/// What the PostRun screen says about a race result this run produced.
data class RaceSummary(
    val finished: Boolean,
    val durationS: Int,
)

data class FinishedSummary(
    val distanceM: Double,
    val durationS: Int,
    val avgBpm: Double?,
    val lapCount: Int = 0,
    val activityType: String = "run",
    val laps: List<FinishedLap> = emptyList(),
    val race: RaceSummary? = null,
    /// Steps counted over the run; null when the pedometer gave none.
    val steps: Int? = null,
)

data class FinishedLap(
    val number: Int,
    val splitSeconds: Int,
    val splitDistanceM: Double,
    val cumulativeSeconds: Int,
    val cumulativeDistanceM: Double,
)

/// Pure helper: turn the recording service's cumulative-mark lap list
/// into per-lap split rows suitable for the post-run table.
///
/// Each input [RecordingRepository.Lap] carries the CUMULATIVE position
/// at the moment the user pressed the lap button (`atMs` since start,
/// `distanceM` total). The output [FinishedLap] rows carry both the
/// cumulative figures AND the SPLIT (per-lap delta) figures the table
/// renders.
///
/// The final "bonus" row covers the partial between the last lap mark
/// and the stop. It's only included when it's non-trivial (≥1 s and
/// ≥1 m) so a "lap-then-immediately-stop" doesn't produce a phantom
/// 0/0 row.
///
/// Extracted from `RunViewModel.buildFinishedLaps` so the lap-shape
/// contract — particularly the per-lap split math, the
/// cumulative-vs-split distinction, and the bonus-row gate — is
/// unit-testable without booting the ViewModel. The
/// `start_offset_s = cumulative-BEFORE` shape is registered in
/// `docs/backend/metadata.md`; this helper feeds the FinishedLap shape that
/// `WatchRunMetadata.buildRunMetadata` later writes through to the
/// row's `metadata.laps` jsonb.
/// Map a universal `privacy_default` ("public" / "followers" / "private")
/// to the wrist's `is_public` boolean snapshot. Null in → null out (the
/// prefs bag never loaded), so the caller omits the column and the DB
/// default (`false`, non-public) applies. `public → true`, everything
/// else → false — the `followers` nuance lives in the phone/web social
/// layer. The single source of truth for BOTH the normal stop path
/// (`snapshotIsPublic`) and crash recovery (`recoverCheckpoint`), so a
/// recovered run can't drift from a normally-stopped one.
internal fun isPublicFromPrivacyDefault(privacyDefault: String?): Boolean? =
    privacyDefault?.let { it == "public" }

internal fun buildFinishedLapsList(
    laps: List<RecordingRepository.Lap>,
    totalDistanceM: Double,
    totalDurationS: Int,
): List<FinishedLap> {
    if (laps.isEmpty()) return emptyList()
    val out = mutableListOf<FinishedLap>()
    var prevMs = 0L
    var prevDist = 0.0
    for (lap in laps) {
        val split = ((lap.atMs - prevMs) / 1000).toInt().coerceAtLeast(0)
        val splitDist = (lap.distanceM - prevDist).coerceAtLeast(0.0)
        out += FinishedLap(
            number = lap.number,
            splitSeconds = split,
            splitDistanceM = splitDist,
            cumulativeSeconds = (lap.atMs / 1000).toInt(),
            cumulativeDistanceM = lap.distanceM,
        )
        prevMs = lap.atMs
        prevDist = lap.distanceM
    }
    val finalSplitS = totalDurationS - out.last().cumulativeSeconds
    val finalSplitM = totalDistanceM - out.last().cumulativeDistanceM
    if (finalSplitS >= 1 && finalSplitM >= 1.0) {
        out += FinishedLap(
            number = out.size + 1,
            splitSeconds = finalSplitS,
            splitDistanceM = finalSplitM,
            cumulativeSeconds = totalDurationS,
            cumulativeDistanceM = totalDistanceM,
        )
    }
    return out
}

class RunViewModel(application: Application) : AndroidViewModel(application) {
    private val supabase = SupabaseClient(
        baseUrl = BuildConfig.SUPABASE_URL,
        anonKey = BuildConfig.SUPABASE_ANON_KEY,
    )
    private val store = LocalRunStore(application)
    private val sessionStore = SessionStore(application)
    private val sessionBridge = SessionBridge(application)
    private val routeStore = LocalRouteStore(application)
    private val routesBridge = RoutesBridge(application)
    private val parkCourseBridge = ParkCourseBridge(application)
    private val workoutBridge = WorkoutBridge(application)
    private val checkpoints = CheckpointStore(application)
    private val networkWatcher = NetworkWatcher(application)
    /// MapTiler tile source — process-wide singleton shared with
    /// every `RouteMiniMap` composable. Decoded `ImageBitmap`s sit
    /// in the singleton's LRU so a freshly-mounted RouteMiniMap
    /// (e.g., the running screen mounting after the countdown
    /// unmounts) doesn't flash midnight while it re-decodes from
    /// disk.
    private val tileSource by lazy {
        com.runapp.watchwear.ui.TileSource.get(application)
    }
    /// One-shot last-known fixes for the debug line-calibration screen. The
    /// recording service runs its own `GpsRecorder` for the stream.
    private val lastFixSource by lazy { GpsRecorder(application) }
    private val raceClient = RaceSessionClient(
        baseUrl = BuildConfig.SUPABASE_URL,
        anonKey = BuildConfig.SUPABASE_ANON_KEY,
    )
    private val raceResults = RaceResultStore(application)
    private val raceOutbox = RaceResultOutbox(
        store = raceResults,
        submit = { token, r -> raceClient.submitResult(token, r) },
        deleteAuto = { token, uid, eventId, instance ->
            raceClient.deleteOwnAutoResult(token, uid, eventId, instance)
        },
        onFailure = { what, e -> Log.w(TAG, what, e) },
    )
    private val lastRunStore = com.runapp.watchwear.complications.LastRunStore(application)

    /// Play Integrity attestation of each uploaded run (decisions § 2682).
    /// Null in a build without a Cloud project number, which is every build
    /// until the release workflow passes one: then no track is hashed and
    /// nothing reaches Google or `run-attest`.
    private val runAttestor: RunAttestor? =
        parseCloudProjectNumber(BuildConfig.PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER)?.let { project ->
            val integrity = PlayIntegrityTokenSource(application, project)
            RunAttestor(
                gateOpen = { supabase.runAttestationEnabled() },
                requestToken = { hash -> integrity.requestToken(hash) },
                submit = { body -> supabase.postRunAttest(body) },
                onFailure = { what, e -> Log.w(TAG, what, e) },
            )
        }

    private val _state = MutableStateFlow(UiState())
    val state: StateFlow<UiState> = _state.asStateFlow()

    /// Latches when a session has been applied to `supabase`. `drainQueue`
    /// awaits this with a short timeout so the cold-start race (recording
    /// stops before the cached session restore completes) doesn't surface
    /// as a "not authenticated" error.
    private val authReady = MutableStateFlow(false)

    /// Exponential-backoff window for drainQueue. Mirrors the shape of
    /// the Dart `SyncService` on phones — see `DrainBackoff` for details.
    private val drainBackoff = DrainBackoff()

    /// Serialises `drainQueue`. Cold start alone fires two — the cached-
    /// session restore and the phone-bridge restore — and neither is held
    /// off by backoff at zero failures. Two passes over the same snapshot
    /// upload every queued run twice (a multi-MB ultra track over LTE) and
    /// race each other's queue removal and track-file deletion. Whoever
    /// arrives second now waits and re-reads the queue, which by then is
    /// drained.
    private val drainMutex = Mutex()

    /// Every drain runs, and waits for [drainMutex], in here, so a sign-out can
    /// end it: the next account's sign-in waits for that lock (decisions § 3759).
    private val drains = EndableWork()

    /// The run the drain is uploading, kept through a token renewal and its
    /// retry. A sign-out reads it to keep the run it cuts off.
    private var uploadingRunId: String? = null

    /// The account whose session is applied. Unlike `supabase.authedUserId` it
    /// does not move until a direct sign-in's session is adopted.
    private var sessionUserId: String? = null
    private val accountEpoch = AccountEpoch()

    /// The queue as last read, whoever its runs belong to.
    private var lastReadQueue: List<QueuedRun> = emptyList()

    /// Held while the session the client signs with and the one on disk change
    /// together: a sign-in, a restore, a sign-out and the save after a token
    /// renewal. Without it a renewal's save, already past its check, could land
    /// after a sign-out's wipe (decisions § 3649). Only local storage is ever
    /// waited for under it, never a request.
    private val sessionMutex = Mutex()

    /// Set once the cache→files track migration + orphan sweep have run.
    /// Guarded by `drainMutex`, which is what orders it ahead of the first
    /// upload: a drain must never read a queue entry whose path still points
    /// at the purgeable location.
    private var trackStorageReconciled = false

    /// Last-resort net under every coroutine this view model starts.
    ///
    /// `viewModelScope` carries a `SupervisorJob`, which stops one failing
    /// child from cancelling its siblings but does NOT stop an unhandled throw
    /// from reaching the thread's uncaught handler — and on Android that ends
    /// the process the recording service is in. Twenty-three `launch` sites
    /// each had to remember their own `try` for a run not to die of a route
    /// cache write; § 1055 closed the one that had already cost a run, and the
    /// residual was every site nobody had reached yet.
    ///
    /// It is a net, not a substitute. A site whose failure the runner should
    /// hear about still catches and says so — this only decides what happens
    /// to the ones that say nothing, and "logged" beats "process gone".
    private val crashGuard = CoroutineExceptionHandler { _, e ->
        Log.e(TAG, "unhandled failure in a view-model coroutine", e)
    }

    /// Every `launch` in this class goes through here. `ViewModelStreamResilienceTest`
    /// fails the build on a bare `viewModelScope.launch`, because a handler
    /// installed on 22 of 23 sites is the same defect with better odds.
    private fun launchGuarded(block: suspend CoroutineScope.() -> Unit): Job =
        viewModelScope.launch(crashGuard, block = block)

    /// The deleted-run check (decisions § 3621, § 3649), kept off every other job.
    private val lastRunCheck = OneAtATime { block -> launchGuarded(block) }

    private var queueWatchJob: Job? = null
    private var recordingObserverJob: Job? = null
    private var connectivityJob: Job? = null
    private var racePollJob: Job? = null
    private var racePingJob: Job? = null
    private var lastRacePingAtMs: Long = 0L

    // Race-mode recording state. Everything below is auxiliary to the run
    // (layer L4): a fault in any of it is caught where it happens and leaves
    // the recording, the foreground service and the queued run untouched.
    /// Server-minus-device clock offset, sampled off every race ping's
    /// server-stamped `at`, or restored off the watch after a restart.
    private var serverClock = ServerClockOffset()
    /// The round trip of the offset [serverClock] holds, so a sample that
    /// beats it is kept on the watch; null until one lands or is restored.
    private var serverClockRttMs: Long? = null
    /// The kept offset is read back once per session, before the race is.
    private var clockRestoreTried = false
    /// The race the current recording belongs to.
    private var boundRace: ActiveRaceState? = null
    private var boundRunId: String? = null
    /// A run the host ended the race under; it is never re-bound.
    private var raceEndedRunId: String? = null
    /// The race kept on the watch is read back once per session, so a
    /// restart with no signal still times it (#1307 offline).
    private var raceRestoreTried = false
    /// What the watch's race cache was last written to, so an unchanged poll
    /// writes nothing; [raceCacheWritten] false until the first write.
    private var raceCacheEntry: CachedActiveRace? = null
    private var raceCacheWritten = false
    /// The active race whose course came off the watch's cache at restore,
    /// re-read from the server on the first poll with signal.
    private var raceCourseFromCacheKey: String? = null

    /// The race and status the server last answered a course read for
    /// ([raceCourseReadMark]); a bound race reads again when it stops matching.
    private var raceCourseReadFor: String? = null
    /// Timing by the lines from the recording's Start (#1307), bound to a
    /// race or not yet.
    private val raceTimer = RaceLineTimer().apply {
        onStartLineCrossed = { cueRaceCrossing(RunRecordingService.RACE_CUE_START) }
        onFailure = { what, e -> Log.w(TAG, what, e) }
    }
    /// The run [raceTimer] follows; a new run id starts it afresh.
    private var raceTimerRunId: String? = null
    /// The line finish the runner took back on this recording, kept on the
    /// watch so a restart mid-recording keeps its start and re-arms the line.
    private var raceUndone: UndoneRaceFinish? = null
    /// The latest finish taken back on this recording (device clock), kept
    /// past a later finish so the saved run still names it.
    private var raceUndoneAtMs: Long? = null
    /// Closes "Not finished? Resume" and stops the run when it runs out.
    private var raceUndoJob: Job? = null
    /// The line finish filed at the crossing, so an undo waits for it.
    private var raceFilingJob: Job? = null
    /// The last fix offered to the detector, by its GPS time: a dedupe key.
    private var lastRaceFixKey: Long = Long.MIN_VALUE

    /// The park course this recording is timed on (#1446). Null on any other
    /// run, and on a course it cannot time.
    private var courseTimer: LiveCourseTimer? = null
    private var lastAppliedCoursesPushMs: Long = 0L
    private var raceStopDecision: RaceStopDecision? = null
    /// The device-clock instant the runner stopped racing (Stop or pause on
    /// a bound race), while the paused screen's choice is open. A Finish is
    /// timed here, not at the press that chose it.
    private var raceStoppedAtMs: Long? = null
    /// The host ended the race after that Stop; a Resume now drops the race.
    private var raceEndedAfterStop = false
    /// The bound run's first finite fix and Start, held so the late-start
    /// check can run again when the course lands after that fix.
    private var raceFirstFixLat: Double? = null
    private var raceFirstFixLng: Double? = null
    private var raceRecordingStartedMs: Long? = null

    init {
        observeRecording()
        observeCourseFixes()
        observeQueue()
        observeConnectivity()
        observeRace()
        bootstrapAuth()
        checkBatteryOptimisation()
        checkBatteryLevel()
        checkRecovery()
        loadCachedRoutes()
        observeRoutesBridge()
        observeParkCourses()
        observeWorkoutBridge()
    }

    /// The latest today's-workout push the watch applied. Held whole rather
    /// than as the offered workout, so the day check runs again at Start: a
    /// pre-run screen left open past midnight must not arm yesterday's
    /// session.
    private var workoutDelivery: WorkoutPushDelivery? = null
    private var lastAppliedWorkoutPushMs: Long = 0L
    /// The workout this watch last started a run on. It is not offered again
    /// once that run exists, until the phone pushes something else: the phone
    /// only learns the workout is done when it next reads the plan, and a
    /// second Start must not run the same session twice.
    private var startedWorkoutId: String? = null

    /// Listen for today's planned workout from the paired phone
    /// (`WearWorkoutBridge`). The Data Layer keeps the item in the watch's
    /// own graph, so the cold-start read answers with no phone in range.
    private fun observeWorkoutBridge() {
        launchGuarded {
            try {
                workoutBridge.current()?.let(::applyWorkoutPush)
            } catch (e: Throwable) {
                Log.w(TAG, "today's workout cold-start read failed", e)
            }
        }
        launchGuarded {
            workoutBridge.events
                .catch { e -> Log.w(TAG, "workout bridge stream failed", e) }
                .collect { delivery ->
                    try {
                        applyWorkoutPush(delivery)
                    } catch (e: Throwable) {
                        Log.w(TAG, "workout bridge event failed", e)
                    }
                }
        }
    }

    private fun applyWorkoutPush(delivery: WorkoutPushDelivery) {
        if (!shouldApplyRoutesPush(lastAppliedWorkoutPushMs, delivery.updatedAtMs)) return
        lastAppliedWorkoutPushMs = maxOf(lastAppliedWorkoutPushMs, delivery.updatedAtMs)
        workoutDelivery = delivery
        refreshTodaysWorkout()
    }

    private fun refreshTodaysWorkout() {
        val offered = com.runapp.watchwear.workout.offeredWorkout(
            workoutDelivery?.push,
            java.time.LocalDate.now(),
            sessionUserId,
        )?.takeIf { it.planWorkoutId != startedWorkoutId }
        _state.value = _state.value.copy(todaysWorkout = offered)
    }

    /// The "today" tile's tap: land on the pre-run screen with [planWorkoutId]
    /// armed, even if the runner had switched the chip to a free run earlier
    /// in this process. Only when it is still the workout on offer — a tap on
    /// a tile rendered before midnight, or before a newer push, arms nothing.
    fun followWorkoutFromTile(planWorkoutId: String) {
        if (_state.value.stage != Stage.PreRun) return
        refreshTodaysWorkout()
        if (_state.value.todaysWorkout?.planWorkoutId != planWorkoutId) return
        _state.value = _state.value.copy(followWorkout = true)
    }

    /// The pre-run chip: follow today's workout, or run free.
    fun toggleFollowWorkout() {
        if (_state.value.stage != Stage.PreRun) return
        _state.value = _state.value.copy(followWorkout = !_state.value.followWorkout)
    }

    /// Tracks the `updated_at_ms` of the last phone push the watch
    /// actually applied. A Wearable Data Layer reconnect after a
    /// watch reboot can deliver an older DataItem after a newer one;
    /// without the gate, the watch would roll its starred set back
    /// to the older state. `shouldApplyRoutesPush` decides per
    /// arrival whether to apply or drop.
    private var lastAppliedRoutesPushMs: Long = 0L

    /// The newest push not yet taken: one can arrive before the session of the
    /// account it names.
    private var routesDelivery: RoutesPush? = null

    private suspend fun applyRoutesPush(push: RoutesPush) {
        // Stale or out-of-order delivery: keep the current state.
        if (!shouldApplyRoutesPush(lastAppliedRoutesPushMs, push.updatedAtMs)) return
        lastAppliedRoutesPushMs = push.updatedAtMs
        routesDelivery = push
        takePushedRoutes()
    }

    /// Save and show the pushed routes if the signed-in account is theirs.
    /// Taken once, so a token renewal cannot put an old push over a newer
    /// fetch. Under the session lock, so a sign-out or a switch clears after
    /// this has written and never before.
    private suspend fun takePushedRoutes() = sessionMutex.withLock {
        val push = routesDelivery?.takeIf { ownedBy(it.ownerUserId, sessionUserId) } ?: return@withLock
        routeStore.save(push.routes)
        val recents = routeStore.recentIds.first()
        _state.value = _state.value.copy(routes = sortByRecency(push.routes, recents))
        if (routesDelivery === push) routesDelivery = null
    }

    /// Listen for starred-route pushes from the paired phone. Phone-side
    /// `WearRoutesBridge` forwards the user's starred subset on every
    /// `LocalRouteStore` change; the watch overwrites its DataStore cache
    /// + the live picker so a watch out of network range stays current
    /// with whatever was last starred on the phone. Supabase fetch in
    /// `refreshRoutes()` remains the canonical refresh path when the
    /// watch has its own connectivity.
    private fun observeRoutesBridge() {
        launchGuarded {
            try {
                routesBridge.current()?.let { push ->
                    if (push.routes.isNotEmpty()) applyRoutesPush(push)
                }
            } catch (_: Throwable) { /* best-effort cold-start hydrate */ }
        }
        launchGuarded {
            routesBridge.events
                .catch { e -> Log.w(TAG, "routes bridge stream failed", e) }
                .collect { push ->
                    try {
                        applyRoutesPush(push)
                    } catch (e: Throwable) {
                        Log.w(TAG, "routes bridge event failed", e)
                    }
                }
        }
    }

    /// The park courses the phone put on the watch: the persisted item on a
    /// cold launch, then every delivery. An older delivery never rolls them
    /// back; an unreadable one is dropped by the bridge, never read as none.
    private fun observeParkCourses() {
        launchGuarded {
            try {
                parkCourseBridge.current()?.let(::applyParkCourses)
            } catch (e: Throwable) {
                Log.w(TAG, "park courses not read; the picker shows saved routes", e)
            }
        }
        launchGuarded {
            parkCourseBridge.events
                .catch { e -> Log.w(TAG, "park courses stream failed", e) }
                .collect { push ->
                    try {
                        applyParkCourses(push)
                    } catch (e: Throwable) {
                        Log.w(TAG, "park courses event failed", e)
                    }
                }
        }
    }

    private fun applyParkCourses(push: ParkCoursesPush) {
        if (!shouldApplyParkCoursesPush(lastAppliedCoursesPushMs, push.updatedAtMs)) return
        lastAppliedCoursesPushMs = push.updatedAtMs
        coursesDelivery = push
        refreshParkCourses()
    }

    private var coursesDelivery: ParkCoursesPush? = null

    /// Show the last push's courses and voice switches to the account it names,
    /// and to nobody else.
    private fun refreshParkCourses() {
        val push = coursesDelivery?.takeIf { ownedBy(it.ownerUserId, sessionUserId) }
        val courses = push?.courses.orEmpty()
        val selected = _state.value.selectedRoute
        // A course the phone took off the watch is no longer offered; a
        // recording already timing it keeps its own timer.
        val stillOffered = selected?.courseId == null || courses.any { it.id == selected.courseId }
        _state.value = _state.value.copy(
            courses = courses,
            selectedRoute = if (stillOffered) selected else null,
            phoneParkCourseVoice = push?.parkCourseVoice,
            phoneVoiceFeedbackEnabled = push?.voiceFeedbackEnabled,
        )
    }

    /// Every line fix the recording stores goes to the course timer at its
    /// stored timestamp (`CourseFixFeed`), the fixes and instants the
    /// server's matcher reads, so the wrist finishes when the board will time
    /// the run. A start or finish buzzes and speaks through the recording
    /// service and shows on the running screen. L4: each fix has its own
    /// catch, so a timer fault neither stops the feed nor touches the run.
    private fun observeCourseFixes() {
        launchGuarded {
            CourseFixFeed.fixes.collect { fix ->
                try {
                    advanceCourseTimer(fix)
                } catch (e: Throwable) {
                    Log.w(TAG, "course timing failed; the run records on", e)
                }
            }
        }
    }

    private fun advanceCourseTimer(fix: CourseFix) {
        val timer = courseTimer ?: return
        if (fix.runId != _state.value.thisRunId) return
        val events = timer.offer(fix.lat, fix.lng, fix.epochMs.toDouble(), fix.mocked, fix.offTrack)
        val missed = timer.missedCheckpoint
        if (events.isEmpty()) {
            val cue = _state.value.courseCue
            if (cue.withMissed(missed) == cue) return
        }
        publishCourseEvents(events, missed)
    }

    /// The runner pressed Stop: a recording that ends in the finish box, or
    /// just short of it, finishes there (the matcher's slack). Cued before
    /// the service stops, while it can still buzz.
    private fun settleCourseTimer() {
        try {
            val done = courseTimer?.settle() ?: return
            publishCourseEvents(listOf(done))
        } catch (e: Throwable) {
            Log.w(TAG, "course timer not settled; the run stops as usual", e)
        }
    }

    private fun publishCourseEvents(events: List<CourseEvent>, missed: Int? = null) {
        val cue = courseCueAfter(_state.value.courseCue, events).withMissed(missed)
        if (events.isEmpty() && cue == _state.value.courseCue) return
        _state.value = _state.value.copy(courseCue = cue)
        publishCourseGlance(_state.value.thisRunId, cue)
        for (e in events) {
            try {
                when (e) {
                    is CourseEvent.Started ->
                        RunRecordingService.courseCue(getApplication(), RunRecordingService.RACE_CUE_START, null)
                    is CourseEvent.Finished ->
                        RunRecordingService.courseCue(getApplication(), RunRecordingService.RACE_CUE_FINISH, e.elapsedS)
                    is CourseEvent.Checkpoint ->
                        RunRecordingService.courseCheckpointCue(getApplication(), missed = false, e.number, e.count)
                    is CourseEvent.MissedCheckpoint ->
                        RunRecordingService.courseCheckpointCue(getApplication(), missed = true, e.number, e.count)
                    // No buzz or voice: nothing timed, as on the phone, which
                    // says it on the summary; the screen and tile say it here.
                    is CourseEvent.Refused -> Unit
                }
            } catch (ex: Throwable) {
                Log.w(TAG, "course cue not sent; timing carries on", ex)
            }
        }
    }

    /// The same words on the active-run tile (#1438): written into this
    /// run's metrics (never another run's) and the tile nudged. L4: a failure
    /// costs the tile its line, nothing else.
    private fun publishCourseGlance(runId: String?, cue: CourseCueView?) {
        try {
            RecordingRepository.update { if (runId != null && it.runId == runId) it.copy(courseCue = cue) else it }
            com.runapp.watchwear.tiles.ActiveRunTileService.requestUpdate(getApplication())
        } catch (e: Throwable) {
            Log.w(TAG, "course line not put on the tile; timing carries on", e)
        }
    }

    private fun observeRecording() {
        recordingObserverJob = launchGuarded {
            RecordingRepository.metrics.collect { m ->
                when (m.stage) {
                    RecordingRepository.Stage.Recording,
                    RecordingRepository.Stage.Paused -> {
                        _state.value = _state.value.copy(
                            stage = if (m.stage == RecordingRepository.Stage.Paused)
                                Stage.Paused else Stage.Running,
                            elapsedMs = m.elapsedMs,
                            distanceM = m.distanceM,
                            paceSecPerKm = m.paceSecPerKm,
                            bpm = m.bpm,
                            hrAvailability = m.hrAvailability,
                            locationAvailable = m.locationAvailable,
                            activityType = m.activityType,
                            lapCount = m.laps.size,
                            offRouteDistanceM = m.offRouteDistanceM,
                            offRoute = m.offRoute,
                            routeRemainingM = m.routeRemainingM,
                            routeWaypoints = m.routeWaypoints,
                            steps = m.steps,
                            workoutView = m.workoutView,
                        )
                        maybePushRacePing(m)
                        try {
                            syncRaceTimerRun(m)
                            maybeBindRace(m)
                            updateRaceTimer()
                            maybeNoteRaceFirstFix(m)
                            maybeAdvanceRaceFinish(m)
                            handleRaceTimer(m)
                        } catch (e: Throwable) {
                            Log.w(TAG, "race finish tracking failed; the run records on", e)
                        }
                        // Debug builds only: the line-calibration capture
                        // (#1304 § 6) takes fixes by the race feed's own rule.
                        try {
                            if (BuildConfig.DEBUG) {
                                val p = m.latestPoint
                                if (p != null) LineCalibrationCapture.shared.offer(
                                    runId = m.runId,
                                    recording = m.stage == RecordingRepository.Stage.Recording,
                                    fixKey = p.epochMs,
                                    fix = GateFix(
                                        p.lat,
                                        p.lng,
                                        raceFixDeviceMs(
                                            fixElapsedRealtimeMs = p.elapsedRealtimeMs,
                                            nowWallMs = System.currentTimeMillis(),
                                            nowElapsedRealtimeMs = SystemClock.elapsedRealtime(),
                                        ).toDouble(),
                                        m.distanceM,
                                    ),
                                )
                            }
                        } catch (e: Throwable) {
                            Log.w(TAG, "line calibration capture failed; the run records on", e)
                        }
                    }
                    RecordingRepository.Stage.Finished -> handleFinishedRun(m)
                    RecordingRepository.Stage.Idle -> Unit
                }
            }
        }
    }

    private fun maybePushRacePing(m: RecordingRepository.Metrics) {
        val race = boundRace ?: _state.value.activeRace?.takeIf { it.isRunning } ?: return
        val point = m.latestPoint ?: return
        val now = System.currentTimeMillis()
        if (now - lastRacePingAtMs < 10_000) return
        lastRacePingAtMs = now
        val token = supabase.currentAccessToken ?: return
        val uid = supabase.authedUserId ?: return
        // Another account signed in mid-run: its race page is not this runner's.
        if (runOwner(m.ownerUserId, uid) != uid) return
        val sinceStart = raceSinceStartLineS(raceTimer.start, now)
        racePingJob = launchGuarded {
            val sample = try {
                raceClient.pushPing(
                    accessToken = token,
                    userId = uid,
                    eventId = race.eventId,
                    instanceStart = race.instanceStart,
                    lat = point.lat,
                    lng = point.lng,
                    distanceM = m.distanceM,
                    elapsedS = (m.elapsedMs / 1000).toInt(),
                    bpm = m.bpm,
                    sinceStartLineS = sinceStart,
                )
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                // ignore — pings are best-effort.
                null
            }
            sample?.let { onClockSample(it) }
        }
    }

    private fun onClockSample(sample: RaceSessionClient.ClockSample) {
        val wins = clockSampleWins(sample.receivedAtMs - sample.sentAtMs, serverClockRttMs)
        serverClock.addSample(sample.sentAtMs, sample.receivedAtMs, sample.serverAtMs)
        if (wins) rememberClockOffset(sample)
        val race = boundRace ?: return
        val run = _state.value.raceRun ?: return
        val gun = gunStartDeviceMs(race.goAtMs, serverClock.offsetMs)
        if (gun != run.gunStartDeviceMs) {
            _state.value = _state.value.copy(raceRun = run.copy(gunStartDeviceMs = gun))
        }
    }

    /// Keep the offset a winning sample gave on the watch, so a restart with
    /// no signal still knows it. L4: a failed write costs only that.
    private fun rememberClockOffset(sample: RaceSessionClient.ClockSample) {
        val entry = clockOffsetEntry(sample) ?: return
        serverClockRttMs = entry.rttMs
        if (supabase.authedUserId == null) return
        launchGuarded {
            try {
                raceResults.cacheClockOffset(entry)
            } catch (e: Throwable) {
                Log.w(TAG, "clock offset not kept; it holds while the app runs", e)
            }
        }
    }

    /// After a restart, the offset kept within the last day stands in until a
    /// ping measures one, so the restored race is judged on the server clock.
    private suspend fun restoreClockOffset() {
        if (clockRestoreTried) return
        clockRestoreTried = true
        val kept = try {
            raceResults.cachedClockOffset()
        } catch (e: Throwable) {
            Log.w(TAG, "kept clock offset unreadable; the next ping measures one", e)
            null
        } ?: return
        val entry = restorableClockOffset(kept, System.currentTimeMillis())
        if (entry == null) {
            try {
                raceResults.cacheClockOffset(null)
            } catch (e: Throwable) {
                Log.w(TAG, "stale clock offset not dropped; it is ignored again next time", e)
            }
            return
        }
        if (serverClock.offsetMs != null) return
        serverClock.seed(entry)
        serverClockRttMs = entry.rttMs
    }

    /// `Flow.catch` was the wrong operator here and its cost was total: catch
    /// COMPLETES the flow, so one failed read froze `queuedCount` at its last
    /// value for the life of the process — 0 on a cold start — and the pre-run
    /// "Sync N runs" chip, gated on `queuedCount > 0`, never appeared again. A
    /// runner rebooting into a corrupt queue was shown nothing at all. Catching
    /// is not a judgement about corruption; it is a judgement that the FIRST
    /// failure is the LAST one, which nothing establishes. Retrying makes the
    /// cheap distinguishing test — read it again — and costs one file open
    /// (decisions § 1104).
    private fun observeQueue() {
        queueWatchJob = launchGuarded {
            store.queue
                .retryWhen { e, attempt ->
                    Log.w(TAG, "run queue stream failed, retry $attempt", e)
                    _state.value = _state.value.copy(queueUnreadable = true)
                    delay(queueReadRetryDelayMs(attempt))
                    true
                }
                .collect { list ->
                val wasUnreadable = _state.value.queueUnreadable
                lastReadQueue = list
                _state.value = _state.value.copy(
                    queuedCount = runsUploadableBy(sessionUserId, list).size,
                    queueUnreadable = false,
                    thisRunSynced = _state.value.thisRunId?.let { id ->
                        list.none { it.id == id }
                    } ?: _state.value.thisRunSynced,
                )
                onQueueBecameReadable(wasUnreadable)
            }
        }
    }

    private fun observeConnectivity() {
        connectivityJob = launchGuarded {
            var seeded = false
            networkWatcher.availability().collect { online ->
                _state.value = _state.value.copy(online = online)
                if (!seeded) { seeded = true; return@collect }
                if (online && _state.value.authed) drainQueue()
            }
        }
    }

    /// Poll for an armed / running race the user is RSVP'd to. The watch
    /// has no realtime client today so we poll — 30s cadence is fine
    /// because the organiser usually arms a few minutes before GO.
    private fun observeRace() {
        racePollJob = launchGuarded {
            while (true) {
                if (authReady.value) restoreCachedRace()
                kotlinx.coroutines.delay(5_000)
                if (authReady.value) refreshRace()
                kotlinx.coroutines.delay(25_000)
            }
        }
    }

    /// After a restart the watch knows its race before any poll answers: the
    /// one kept at the last poll, with its course, unless it has finished or
    /// its window has closed since. The poll replaces it once it has signal.
    private suspend fun restoreCachedRace() {
        restoreClockOffset()
        if (raceRestoreTried || boundRace != null || _state.value.activeRace != null) return
        val uid = supabase.authedUserId ?: return
        raceRestoreTried = true
        val asked = accountEpoch.mark()
        val restored = try {
            raceResults.restoreActiveRace(uid, System.currentTimeMillis() + (serverClock.offsetMs ?: 0L))
        } catch (e: Throwable) {
            Log.w(TAG, "cached race unreadable; the race is found by the next poll", e)
            null
        } ?: return
        if (accountEpoch.isLate(asked)) return
        if (boundRace != null || _state.value.activeRace != null) return
        if (restored.course != null) raceCourseFromCacheKey = "${restored.eventId}|${restored.instanceStart}"
        _state.value = _state.value.copy(activeRace = restored)
    }

    /// Keep the race this poll found on the watch, or forget it; a write only
    /// when it changed. L4: a failed write leaves the race timed while the
    /// app runs.
    private suspend fun cacheActiveRace(uid: String?, race: ActiveRaceState?) {
        val entry = uid?.let { activeRaceCacheEntry(it, race) }
        if (raceCacheWritten && entry == raceCacheEntry) return
        try {
            raceResults.cacheActiveRace(entry)
            raceCacheEntry = entry
            raceCacheWritten = true
        } catch (e: Throwable) {
            Log.w(TAG, "race not cached; it is still timed while the app runs", e)
        }
    }

    private suspend fun refreshRace() {
        val token = supabase.currentAccessToken ?: return
        val uid = supabase.authedUserId ?: return
        val asked = accountEpoch.mark()
        // Withdrawn finishes first, then every result this account owes.
        raceOutbox.replay(token, uid)
        if (accountEpoch.isLate(asked)) return
        boundRace?.let { bound ->
            refreshBoundRace(token, uid, bound)
            return
        }
        try {
            val active = raceClient.fetchActive(token, uid)
            val previous = _state.value.activeRace
            val newState = active?.let {
                val sameRace = previous != null &&
                    previous.eventId == it.eventId &&
                    previous.instanceStart == it.instanceStart
                val keepCourse = keepPolledRaceCourse(previous, it, raceCourseFromCacheKey, raceCourseReadFor)
                raceCourseFromCacheKey = null
                ActiveRaceState(
                    eventId = it.eventId,
                    instanceStart = it.instanceStart,
                    status = it.status,
                    startedAtMs = it.startedAtIso?.let(::parseServerInstantMs),
                    eventTitle = it.eventTitle,
                    course = previous?.course?.takeIf { keepCourse }
                        ?: loadRaceCourse(token, uid, it.eventId, it.instanceStart, it.status),
                    startMode = it.startMode,
                    startInstantMs = it.startInstantIso?.let(::parseServerInstantMs),
                    attemptArmed = sameRace && previous?.attemptArmed == true,
                    windowClosesAtMs = it.windowClosesAtIso?.let(::parseServerInstantMs),
                )
            }
            // The next account's run would bind to this one's race.
            if (accountEpoch.isLate(asked)) return
            if (newState != _state.value.activeRace) {
                _state.value = _state.value.copy(activeRace = newState)
            }
            cacheActiveRace(uid, newState)
            if (accountEpoch.isLate(asked)) return
            forgetUndoneUnlessPolled(newState)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            // Polling is advisory; swallow failures so a flaky connection
            // doesn't spam the UI with errors. With no signal the race kept
            // on the watch stands in.
            restoreCachedRace()
        }
    }

    /// The course is optional twice over: the runner may have picked none,
    /// and a read can fail. Either way the race still runs, finishing by hand.
    /// A course read is kept on the watch, and a failed read falls back to it,
    /// so a race found with signal times by its lines without (#1307
    /// offline).
    private suspend fun loadRaceCourse(
        token: String,
        uid: String,
        eventId: String,
        instanceStart: String,
        status: String,
    ): RaceSessionClient.RaceCourse? {
        return try {
            readRaceCourse(token, uid, eventId, instanceStart, status)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            Log.w(TAG, "race course not loaded; trying the watch's cached copy", e)
            try {
                raceResults.cachedCourse(uid, eventId, instanceStart)
            } catch (e2: Throwable) {
                Log.w(TAG, "cached race course unreadable; finish falls back to manual", e2)
                null
            }
        }
    }

    /// The course off the server, kept on the watch; throws when the read
    /// fails, and only an answered read is marked in [raceCourseReadFor].
    private suspend fun readRaceCourse(
        token: String,
        uid: String,
        eventId: String,
        instanceStart: String,
        status: String,
    ): RaceSessionClient.RaceCourse? {
        val fetched = raceClient.fetchCourse(token, uid, eventId, instanceStart)
        raceCourseReadFor = raceCourseReadMark(eventId, instanceStart, status)
        if (fetched != null) {
            // The timer's last fallback follows the server too, so it can
            // never hand back a course older than one already answered.
            val key = "$eventId|$instanceStart"
            cachedRaceCourse = key to fetched
            cachedRaceCourseAsked = key
            try {
                raceResults.cacheCourse(CachedRaceCourse(uid, eventId, instanceStart, fetched))
            } catch (e: Throwable) {
                Log.w(TAG, "race course not cached; it still times this race while the app runs", e)
            }
        }
        return fetched
    }

    /// While a race run records, the questions are whether the host has ended
    /// it, whether the course has arrived late, and whether the course held
    /// is still the one the server has for the status just polled.
    private suspend fun refreshBoundRace(token: String, uid: String, bound: ActiveRaceState) {
        var status: String? = null
        try {
            status = raceClient.fetchSessionStatus(token, bound.eventId, bound.instanceStart)
            val end = raceHostEnd(
                status,
                decided = raceStopDecision != null,
                stopPending = raceStoppedAtMs != null,
            )
            when (end) {
                RaceHostEnd.END -> {
                    onRaceEndedByHost()
                    return
                }
                RaceHostEnd.END_AFTER_STOP -> {
                    onRaceEndedAfterStop()
                    return
                }
                RaceHostEnd.NONE -> Unit
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            Log.w(TAG, "race session status poll failed", e)
        }
        if (bound.course == null) {
            val course = loadRaceCourse(token, uid, bound.eventId, bound.instanceStart, status ?: bound.status)
                ?: return
            if (boundRace !== bound) return
            boundRace = bound.copy(course = course)
            evaluateRaceLateStart()
            return
        }
        if (!rereadBoundRaceCourse(bound, status, raceCourseReadFor, decided = raceStopDecision != null)) return
        // L4: a failed read, or a race with no course now, leaves the
        // recording and the course it is timed by as they were; the next poll
        // asks again.
        val course = try {
            readRaceCourse(token, uid, bound.eventId, bound.instanceStart, status ?: return)
        } catch (e: Throwable) {
            Log.w(TAG, "race course not read again; the recording keeps the one it holds", e)
            null
        } ?: return
        if (boundRace !== bound || course == bound.course) return
        boundRace = bound.copy(course = course)
        evaluateRaceLateStart()
    }

    /// The host ended the race: a restart must not bring it back.
    private fun forgetCachedRace() {
        launchGuarded { cacheActiveRace(null, null) }
    }

    private fun onRaceEndedAfterStop() {
        forgetCachedRace()
        raceEndedAfterStop = true
        _state.value = _state.value.copy(
            activeRace = null,
            raceRun = _state.value.raceRun?.copy(ended = true, finishPending = true),
        )
    }

    private fun onRaceEndedByHost() {
        forgetCachedRace()
        forgetUndoneFinish()
        raceEndedAfterStop = false
        raceStoppedAtMs = null
        raceEndedRunId = boundRunId
        boundRace = null
        boundRunId = null
        // Nothing more is timed for this run: the host ended its race.
        raceTimer.endRecording()
        _state.value = _state.value.copy(
            activeRace = null,
            raceRun = _state.value.raceRun?.copy(ended = true),
        )
    }

    /// "This run is my attempt" on the watch, and its undo, for an open
    /// self-timed window. Nothing binds in that mode without it.
    fun toggleAttempt() {
        val race = _state.value.activeRace ?: return
        if (!race.isSelfTimed) return
        _state.value = _state.value.copy(activeRace = race.copy(attemptArmed = !race.attemptArmed))
    }

    private fun maybeBindRace(m: RecordingRepository.Metrics) {
        // The race on offer is the signed-in account's, not that of a run
        // another one started.
        if (runOwner(m.ownerUserId, sessionUserId) != sessionUserId) return
        val race = raceToBind(
            alreadyBound = boundRace != null,
            runId = m.runId,
            endedRunId = raceEndedRunId,
            active = raceToRebindAfterUndo(_state.value.activeRace, raceUndone),
        ) ?: return
        boundRace = race
        boundRunId = m.runId
        raceTimer.bind()
        raceStopDecision = null
        raceStoppedAtMs = null
        raceEndedAfterStop = false
        raceFirstFixLat = null
        raceFirstFixLng = null
        raceRecordingStartedMs = m.startedAtMs.takeIf { it > 0L }
        _state.value = _state.value.copy(
            raceRun = RaceRunState(
                gunStartDeviceMs = gunStartDeviceMs(race.goAtMs, serverClock.offsetMs),
            ),
        )
    }

    /// The first finite fix of a bound race run, recording and undecided,
    /// whether or not the course has landed: the phone's `offerFix` takes it
    /// the same way.
    private fun maybeNoteRaceFirstFix(m: RecordingRepository.Metrics) {
        if (boundRace == null || raceFirstFixLat != null || raceStopDecision != null) return
        if (m.stage != RecordingRepository.Stage.Recording) return
        val p = m.latestPoint ?: return
        if (!p.lat.isFinite() || !p.lng.isFinite()) return
        raceFirstFixLat = p.lat
        raceFirstFixLng = p.lng
        evaluateRaceLateStart()
    }

    /// Runs on the first fix and again when the course lands, whichever is
    /// second. Once flagged it stays flagged for the run.
    private fun evaluateRaceLateStart() {
        val race = boundRace ?: return
        val run = _state.value.raceRun ?: return
        if (run.lateStart || run.ended || raceStopDecision != null) return
        val late = raceLateStart(
            gunMs = race.goAtMs,
            recordingStartedDeviceMs = raceRecordingStartedMs,
            serverOffsetMs = serverClock.offsetMs,
            firstFixLat = raceFirstFixLat,
            firstFixLng = raceFirstFixLng,
            course = race.course,
        )
        if (late) _state.value = _state.value.copy(raceRun = run.copy(lateStart = true))
    }

    /// A new run starts the timer afresh; it follows the recording from its
    /// Start, bound to a race or not (#1307 M1).
    private fun syncRaceTimerRun(m: RecordingRepository.Metrics) {
        val id = m.runId ?: return
        if (id == raceTimerRunId) return
        raceTimerRunId = id
        lastRaceFixKey = Long.MIN_VALUE
        raceTimer.beginRecording()
        raceUndone = null
        raceUndoneAtMs = null
        restoreUndoneFinish(id)
    }

    /// The app restarted mid-recording after an undo: the start that finish
    /// was measured from stands, and the finish line is armed again for a
    /// later crossing, never the one taken back (#1307 m11). L4: an unreadable
    /// entry leaves the recording timed as a fresh one.
    private fun restoreUndoneFinish(runId: String) {
        launchGuarded {
            val stored = try {
                raceResults.undoneFinish()
            } catch (e: Throwable) {
                Log.w(TAG, "undone race finish unreadable; this recording times afresh", e)
                null
            } ?: return@launchGuarded
            val entry = undoneFinishFor(stored, runId)
            if (entry == null) {
                dropKeptUndone()
                return@launchGuarded
            }
            if (raceTimerRunId != runId) return@launchGuarded
            raceUndone = entry
            raceUndoneAtMs = maxOf(raceUndoneAtMs ?: entry.undoneFinishMs, entry.undoneFinishMs)
            raceTimer.restoreUndone("${entry.eventId}|${entry.instanceStart}", entry.start?.toStart(), entry.undoneFinishMs)
        }
    }

    private fun raceRunOwner(): String? =
        runOwner(RecordingRepository.metrics.value.ownerUserId, sessionUserId)

    /// Keep the finish just taken back with its race, recording and start.
    private fun keepUndoneFinish(entry: UndoneRaceFinish?) {
        raceUndone = entry ?: return
        launchGuarded {
            try {
                raceResults.keepUndoneFinish(entry)
            } catch (e: Throwable) {
                Log.w(TAG, "undone race finish not kept; a restart would time this run afresh", e)
            }
        }
    }

    /// The undo no longer applies: the race finished, ended, or the recording
    /// did.
    private fun forgetUndoneFinish() {
        if (raceUndone == null) return
        raceUndone = null
        launchGuarded { dropKeptUndone() }
    }

    private suspend fun dropKeptUndone() {
        try {
            raceResults.keepUndoneFinish(null)
        } catch (e: Throwable) {
            Log.w(TAG, "undone race finish not forgotten; it names a recording that is over", e)
        }
    }

    /// A poll with no recording bound that no longer finds the undone
    /// finish's race forgets it: that race is over or gone.
    private suspend fun forgetUndoneUnlessPolled(active: ActiveRaceState?) {
        if (boundRace != null) return
        val kept = raceUndone ?: try {
            raceResults.undoneFinish()
        } catch (e: Throwable) {
            Log.w(TAG, "undone race finish unreadable; left for the next poll", e)
            return
        } ?: return
        if (undoneFinishOutlivesPoll(kept, active, sessionUserId)) return
        raceUndone = null
        dropKeptUndone()
    }

    /// The race the timer follows, its course (off the bound race, the
    /// active race, or the watch's cache) and the offset. A finish a replay
    /// finds is acted on in [handleRaceTimer].
    private fun updateRaceTimer() {
        val target = raceTargetFor(boundRace, _state.value.activeRace, raceTimer.recording)
        val course = target?.let { t ->
            boundRace?.course
                ?: _state.value.activeRace
                    ?.takeIf { it.eventId == t.eventId && it.instanceStart == t.instanceStart }
                    ?.course
                ?: cachedRaceCourse?.takeIf { it.first == t.key }?.second
        }
        if (target != null && course == null) loadCachedRaceCourse(target)
        raceTimer.update(target, course, serverClock.offsetMs)
    }

    /// The course cached on the watch for the race the timer follows, read
    /// once per race: the course with no signal (#1307 offline).
    private var cachedRaceCourse: Pair<String, RaceSessionClient.RaceCourse>? = null
    private var cachedRaceCourseAsked: String? = null

    private fun loadCachedRaceCourse(target: RaceTarget) {
        if (cachedRaceCourseAsked == target.key) return
        cachedRaceCourseAsked = target.key
        val uid = supabase.authedUserId ?: return
        launchGuarded {
            val course = try {
                raceResults.cachedCourse(uid, target.eventId, target.instanceStart)
            } catch (e: Throwable) {
                Log.w(TAG, "cached race course unreadable; the race finishes by hand", e)
                null
            } ?: return@launchGuarded
            cachedRaceCourse = cachedRaceCourseAfterLoad(cachedRaceCourse, target.key, course)
        }
    }

    private fun maybeAdvanceRaceFinish(m: RecordingRepository.Metrics) {
        val p = m.latestPoint ?: return
        val offerable = raceFixOfferable(
            recording = m.stage == RecordingRepository.Stage.Recording,
            decided = raceStopDecision != null,
            fixKey = p.epochMs,
            lastFixKey = lastRaceFixKey,
        )
        if (!offerable) return
        lastRaceFixKey = p.epochMs
        val atMs = raceFixDeviceMs(
            fixElapsedRealtimeMs = p.elapsedRealtimeMs,
            nowWallMs = System.currentTimeMillis(),
            nowElapsedRealtimeMs = SystemClock.elapsedRealtime(),
        )
        raceTimer.offer(RaceFinish.Fix(p.lat, p.lng, atMs, m.distanceM))
    }

    /// Publish the distance to the start line, and act on a finish the timer
    /// found once the recording is bound to its race.
    private fun handleRaceTimer(m: RecordingRepository.Metrics) {
        val toStart = raceTimer.distanceToStartM
        if (toStart != _state.value.raceToStartM) _state.value = _state.value.copy(raceToStartM = toStart)
        if (boundRace == null || raceStopDecision != null) return
        val finish = raceTimer.takePendingFinish() ?: return
        onRaceAutoFinish(finish, m)
    }

    /// The runner reached the finish. A finish-line crossing files the result
    /// at once and holds the run paused for [RACE_UNDO_WINDOW_MS] behind "Not
    /// finished? Resume" (#1307 m11), then stops; any other automatic finish
    /// stops the run, which files it in [handleFinishedRun].
    private fun onRaceAutoFinish(finish: RaceFinish.Finish, m: RecordingRepository.Metrics) {
        val race = boundRace ?: return
        val decision = RaceStopDecision(RaceFinish.Outcome.AUTO_FINISH, finish.epochMs, finish.coveredM, finish)
        forgetUndoneFinish()
        cueRaceCrossing(RunRecordingService.RACE_CUE_FINISH)
        if (finish.detection != RaceFinish.FinishDetection.GATE) {
            stopForRace(decision)
            return
        }
        raceStopDecision = decision
        fileLineFinish(race, decision, m)
        RunRecordingService.pause(getApplication())
        _state.value = _state.value.copy(raceRun = _state.value.raceRun?.copy(undoOpen = true))
        raceUndoJob?.cancel()
        raceUndoJob = launchGuarded {
            delay(RACE_UNDO_WINDOW_MS)
            if (_state.value.raceRun?.undoOpen != true) return@launchGuarded
            _state.value = _state.value.copy(raceRun = _state.value.raceRun?.copy(undoOpen = false))
            RunRecordingService.stop(getApplication())
        }
    }

    /// The line finish reaches the leaderboard at the line, without `run_id`:
    /// the run row does not exist until Stop saves it, and Stop files the
    /// same finish again with the run.
    private fun fileLineFinish(race: ActiveRaceState, decision: RaceStopDecision, m: RecordingRepository.Metrics) {
        val uid = runOwner(m.ownerUserId, sessionUserId) ?: return
        val result = try {
            buildRaceResult(
                race = race,
                decision = decision,
                userId = uid,
                runId = null,
                runStartedAtMs = m.startedAtMs,
                elapsedS = (m.elapsedMs / 1000).toInt(),
                serverOffsetMs = serverClock.offsetMs,
                start = raceTimer.start,
            )
        } catch (e: Throwable) {
            Log.e(TAG, "line finish not built; Stop files it with the run", e)
            return
        }
        raceFilingJob = launchGuarded { raceOutbox.file(accessTokenOf(uid), result) }
    }

    /// "Not finished? Resume": void the line finish and record on. The rest
    /// of this run finishes by hand (Stop, then Finish), from the same start:
    /// a line that finished the runner once where they were not finishing
    /// would do it again.
    private fun undoRaceFinish() {
        raceUndoJob?.cancel()
        raceUndoJob = null
        val race = boundRace
        val undoneAtMs = raceStopDecision?.finishEpochMs
        if (undoneAtMs != null) raceUndoneAtMs = undoneAtMs
        raceTimer.voidAutoFinish()
        keepUndoneFinish(undoneRaceFinishEntry(race, boundRunId, undoneAtMs, raceTimer.start, raceRunOwner()))
        raceStopDecision = null
        raceStoppedAtMs = null
        _state.value = _state.value.copy(raceRun = _state.value.raceRun?.copy(undoOpen = false))
        RunRecordingService.resume(getApplication())
        val uid = runOwner(RecordingRepository.metrics.value.ownerUserId, sessionUserId) ?: return
        if (race == null) return
        val filing = raceFilingJob
        launchGuarded {
            filing?.join()
            raceOutbox.void(accessTokenOf(uid), uid, race.eventId, race.instanceStart)
        }
    }

    /// The held token while it is [userId]'s, null otherwise: a race result is
    /// then kept for that account's next session.
    private fun accessTokenOf(userId: String): String? =
        supabase.currentAccessToken?.takeIf { supabase.authedUserId == userId }

    /// One round trip to the server clock, for the debug calibration screen.
    suspend fun sampleServerClock(): RaceSessionClient.ClockSample? = try {
        raceClient.sampleServerNow(supabase.currentAccessToken)
    } catch (e: CancellationException) {
        throw e
    } catch (e: Throwable) {
        Log.w(TAG, "server clock sample failed", e)
        null
    }

    /// The watch's last known position, for centring a line where it stands.
    suspend fun lastKnownPosition(): GpsPoint? = try {
        lastFixSource.lastLocation()
    } catch (e: Throwable) {
        Log.w(TAG, "no last known position", e)
        null
    }

    /// The haptic and the spoken line for a start- or finish-line crossing,
    /// played by the recording service, which owns the vibrator and the TTS
    /// engine. L4: a cue that cannot be sent costs nothing but the cue.
    private fun cueRaceCrossing(kind: String) {
        try {
            RunRecordingService.raceCue(getApplication(), kind)
        } catch (e: Throwable) {
            Log.w(TAG, "race $kind cue not sent; timing carries on", e)
        }
    }

    private fun stopForRace(decision: RaceStopDecision) {
        raceStopDecision = decision
        RunRecordingService.stop(getApplication())
    }

    private fun finishRaceNow(race: ActiveRaceState) {
        stopForRace(
            raceFinishDecision(
                settled = settleRaceTimer(),
                coveredM = _state.value.distanceM,
                courseDistanceM = race.course?.distanceM,
                stoppedAtMs = raceStoppedAtMs ?: System.currentTimeMillis(),
                lapsMet = raceLapsMet(_state.value.distanceM),
            ),
        )
    }

    /// The runner stopped racing: remember when, so a Finish chosen on the
    /// paused screen is timed here.
    private fun markRaceStopped() {
        if (boundRace == null || raceStopDecision != null) return
        if (raceStoppedAtMs == null) raceStoppedAtMs = System.currentTimeMillis()
    }

    /// The lap rule at [coveredM] for a hand finish; null (the distance
    /// decides) when the timer has none or fails.
    private fun raceLapsMet(coveredM: Double): Boolean? = try {
        raceTimer.lapsMet(coveredM)
    } catch (e: Throwable) {
        Log.w(TAG, "race lap rule failed; judged by distance", e)
        null
    }

    private fun settleRaceTimer(): RaceFinish.Finish? = try {
        raceTimer.settle()
    } catch (e: Throwable) {
        Log.w(TAG, "race finish detector failed to settle; judged by distance", e)
        null
    }

    private fun bootstrapAuth() {
        launchGuarded {
            val cached = sessionMutex.withLock {
                sessionStore.current()?.also { applySession(it) }
            }
            if (cached != null) {
                refreshIfExpired(cached)
                drainQueue()
                checkLastRunDeletedElsewhere()
                return@launchGuarded
            }
            if (BuildConfig.BYPASS_LOGIN) {
                try {
                    signInWithEmailInternal("runner@test.com", "testtest")
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Throwable) { /* sign-in screen will surface */ }
            }
        }
        launchGuarded {
            try {
                sessionBridge.current()?.let { payload ->
                    val stored = StoredSession.fromPayload(payload)
                    adoptSession(stored)
                    refreshIfExpired(stored)
                    drainQueue()
                    checkLastRunDeletedElsewhere()
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) { /* no paired phone, fine */ }
        }
        launchGuarded {
            sessionBridge.events
                .catch { e -> Log.w(TAG, "session bridge stream failed", e) }
                .collect { event ->
                    try {
                        when (event) {
                            is SessionEvent.Updated -> {
                                adoptSession(StoredSession.fromPayload(event.payload))
                                // Its own job: a sign-out is the next event
                                // here, and ends a drain it must not wait for.
                                launchGuarded {
                                    drainQueue()
                                    checkLastRunDeletedElsewhere()
                                }
                            }
                            SessionEvent.Cleared -> tearDownSession()
                        }
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Throwable) {
                        // Encrypted-store I/O and the route + run + tile wipes
                        // all run from here. The sibling one-shot
                        // read of the same payload was already guarded; this
                        // one was not, so a throw reached the thread's
                        // uncaught handler and took the recording service
                        // down with the process. `launchGuarded` is the net
                        // under that now; this stays because a failure the
                        // runner's session depends on is worth naming here
                        // rather than reading as an anonymous crash.
                        Log.w(TAG, "session bridge event failed", e)
                    }
                }
        }
    }

    /// Shared teardown for both the user-initiated `signOut` and the
    /// phone-side sign-out signal that arrives on the SessionBridge as
    /// `SessionEvent.Cleared`. Mirrors `signOut`'s state mutation so the
    /// two paths can't drift.
    ///
    /// Sign-out is the single point where every per-user cache on the
    /// watch is wiped so nothing carries over to the next user:
    ///   - in-memory Supabase credentials (`clearCredentials`)
    ///   - the encrypted session (`sessionStore`)
    ///   - the route cache (`routeStore`)
    ///   - the upload queue + its on-disk track files (`store`), except a
    ///     run whose upload this cuts off, which stays for its own account —
    ///     see `LocalRunStore.clear`
    ///   - the crash checkpoint + its track file (`checkpoints`), which is
    ///     the SAME payload on a parallel path and used to outlive the
    ///     queue wipe entirely
    ///   - cached map tiles (`TileSource`)
    private suspend fun tearDownSession() {
        // Its reads may be waiting on a dead network, and belong to the
        // account that is leaving.
        lastRunCheck.cancel()
        val leavingUserId = sessionMutex.withLock {
            // Under the lock: a sign-out during the cold start's restore finds
            // the account only once that has finished, or only on disk.
            val leaving = leavingAccount(sessionUserId, storedUserIdOrNull())
            supabase.clearCredentials()
            sessionStore.clear()
            sessionUserId = null
            accountEpoch.accountChanged()
            leaving
        }
        universalPrivacyDefault = null
        // After the credentials are gone, so no drain can start under them
        // once this has ended the ones running.
        val cutOffRunId = endDrains()
        routeStore.clear()
        // A result owed under this account must not be replayed under the
        // next one's session; the user-id check in the replay is the second
        // lock on the same door.
        try {
            raceResults.clearFor(leavingUserId)
        } catch (e: Throwable) {
            Log.w(TAG, "pending race results not cleared on sign-out", e)
        }
        // Drop unsynced runs (+ their track files), all but one cut off
        // mid-upload. See LocalRunStore.clear.
        val kept = store.clear(leavingUserId, cutOffRunId)
        // And the crash checkpoint: the same run payload by a different door.
        // Left behind, it offered the next account this one's distance and
        // queued its track for them (decisions § 1301), at the cost of a
        // crashed run the runner signed out before recovering. One that names
        // another account stays for it (decisions § 3759).
        val stranded = checkpoints.clearFor(leavingUserId)
        // A checkpoint can outlive the queueing of its run, and then names the
        // same file as a run kept above.
        for (cp in stranded) {
            if (kept.any { it.trackFilePath == cp.trackFilePath }) continue
            withContext(Dispatchers.IO) {
                // The checkpoint naming this file is cleared on the line above,
                // so a throw here leaves an orphan and nothing to retry from.
                // `sweepOrphanTracks` is the second pass over it.
                runCatching { File(cp.trackFilePath).delete() }
            }
        }
        // Drop cached map tiles too — prefetched route tiles reveal where
        // the signed-out user runs, so they don't carry over to the next
        // user on this watch.
        try {
            com.runapp.watchwear.ui.TileSource.get(getApplication()).clear()
        } catch (e: Throwable) {
            // Not cosmetic: the cache that survives is a map of where the
            // signed-out user runs. Nothing here can force it, but a
            // silent failure left no trace that it had happened.
            Log.w(TAG, "tile cache not cleared on sign-out", e)
        }
        // The watch face shows the last run to anyone who looks at the wrist,
        // so it goes with the account that ran it.
        forgetLastRun { lastRunStore.clear() }
        authReady.value = false
        raceRestoreTried = false
        serverClock = ServerClockOffset()
        serverClockRttMs = null
        clockRestoreTried = false
        raceUndone = raceUndone?.takeIf { staysThroughSignOut(it.userId, leavingUserId) }
        raceCacheEntry = null
        raceCacheWritten = false
        raceCourseFromCacheKey = null
        _state.value = _state.value.forNextAccount().copy(
            authed = false,
            authFault = null,
            syncFault = null,
            syncBlockedBy = null,
            rejectedRunIds = emptySet(),
            queuedCount = runsUploadableBy(null, kept).size,
            // The race found for the account leaving goes with it, as its
            // cached copy did above.
            activeRace = null,
            stage = Stage.PreRun,
            routes = emptyList(),
            selectedRoute = null,
            // The prompt may already be on screen — `checkRecovery` runs from
            // `init` — and it outlived the checkpoint it was raised for, so a
            // tap after sign-out would have queued a run the store above just
            // dropped.
            pendingRecovery = null,
        )
    }

    private fun checkBatteryOptimisation() {
        _state.value = _state.value.copy(
            batteryOptimised = !BatteryOptimization.isExempt(getApplication()),
        )
    }

    fun refreshBatteryOptimisation() {
        checkBatteryOptimisation()
        checkBatteryLevel()
    }

    private fun checkBatteryLevel() {
        _state.value = _state.value.copy(
            batteryPercent = BatteryStatus.percent(getApplication()),
        )
    }

    /// Re-raise the recovery prompt `checkRecovery` withheld because the queue
    /// could not be read. Called from wherever the unreadable flag is CLEARED,
    /// which is both readers of that one file — the stream, which retries on
    /// its own backoff, and the drain, which is what the runner's own retry
    /// goes through.
    ///
    /// Until the read recovers there is nothing to re-raise: `gradeRecovery`
    /// answers `Ignore` and changes nothing, deliberately, because the queue
    /// is the only thing that can say whether the run is already banked
    /// somewhere better than this snapshot (decisions § 1107). The checkpoint
    /// survives to the next launch either way, so this is not what makes the
    /// run safe — it is what stops a runner being made to relaunch the app for
    /// a fault that has already cleared underneath them.
    ///
    /// Gated on the TRANSITION so the ordinary per-save emission does not
    /// re-read the checkpoint store on every queue change, and skipped while a
    /// prompt is already up so an arriving emission cannot swap the checkpoint
    /// under a decision the runner is mid-way through making (decisions § 1154).
    private fun onQueueBecameReadable(wasUnreadable: Boolean) {
        if (!wasUnreadable) return
        if (_state.value.pendingRecovery != null) return
        checkRecovery()
    }

    private fun checkRecovery() {
        launchGuarded {
            // Under the lock, so no account change lands between reading whose
            // a run is and showing it.
            sessionMutex.withLock {
                val account = leavingAccount(sessionUserId, storedUserIdOrNull())
                val recorder = RecordingRepository.metrics.value
                val live = recorder.runId.takeIf { recorder.stage != RecordingRepository.Stage.Idle }
                var offered = false
                for (cp in checkpoints.all()) {
                    when (crashedRunFate(cp, account, live)) {
                        CrashedRunFate.Offer -> if (!offered) offered = offerRecovery(cp)
                        CrashedRunFate.Queue -> queueForOwner(cp)
                        CrashedRunFate.Leave -> Unit
                    }
                }
            }
        }
    }

    private suspend fun offerRecovery(cp: Checkpoint): Boolean {
        when (gradeRecovery(cp)) {
            RecoveryAction.Offer -> {
                _state.value = _state.value.copy(pendingRecovery = cp)
                return true
            }
            RecoveryAction.Discard -> checkpoints.clearIfFor(cp.runId)
            RecoveryAction.Ignore -> Unit
        }
        return false
    }

    /// A failure leaves the checkpoint for the next look: nothing overwrites it.
    private suspend fun queueForOwner(cp: Checkpoint) {
        try {
            when (gradeRecovery(cp, activeRecording = false)) {
                RecoveryAction.Offer -> queueCheckpoint(cp, cp.ownerUserId)
                RecoveryAction.Discard -> checkpoints.clearIfFor(cp.runId)
                RecoveryAction.Ignore -> Unit
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            Log.e(TAG, "another account's crashed run not queued; its checkpoint stays", e)
        }
    }

    /// `store.contains` reads the same DataStore-backed queue the drain and the
    /// pre-run count read, and it fails the same way: a corrupt file THROWS
    /// rather than reads empty. It threw straight out of both callers into
    /// `launchGuarded`, which logs and swallows — so a cold start into an
    /// unreadable queue silently withheld the recovery prompt for a crashed
    /// run whose checkpoint is its only durable record, and a tap on that
    /// prompt did nothing at all (decisions § 1107).
    ///
    /// The two answers the failure could stand in for are not symmetric and
    /// the destructive one is not the cautious one: reading it as "already
    /// queued" grades `Discard`, which DELETES the checkpoint on precisely the
    /// condition under which the queue cannot be holding the run instead.
    /// Reading it as "not queued" grades `Offer`, and the recovery it offers
    /// cannot complete — `store.save` reads the same file. So the failure is
    /// its own answer: `Ignore` already means "leave it completely alone,
    /// neither prompt nor clear", the net stays armed, and the grade is retaken
    /// on the next launch.
    private suspend fun gradeRecovery(
        cp: Checkpoint,
        activeRecording: Boolean = RecordingRepository.metrics.value.stage != RecordingRepository.Stage.Idle,
    ): RecoveryAction {
        val alreadyQueued = try {
            store.contains(cp.runId)
        } catch (e: Throwable) {
            Log.e(TAG, "run queue unreadable — checkpoint left armed, ungraded", e)
            _state.value = _state.value.copy(queueUnreadable = true)
            return RecoveryAction.Ignore
        }
        return recoveryActionFor(
            activeRecording = activeRecording,
            alreadyQueued = alreadyQueued,
            trackFileExists = withContext(Dispatchers.IO) { File(cp.trackFilePath).exists() },
        )
    }

    /// User accepted the recovery prompt. Treat the checkpointed run as
    /// finished-as-of-savedAt and queue it for upload. The track file is
    /// already sealed on disk (the writer closes on service destroy), but
    /// may be an unclosed JSON array if the process was killed mid-flush;
    /// we re-seal it defensively before queueing.
    ///
    /// The grade is taken again here, not just when the prompt was raised:
    /// `bootstrapAuth` drains the queue on the same cold start, so a run that
    /// was merely queued when the prompt appeared can be uploaded — and its
    /// track file deleted — while the prompt sits on screen waiting for a tap.
    fun recoverCheckpoint() {
        val offered = _state.value.pendingRecovery ?: return
        val signedInAtTap = sessionUserId
        launchGuarded {
            // Read again: an account change may have named its owner since, or
            // queued it for that owner.
            val cp = checkpoints.all().firstOrNull { it.runId == offered.runId }
            if (cp == null || cp.owedToAnother(leavingAccount(sessionUserId, storedUserIdOrNull()))) {
                _state.value = _state.value.copy(pendingRecovery = null)
                return@launchGuarded
            }
            when (gradeRecovery(cp)) {
                RecoveryAction.Offer -> Unit
                // The run is captured somewhere strictly better than this
                // snapshot, so the snapshot goes. This is the only grade that
                // may clear it.
                RecoveryAction.Discard -> {
                    checkpoints.clearIfFor(cp.runId)
                    _state.value = _state.value.copy(pendingRecovery = null)
                    return@launchGuarded
                }
                // Nothing may be destroyed on this one. `Ignore` is either a
                // live recording whose crash-safety net this checkpoint IS, or
                // a queue that could not be read at all — and the old
                // `!= Offer` branch cleared the checkpoint on both, disarming
                // the net in the first case and dropping the run's only
                // durable record in the second. The prompt stays up too, so
                // the affordance is not silently taken away; the tap does
                // nothing until the read recovers, which is filed
                // (decisions § 1107).
                RecoveryAction.Ignore -> return@launchGuarded
            }
            val queued = queueCheckpoint(cp, runOwner(cp.ownerUserId, signedInAtTap)) ?: run {
                _state.value = _state.value.copy(pendingRecovery = null)
                return@launchGuarded
            }
            _state.value = _state.value.copy(
                pendingRecovery = null,
                lastRunSummary = FinishedSummary(
                    distanceM = queued.distanceM,
                    durationS = queued.durationS,
                    avgBpm = queued.avgBpm,
                    lapCount = cp.laps.size,
                    activityType = cp.activityType,
                    steps = cp.steps,
                ),
                stage = Stage.PostRun,
                thisRunId = cp.runId,
                thisRunSynced = false,
            )
            drainQueue(force = true)
        }
    }

    /// Queue [cp]'s run for [ownerUserId], then drop its checkpoint. Null when
    /// its track file has gone, which leaves nothing to recover.
    private suspend fun queueCheckpoint(cp: Checkpoint, ownerUserId: String?): QueuedRun? {
        val durationS = checkpointActiveDurationS(cp)
        // A recovered run is graded the same way the normal stop path
        // grades one; a checkpoint carrying no coverage measurement claims
        // none and keeps its average (decisions § 1083).
        val hr = heartRateClaim(
            bpmSum = cp.bpmSum,
            bpmCount = cp.bpmCount,
            hrAvailableMs = cp.hrAvailableMs,
            activeElapsedMs = durationS * 1000L,
        )
        val avgBpm = hr.avgBpm
        val sealed = sealTrackFile(cp.trackFilePath) ?: run {
            checkpoints.clearIfFor(cp.runId)
            return null
        }
        // Counted off the sealed file, as the server's replay will count
        // it: fixes written after the last checkpoint can open a segment.
        val segments = withContext(Dispatchers.IO) { trackFileSegmentCount(sealed) }
        val run = QueuedRun(
            id = cp.runId,
            startedAtIso = Instant.ofEpochMilli(cp.startedAtMs).toString(),
            durationS = durationS,
            distanceM = cp.distanceM,
            trackFilePath = sealed.absolutePath,
            avgBpm = avgBpm,
            hrCoverage = hr.coverage,
            activityType = cp.activityType,
            laps = cp.laps.map { QueuedLap(it.number, it.atMs, it.distanceM) },
            steps = cp.steps,
            // Same snapshot the normal stop path stamps — the
            // checkpoint carried the privacy default from record
            // time, so a recovered run uploads with the runner's
            // visibility, not the always-non-public DB default.
            isPublic = isPublicFromPrivacyDefault(cp.privacyDefault),
            distanceEstimator = cp.distanceEstimator,
            distanceStepFilledM = cp.distanceStepFilledM,
            distanceStepOverChordM = cp.distanceStepOverChordM,
            distanceSegments = segments?.takeIf { it >= 1 },
            locationProvider = cp.locationProvider,
            gnssSignal = cp.gnssSignal,
            trackComplete = cp.trackComplete,
            workoutReview = cp.workoutReview,
            routeId = cp.routeId,
            ownerUserId = ownerUserId,
        )
        store.save(run)
        checkpoints.clearIfFor(cp.runId)
        return run
    }

    /// If a track file is missing a closing `]` (process killed before
    /// `TrackWriter.close` ran), append one so it parses as JSON. Null when
    /// the file is gone — see `sealTrackFileOrNull` for why that is not
    /// stubbed into an empty array.
    private suspend fun sealTrackFile(path: String): File? =
        withContext(Dispatchers.IO) { sealTrackFileOrNull(File(path)) }

    /// Only the run the prompt showed.
    fun discardCheckpoint() {
        val offered = _state.value.pendingRecovery ?: return
        launchGuarded {
            checkpoints.clearIfFor(offered.runId)
            _state.value = _state.value.copy(pendingRecovery = null)
        }
    }

    // ----- Auth helpers -----

    private suspend fun adoptSession(s: StoredSession) {
        sessionMutex.withLock {
            val replaced = claimForReplacedAccount(s.userId)
            if (replaced) forgetReplacedAccount()
            sessionStore.save(s)
            val arrived = sessionUserId != s.userId
            applySession(s, replaced)
            if (arrived) requestGlanceUpdates()
        }
        // A crashed run is this account's to recover, or is queued for the one
        // that recorded it.
        checkRecovery()
    }

    /// What a sign-out would have wiped that the next account must not see.
    /// What is owed to the replaced one (runs, race results) stays.
    private suspend fun forgetReplacedAccount() {
        accountEpoch.accountChanged()
        forgetLastRun { lastRunStore.clear() }
        try {
            routeStore.clear()
            com.runapp.watchwear.ui.TileSource.get(getApplication()).clear()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            Log.w(TAG, "replaced account's routes or tiles not cleared", e)
        }
    }

    /// Another account can arrive with no sign-out before it: the phone replaces
    /// one data item, so the watch may see only the new session. Runs that name
    /// no account are then the old one's, and must say so before [nextUserId]
    /// can drain. A failed write refuses the new session rather than upload
    /// them to it.
    private suspend fun claimForReplacedAccount(nextUserId: String): Boolean {
        val leaving = leavingAccount(sessionUserId, sessionStore.current()?.userId) ?: return false
        if (leaving == nextUserId) return false
        RecordingRepository.claimFor(leaving)
        checkpoints.claimFor(leaving)
        store.claimFor(leaving)
        return true
    }

    /// An unreadable store must not stop a sign-out.
    private suspend fun storedUserIdOrNull(): String? = try {
        sessionStore.current()?.userId
    } catch (e: CancellationException) {
        throw e
    } catch (e: Throwable) {
        Log.w(TAG, "stored session unreadable at sign-out", e)
        null
    }

    private suspend fun saveRenewedSession(refreshed: SupabaseClient.RefreshedSession) {
        sessionMutex.withLock {
            val stored = sessionStore.current()
            renewedSessionToSave(
                stored = stored,
                authedUserId = supabase.authedUserId,
                heldAccessToken = supabase.currentAccessToken,
                refreshed = refreshed,
            )?.let { sessionStore.save(it) }
        }
    }

    private fun applySession(s: StoredSession, replaced: Boolean = false) {
        // Another account can sign in with no sign-out before it. The run this
        // cuts off stays queued and names its account already.
        if (replaced) {
            accountEpoch.accountChanged()
            lastRunCheck.cancel()
            endDrains()
            universalPrivacyDefault = null
            raceRestoreTried = false
            raceCacheEntry = null
            raceCacheWritten = false
            raceCourseFromCacheKey = null
            _state.value = _state.value.forNextAccount()
        }
        sessionUserId = s.userId
        supabase.applyCredentials(
            accessToken = s.accessToken,
            refreshToken = s.refreshToken,
            userId = s.userId,
            baseUrl = s.baseUrl,
            anonKey = s.anonKey,
        )
        _state.value = _state.value.copy(
            authed = true,
            authFault = null,
            queuedCount = runsUploadableBy(s.userId, lastReadQueue).size,
        )
        authReady.value = true
        // A push can land before the session of the account it names.
        refreshTodaysWorkout()
        refreshParkCourses()
        launchGuarded { takePushedRoutes() }
        // Pull the universal prefs bag once per session restore so the
        // pre-run activity picker opens on the user's phone-side
        // default (run / walk / hike / cycle) instead of the hardcoded
        // "run". Read-only on the wrist by design — the user edits
        // this from the phone or web. See parity.md row
        // `default_activity_type` + watch_wear/CLAUDE.md "Don't build
        // settings panels on the wrist."
        applyUniversalPrefsAsync()
    }

    /// Latest universal `privacy_default` ("public" / "followers" /
    /// "private"), set after every session restore. Snapshotted onto
    /// QueuedRun.isPublic at run-stop time so a later pref change can't
    /// retroactively flip an already-recorded run's visibility.
    /// `@Volatile` because reads land on the recording's coroutine
    /// continuation and writes land on the universal-prefs fetch
    /// continuation — they're never the same thread.
    @Volatile
    private var universalPrivacyDefault: String? = null

    /// Fetches the universal-prefs bag and applies the relevant fields:
    ///   - `default_activity_type` primes the pre-run picker chip (PreRun
    ///     stage only, and only when the user hasn't already moved off
    ///     the hardcoded default).
    ///   - `privacy_default` is cached on the VM; `handleFinishedRun`
    ///     reads it at stop-time so a watch-saved run respects the
    ///     user's universal visibility default. The wrist can only
    ///     write `is_public` (boolean), so `public → true` and
    ///     `followers` / `private` → false. The phone/web social layer
    ///     is the authoritative path for the `followers` nuance.
    private fun applyUniversalPrefsAsync() {
        launchGuarded {
            // Late, it would give the next account this one's public default.
            val settings = accountEpoch.answer { supabase.fetchUniversalSettings() } ?: return@launchGuarded
            // privacy_default — stash regardless of stage; the snapshot
            // matters at handleFinishedRun, which can run minutes or
            // hours after the fetch returns.
            universalPrivacyDefault = settings.privacyDefault
            // hr-zone cutoffs — resolved in priority order (explicit
            // hr_zones > max_hr_bpm > Tanaka 208−0.7×age from DOB). Stored on the
            // VM state so the RunningScreen can render "Z3" next to
            // BPM. Updated regardless of stage; null cutoffs disable
            // the badge silently.
            val resolved = resolveZoneCutoffs(settings, System.currentTimeMillis())
            _state.value = _state.value.copy(
                hrZoneCutoffs = resolved,
                bodyWeightKg = settings.bodyWeightKg,
                showCalories = settings.showCalories,
                voiceFeedbackEnabled = settings.voiceFeedbackEnabled,
                voiceFeedbackVerbosity = settings.voiceFeedbackVerbosity,
                workoutStepCuesEnabled = settings.workoutStepCuesEnabled,
                parkCourseCuesEnabled = settings.parkCourseCuesEnabled,
                preferredUnit = com.runapp.watchwear.recording.DistanceUnit
                    .fromPref(settings.preferredUnit),
            )
            // default_activity_type — only prime; never override a
            // started run or a manual chip choice.
            val preferred = settings.defaultActivityType ?: return@launchGuarded
            val s = _state.value
            if (s.stage != Stage.PreRun) return@launchGuarded
            if (s.activityType != "run") return@launchGuarded
            _state.value = s.copy(activityType = preferred)
        }
    }

    /// Map the universal `privacy_default` ("public" / "followers" /
    /// "private") to the wrist's boolean snapshot. Null when the bag
    /// fetch hasn't returned or returned no value — caller omits the
    /// column and the DB default (`false`) applies.
    internal fun snapshotIsPublic(): Boolean? =
        isPublicFromPrivacyDefault(universalPrivacyDefault)

    private suspend fun refreshIfExpired(s: StoredSession) {
        if (!s.isExpired()) return
        try {
            saveRenewedSession(supabase.refreshAccessToken())
        } catch (e: CancellationException) {
            // A sign-out ending the job that asked is not a spent session.
            throw e
        } catch (e: Throwable) {
            // A refused refresh grant is a spent session, never a mistyped
            // password — the runner typed nothing. `refreshFaultFor` is what
            // keeps the two endpoints' identical status codes from reaching
            // the wrist as the same sentence (decisions § 1492).
            Log.e(TAG, "token refresh failed", e)
            if (supabase.authedUserId != s.userId) return
            // Nor is it one that has since been replaced, by another renewal or
            // by the same account signing in again.
            if (supabase.currentAccessToken != s.accessToken) return
            _state.value = _state.value.copy(authFault = refreshFaultFor(e))
        }
    }

    // ----- Recording controls (delegate to the foreground service) -----

    fun start() {
        if (_state.value.stage != Stage.PreRun) return
        checkBatteryLevel()
        val runId = UUID.randomUUID().toString()
        val route = _state.value.selectedRoute
        refreshTodaysWorkout()
        val followed = _state.value.todaysWorkout?.takeIf { _state.value.followWorkout }
        val workoutJson = followed?.let { workoutDelivery?.workoutJson }
        if (workoutJson != null) startedWorkoutId = followed.planWorkoutId
        _state.value = _state.value.copy(
            stage = Stage.Running,
            elapsedMs = 0,
            distanceM = 0.0,
            paceSecPerKm = null,
            bpm = null,
            hrAvailability = HeartRateAvailability.Off,
            lapCount = 0,
            syncFault = null,
            thisRunId = runId,
            thisRunSynced = false,
            offRouteDistanceM = null,
            offRoute = false,
            routeRemainingM = null,
            raceRun = null,
            raceToStartM = null,
            workoutView = null,
            courseCue = null,
        )
        courseTimer = courseTimerFor(route, _state.value.courses, _state.value.activityType)
        RunRecordingService.start(
            context = getApplication(),
            runId = runId,
            activityType = _state.value.activityType,
            routeWaypointsJson = route?.waypointsAsJson(),
            routeId = route?.runRouteId,
            ownerUserId = sessionUserId,
            targetPaceSecPerKm = _state.value.targetPaceSecPerKm,
            preferredUnit = _state.value.preferredUnit,
            privacyDefault = universalPrivacyDefault,
            voiceFeedbackEnabled = masterVoiceEnabled(
                phoneVoice = _state.value.phoneVoiceFeedbackEnabled,
                universal = _state.value.voiceFeedbackEnabled,
            ),
            voiceFeedbackVerbosity = _state.value.voiceFeedbackVerbosity,
            workoutStepCuesEnabled = _state.value.workoutStepCuesEnabled,
            parkCourseCuesEnabled = parkCourseCuesEnabled(
                phoneVoice = _state.value.phoneParkCourseVoice,
                universal = _state.value.parkCourseCuesEnabled,
            ),
            workoutJson = workoutJson,
        )
    }

    fun setActivityType(type: String) {
        if (_state.value.stage != Stage.PreRun) return
        _state.value = _state.value.copy(activityType = type)
    }

    /// Cycle the pre-run target pace through the standard options.
    /// `null` means "no target"; the chip label renders "Pace: off".
    /// The other values were picked to cover the common marathon +
    /// half-marathon + parkrun training paces a club runner cares about
    /// — it's not a configurable list, because typing numbers on a 46mm
    /// screen is miserable. If a runner wants a custom target, they
    /// should set it on the phone once the universal-bag integration
    /// lands and ride it across devices.
    fun cycleTargetPace() {
        if (_state.value.stage != Stage.PreRun) return
        val order = listOf<Int?>(null, 240, 270, 300, 330, 360, 390, 420)
        val idx = order.indexOf(_state.value.targetPaceSecPerKm)
        val next = order[(idx + 1) % order.size]
        _state.value = _state.value.copy(targetPaceSecPerKm = next)
    }

    // ----- Routes -----

    /// Populate the initial route list from the DataStore cache so the
    /// picker has something to show during a cold-launch offline. The
    /// network refresh in `refreshRoutes` fires when the user opens
    /// the picker.
    private fun loadCachedRoutes() {
        val asked = accountEpoch.mark()
        launchGuarded {
            try {
                val cached = routeStore.current()
                if (cached.isNotEmpty() && !accountEpoch.isLate(asked)) {
                    _state.value = _state.value.copy(routes = cached)
                }
            } catch (_: Throwable) { /* empty cache is fine */ }
        }
    }

    /// Pull saved routes from Supabase and overwrite the local cache.
    /// Called when the user opens the picker; failures leave the
    /// cached list intact so the UI doesn't blank out. The wire
    /// query is starred-first (`is_starred=eq.true`, limit 30) with
    /// a recent-10 fallback for un-curated users — see
    /// `SupabaseClient.fetchRoutes`. Result is re-ordered so routes
    /// the user has tapped recently on this watch float to the top:
    /// "starred + recently-tapped-here" is a stronger signal than
    /// either dimension alone.
    fun refreshRoutes() {
        if (!authReady.value) {
            _state.value = _state.value.copy(routesUnavailable = true)
            return
        }
        _state.value = _state.value.copy(routesLoading = true)
        val asked = accountEpoch.mark()
        launchGuarded {
            try {
                val fresh = supabase.fetchRoutes()
                if (accountEpoch.isLate(asked)) return@launchGuarded
                routeStore.save(fresh)
                val recents = routeStore.recentIds.first()
                if (accountEpoch.isLate(asked)) return@launchGuarded
                _state.value = _state.value.copy(
                    routes = sortByRecency(fresh, recents),
                    routesLoading = false,
                    routesUnavailable = false,
                )
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                if (accountEpoch.isLate(asked)) return@launchGuarded
                _state.value = _state.value.copy(
                    routesLoading = false,
                    routesUnavailable = true,
                )
            }
        }
    }

    /// Stable-sort: routes whose IDs appear in `recentIds` first,
    /// in LRU order; everything else preserves its incoming
    /// (`updated_at desc`) order. Thin wrapper around the file-level
    /// [sortRoutesByRecency] so test code can exercise the math
    /// without instantiating the ViewModel.
    private fun sortByRecency(
        routes: List<SavedRoute>,
        recentIds: List<String>,
    ): List<SavedRoute> = sortRoutesByRecency(routes, recentIds)

    fun openRoutePicker() {
        _state.value = _state.value.copy(stage = Stage.RoutePicker)
        refreshRoutes()
    }

    fun closeRoutePicker() {
        if (_state.value.stage != Stage.RoutePicker) return
        _state.value = _state.value.copy(stage = Stage.PreRun)
    }

    fun selectRoute(route: SavedRoute) {
        _state.value = _state.value.copy(
            selectedRoute = route,
            stage = Stage.PreRun,
        )
        launchGuarded {
            // Bump LRU so the next picker open puts this route at
            // the top regardless of `updated_at` on the server. A course row
            // keeps the phone's order.
            try {
                if (route.courseId == null) routeStore.pushRecent(route.id)
            } catch (e: Throwable) {
                Log.w(TAG, "route LRU not updated", e)
            }
            // Eagerly download street-zoom tiles along the route
            // while we still have connectivity (paired phone, wifi).
            try {
                tileSource.prefetch(route.toLatLngs())
            } catch (e: Exception) {
                // Pre-fetch is L3 best-effort. A failure here just means
                // the running screen falls back to on-demand fetching,
                // which still works as long as connectivity holds.
                android.util.Log.w("RunViewModel", "tile prefetch failed", e)
            }
        }
    }

    fun clearSelectedRoute() {
        _state.value = _state.value.copy(
            selectedRoute = null,
            stage = Stage.PreRun,
        )
    }

    fun markLap() {
        if (_state.value.stage != Stage.Running && _state.value.stage != Stage.Paused) return
        RunRecordingService.lap(getApplication())
    }

    /// In a race, Stop before the finish is a pause, and Stop while paused is
    /// "Finish race". The gun keeps running across the pause either way —
    /// it is the server's, not the recorder's.
    fun stop() {
        val stage = _state.value.stage
        if (stage != Stage.Running && stage != Stage.Paused) return
        val race = boundRace
        val action = raceStopAction(
            paused = stage == Stage.Paused,
            raceBound = race != null,
            decided = raceStopDecision != null,
        )
        when (action) {
            RaceStopAction.PAUSE -> {
                markRaceStopped()
                RunRecordingService.pause(getApplication())
            }
            RaceStopAction.FINISH_RACE -> race?.let { finishRaceNow(it) }
            RaceStopAction.STOP -> {
                settleCourseTimer()
                RunRecordingService.stop(getApplication())
            }
        }
    }

    fun pause() {
        if (_state.value.stage != Stage.Running) return
        markRaceStopped()
        RunRecordingService.pause(getApplication())
    }

    /// Resuming takes back the Stop. If the host ended the race in between,
    /// the runner is now running on after End, which owes no result.
    ///
    /// Resuming a run held open after a line finish IS "Not finished?
    /// Resume", from whichever control: a plain resume would leave the finish
    /// filed and the window about to stop the run.
    fun resume() {
        if (_state.value.stage != Stage.Paused) return
        if (_state.value.raceRun?.undoOpen == true) {
            undoRaceFinish()
            return
        }
        raceStoppedAtMs = null
        if (raceEndedAfterStop) onRaceEndedByHost()
        RunRecordingService.resume(getApplication())
    }

    /// Called from the recording observer when the service publishes a
    /// `Finished` state. Persists the run to LocalRunStore + drains.
    private suspend fun handleFinishedRun(m: RecordingRepository.Metrics) {
        val runId = m.runId ?: return
        val trackPath = m.trackFilePath ?: return
        val durationS = (m.elapsedMs / 1000).toInt()
        // Take the race context and release it before anything can throw, so
        // the next run starts unbound whatever happens to this one's result.
        val race = boundRace?.takeIf { boundRunId == runId }
        val decision = raceStopDecision
        val stoppedAt = raceStoppedAtMs
        // A run that reached `Finished` without Stop or a finish (a recovered
        // or system-stopped run) is judged as if "Finish race" had been
        // pressed at its Stop, or now. Settled before the timer is released.
        val settled = if (race != null && decision == null) settleRaceTimer() else null
        val start = raceTimer.start
        val undoneFinishAt = raceUndoneFinishAtIso(raceUndoneAtMs, serverClock.offsetMs)
        raceUndoneAtMs = null
        raceUndoJob?.cancel()
        raceUndoJob = null
        boundRace = null
        boundRunId = null
        raceStopDecision = null
        raceStoppedAtMs = null
        raceEndedAfterStop = false
        lastRaceFixKey = Long.MIN_VALUE
        courseTimer = null
        raceTimer.endRecording()
        raceTimerRunId = null
        forgetUndoneFinish()
        val owner = runOwner(m.ownerUserId, sessionUserId)
        val raceResult = if (race != null && owner != null) {
            try {
                buildRaceResult(
                    race = race,
                    // A line finish filed at the crossing is filed again here
                    // with its run: the same timing, so the race guard treats
                    // it as no timing write at all.
                    decision = decision ?: raceFinishDecision(
                        settled = settled,
                        coveredM = m.distanceM,
                        courseDistanceM = race.course?.distanceM,
                        stoppedAtMs = stoppedAt ?: System.currentTimeMillis(),
                        lapsMet = raceLapsMet(m.distanceM),
                    ),
                    userId = owner,
                    runId = runId,
                    runStartedAtMs = m.startedAtMs,
                    elapsedS = durationS,
                    serverOffsetMs = serverClock.offsetMs,
                    start = start,
                )
            } catch (e: Throwable) {
                Log.e(TAG, "race result not built; the run is still saved", e)
                null
            }
        } else {
            null
        }
        val laps = buildFinishedLaps(m, durationS)
        // The graded claim, and there is no ungraded one to read by mistake:
        // `Metrics` carries the finished pair or nothing (decisions § 1105).
        // Null is a `Finished` transition made by something other than
        // `stopRecording`, and it claims no heart rate rather than falling
        // back to a figure nothing measured.
        val hr = m.finishedHr
        val summary = FinishedSummary(
            distanceM = m.distanceM,
            durationS = durationS,
            avgBpm = hr?.avgBpm,
            lapCount = m.laps.size,
            activityType = m.activityType,
            laps = laps,
            race = raceResult?.let {
                RaceSummary(finished = it.finisherStatus == "finished", durationS = it.durationS)
            },
            steps = m.steps,
        )
        _state.value = _state.value.copy(
            raceRun = null,
            raceToStartM = null,
            stage = Stage.PostRun,
            thisRunId = runId,
            thisRunSynced = false,
            lastRunSummary = summary,
        )
        if (raceResult != null) {
            // The runner is off the course now; the next poll would
            // re-populate a race still running, but not for this run.
            _state.value = _state.value.copy(activeRace = null)
        }
        launchGuarded {
            // Banked before anything else in this job can throw: the result
            // is the one part of a race run that cannot be rebuilt later.
            if (raceResult != null) raceOutbox.file(null, raceResult)
            store.save(
                QueuedRun(
                    id = runId,
                    startedAtIso = Instant.ofEpochMilli(m.startedAtMs).toString(),
                    durationS = durationS,
                    distanceM = m.distanceM,
                    trackFilePath = trackPath,
                    avgBpm = hr?.avgBpm,
                    hrCoverage = hr?.coverage,
                    activityType = m.activityType,
                    laps = m.laps.map { QueuedLap(it.number, it.atMs, it.distanceM) },
                    steps = m.steps,
                    // Snapshot the universal privacy default at stop time
                    // so an in-flight queued run keeps its visibility
                    // even if the user toggles the pref while the upload
                    // is pending or while the watch is offline.
                    // The default held now is the signed-in account's; another
                    // account's run takes the server's, which is not public.
                    isPublic = if (owner == sessionUserId) snapshotIsPublic() else null,
                    distanceEstimator = GpsDistanceEstimator.SPEC_ID,
                    distanceStepFilledM = m.distanceStepFilledM,
                    distanceStepOverChordM = m.distanceStepOverChordM,
                    distanceSegments = m.distanceSegments,
                    locationProvider = m.locationProvider,
                    gnssSignal = m.gnssSignal,
                    trackComplete = m.trackComplete,
                    workoutReview = m.workoutReview,
                    raceUndoneFinishAt = undoneFinishAt,
                    routeId = m.routeId,
                    ownerUserId = owner,
                )
            )
            rememberLastRun(m, runId, durationS, owner)
            // Only now is the run recorded somewhere the checkpoint is no
            // longer needed for, so only now may the checkpoint go. The
            // service used to clear it as it tore itself down, in parallel
            // with this write: a kill between the two — likeliest right
            // there, since the process has just left foreground-service
            // state — erased the queue entry and the snapshot that would
            // have rebuilt it. Clearing after the write means the worst
            // case is a checkpoint outliving a banked run, which
            // `recoveryActionFor` discards without prompting.
            //
            // Both are scoped to this run: the next one can start before this
            // job reaches them, and an unscoped clear or reset would take its
            // checkpoint and its live state with them.
            checkpoints.clearIfFor(runId)
            RecordingRepository.resetIfFinished(runId)
            drainQueue(force = true)
            // After the drain, so the run the result points at is uploaded
            // first; a result that still loses that race stays queued.
            if (raceResult != null) {
                val token = accessTokenOf(raceResult.userId)
                if (token != null) raceOutbox.replay(token, raceResult.userId)
            }
        }
    }

    /// Bank the finished run for the watch-face complication's idle state and
    /// ask the face to re-read it. Called only after the queue write, so the
    /// complication never names a run the watch failed to keep. An L4 effect:
    /// a failure here costs the complication its last-run line, never the run.
    private suspend fun rememberLastRun(
        m: RecordingRepository.Metrics,
        runId: String,
        durationS: Int,
        owner: String?,
    ) {
        // Another account's run, finished after it left, is not this one's to
        // show on the face.
        if (staysThroughSignOut(owner, sessionUserId)) return
        try {
            lastRunStore.save(
                com.runapp.watchwear.complications.LastRun(
                    runId = runId,
                    distanceM = m.distanceM,
                    durationS = durationS,
                    unit = if (m.preferredUnit == com.runapp.watchwear.recording.DistanceUnit.MI) "mi" else "km",
                    finishedAtMs = System.currentTimeMillis(),
                    planWorkoutId = m.workoutReview?.planWorkoutId,
                ),
            )
        } catch (e: Throwable) {
            Log.w(TAG, "last run not kept for the complication", e)
        }
        requestGlanceUpdates()
    }

    /// Have the watch face and the tile read again what they may show.
    private fun requestGlanceUpdates() {
        com.runapp.watchwear.complications.ActiveRunComplicationService.requestUpdate(getApplication())
        com.runapp.watchwear.tiles.ActiveRunTileService.requestUpdate(getApplication())
    }

    private suspend fun forgetLastRun(clear: suspend () -> Unit) {
        try {
            clear()
        } catch (e: Throwable) {
            Log.w(TAG, "last run not cleared from the complication", e)
        }
        requestGlanceUpdates()
    }

    /// Take the last run off the face, the tile and the summary screen once
    /// the server says it was deleted on the web or the phone (decisions
    /// § 3621). An L4 effect: an unanswered or failed read leaves the summary
    /// as it is.
    private suspend fun forgetLastRunIfDeletedElsewhere() {
        var asked: String? = null
        val forgotten = try {
            com.runapp.watchwear.complications.forgetLastRunIfDeleted(
                store = lastRunStore,
                queuedRunIds = { store.queue.first().map { it.id }.toSet() },
                runOnServer = {
                    asked = it
                    supabase.runOnServer(it)
                },
            )
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            Log.w(TAG, "last run not checked against the server's deletions", e)
            false
        }
        if (!forgotten) return
        asked?.let { _state.value = _state.value.withoutDeletedRun(it) }
        requestGlanceUpdates()
    }

    /// Asks in a job of its own, after the drain at a session restore and at
    /// the Sync chip, never on a timer. The reads sit on default timeouts, so
    /// inside the session-event collector a sign-out behind them waited on a
    /// dead network. One at a time; a sign-out ends it. [refreshFirst] is for
    /// the Sync chip: with nothing queued the drain renews no token, and an
    /// expired one had the read refused.
    private fun checkLastRunDeletedElsewhere(refreshFirst: Boolean = false) {
        lastRunCheck.launch {
            if (refreshFirst) {
                // Not under `drainMutex`: a check must not hold up a drain. The
                // client spends a refresh token once whoever else is renewing
                // (`SingleFlight`).
                sessionStore.current()?.let { refreshIfExpired(it) }
            }
            forgetLastRunIfDeletedElsewhere()
        }
    }

    fun sync() {
        launchGuarded {
            _state.value = _state.value.copy(syncing = true, syncFault = null)
            drainQueue(force = true)
            _state.value = _state.value.copy(syncing = false)
            checkLastRunDeletedElsewhere(refreshFirst = true)
        }
    }

    fun startNextRun() {
        _state.value = _state.value.copy(
            stage = Stage.PreRun,
            thisRunId = null,
            thisRunSynced = false,
            syncFault = null,
            workoutView = null,
        )
        refreshTodaysWorkout()
    }

    /// Drop the run the PostRun `×` is showing — the queue entry and the track
    /// file it points at, through the one path that orders those two.
    ///
    /// It removed the queue entry and nothing else, which left a track of
    /// several megabytes on an ultra alive until `sweepOrphanTracks` reached
    /// it — once per process, and not at all while a recording is live, so
    /// the file could outlive the run by a whole session (decisions § 1388).
    ///
    /// `thisRunId` may name a run the queue never held: an already-synced one,
    /// whose entry and file the drain dropped together when it uploaded. The
    /// snapshot lookup then finds nothing and only the no-op removal runs,
    /// which is the right answer rather than a case to special-case — there is
    /// no file left to delete.
    /// The advance is unconditional, and that is the decision. A `×` that could
    /// not remove the entry has left the run QUEUED — the safe direction for a
    /// destructive action that did not happen, since the next drain will still
    /// upload it — so holding the runner on the screen buys nothing and costs
    /// them the thing § 1107 already refused to cost them: stranding someone
    /// who wants to record now behind a corrupt file takes the next run as well
    /// as this one. What the failure does buy is a sentence, on the screen they
    /// land on rather than the one they just left.
    fun discard() {
        val id = _state.value.thisRunId
        launchGuarded {
            if (id != null) forgetLastRun { lastRunStore.clearIfFor(id) }
            val outcome = discardRun(id) { dropQueuedRun(it, store.queue.first()) }
            if (outcome is DiscardOutcome.Failed) {
                Log.e(TAG, "discard could not drop the queued run", outcome.error)
                _state.value = _state.value.copy(queueUnreadable = true)
            }
            startNextRun()
        }
    }

    // ----- Sign in / out -----

    fun signOut() {
        launchGuarded { tearDownSession() }
    }

    /// Where leaving the sign-in screen goes back to.
    ///
    /// Hardcoding PreRun was fine while PreRun was the only way in. PostRun
    /// now offers the sign-in too — it is the screen the `SyncFault.
    /// SignInRequired` banner renders on, and the one that had no way to act
    /// on it (decisions § 1545) — and sending a runner who signs in from there
    /// to PreRun throws away the summary of the run they had just finished, at
    /// the exact moment the sign-in has made it uploadable.
    private var signInReturnStage: Stage = Stage.PreRun

    /// The stage to leave the sign-in screen for.
    ///
    /// Anything that moved the stage on while the runner was typing keeps it:
    /// the return is a restore, not a claim about where they should be.
    private fun stageAfterSignIn(): Stage =
        if (_state.value.stage == Stage.SignIn) signInReturnStage else _state.value.stage

    fun openSignIn() {
        val from = _state.value.stage
        if (from != Stage.SignIn) signInReturnStage = from
        _state.value = _state.value.copy(stage = Stage.SignIn, authFault = null)
    }

    fun cancelSignIn() {
        _state.value = _state.value.copy(stage = stageAfterSignIn())
    }

    fun signInWithEmail(email: String, password: String) {
        launchGuarded {
            _state.value = _state.value.copy(
                authed = false,
                authFault = null,
                signInLoading = true,
            )
            try {
                signInWithEmailInternal(email, password)
                _state.value = _state.value.copy(
                    stage = stageAfterSignIn(),
                    signInLoading = false,
                )
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                Log.e(TAG, "sign-in failed", e)
                _state.value = _state.value.copy(
                    authFault = signInFaultFor(e),
                    signInLoading = false,
                )
            }
        }
    }

    private suspend fun signInWithEmailInternal(email: String, password: String) {
        val result = supabase.signIn(email, password)
        val (baseUrl, anonKey) = supabase.environment
        val stored = StoredSession(
            accessToken = result.accessToken,
            refreshToken = result.refreshToken,
            userId = result.userId,
            baseUrl = baseUrl,
            anonKey = anonKey,
            expiresAtMs = result.expiresAtMs,
        )
        adoptSession(stored)
        drainQueue(force = true)
    }

    // ----- Queue drain -----

    /// Wait briefly for the auth bootstrap to land before bailing out
    /// with "not authenticated". Eliminates the race where a fresh
    /// activity launch fires `drainQueue` (e.g. via a network-available
    /// callback) before the cached session has been restored.
    private suspend fun awaitAuth(): Boolean {
        if (authReady.value) return true
        return withTimeoutOrNull(AUTH_WAIT_MS) {
            authReady.first { it }
        } != null
    }

    private suspend fun drainQueue(force: Boolean = false) {
        // Outside the lock: a 3 s wait for a session that may never arrive
        // must not make a runner's manual Sync chip queue behind it.
        if (!awaitAuth()) return
        drains.run { drainMutex.withLock { drainQueueLocked(force) } }
    }

    /// Ends every drain, running or waiting, and returns the run whose upload
    /// that cut off. The requests stop with it, so the lock is free at once.
    private fun endDrains(): String? {
        val cutOff = uploadingRunId
        uploadingRunId = null
        drains.end()
        return cutOff
    }

    private suspend fun drainQueueLocked(force: Boolean) {
        reconcileTrackStorage()
        if (!force && drainBackoff.isInBackoff()) {
            // Auto-trigger (network-flap, auth-bootstrap) inside the backoff
            // window — don't hammer the backend. User-initiated drains pass
            // force=true so a manual Sync chip always fires.
            return
        }
        // Not while a direct sign-in's account is held by the client and not yet
        // adopted: runs that name no account are still the old one's.
        val uid = sessionUserId?.takeIf { it == supabase.authedUserId } ?: return
        // An unreadable queue is not an empty one, and the three things this
        // could do are not equivalent. DataStore reports a corrupt or
        // unreadable file by FAILING the read, so treating the failure as an
        // empty list drains nothing, arms no backoff and clears the error
        // banner — the runner is told their runs are synced by the same code
        // path that could not open the file holding them. Letting it throw is
        // worse still: this runs under `drainMutex` inside a coroutine, and
        // before `launchGuarded` it ended the process the recording service
        // was in. So it is reported, and it arms backoff because the condition
        // persists — every network flap would otherwise retry a read that
        // cannot succeed — while a `force` drain (the Sync chip, a fresh
        // sign-in) still gets through, which is the one thing that makes a
        // retry after a reboot possible.
        val queued = try {
            store.queue.first()
        } catch (e: Throwable) {
            if (e is CancellationException) throw e
            Log.e(TAG, "run queue unreadable — drain skipped", e)
            drainBackoff.onFailure()
            // The same flag the stream raises. Two readers of one file, so
            // whichever read last decides whether the count on screen still
            // stands — otherwise tapping the retry chip could fix the drain
            // and leave the chip claiming the queue is still unreadable, or
            // the reverse.
            _state.value = _state.value.copy(
                queueUnreadable = true,
                syncFault = SyncFault.QueueUnreadable,
            )
            return
        }
        val wasUnreadable = _state.value.queueUnreadable
        _state.value = _state.value.copy(queueUnreadable = false)
        onQueueBecameReadable(wasUnreadable)
        val snapshot = runsUploadableBy(uid, queued)
        // The loop body itself is in the pure `drainQueueLoop` helper
        // so the per-error-class semantics, refresh-then-retry shape,
        // and transient-vs-permanent split can be unit-tested in
        // isolation (see DrainQueueLoopTest.kt). This wrapper handles
        // the side-channel concerns the loop is intentionally
        // unaware of: auth-await, backoff window, persisting the
        // refreshed session, and posting the UI banner.
        val result = drainQueueLoop(
            snapshot = snapshot,
            push = { run ->
                uploadingRunId = run.id
                pushRun(run, uid)
                uploadingRunId = null
            },
            // Deliberately NOT wrapped: the loop catches, and catching here
            // instead discarded the only account of why the session could not
            // be renewed. A spent refresh token and a socket that died between
            // the 401 and the refresh both arrived as a bare `false`, and the
            // one diagnostic a wrist ever produces was the one thing thrown
            // away.
            refresh = {
                saveRenewedSession(supabase.refreshAccessToken())
                true
            },
            onSuccessfulDrain = OnSuccessfulDrain { id -> dropQueuedRun(id, snapshot) },
            // Every failure the pass meets, with its throwable, because this is
            // the only place the raw text survives now that the wrist states a
            // catalogued fault instead (decisions § 1490). Reported per failure
            // rather than once at the end: a pass that refuses four runs and
            // then drains a fifth clears the banner and still has four things a
            // bug report needs.
            //
            // A required parameter rather than a list on the result the caller
            // reads back, because nothing held the caller to reading it: the
            // whole diagnostic could be dropped and every test still passed.
            report = DrainFailureReport { failure ->
                Log.e(TAG, "drain failed for ${failure.runId} (${failure.fault})", failure.error)
            },
        )
        uploadingRunId = null
        if (result.anyTransientFailure) {
            drainBackoff.onFailure()
        } else {
            drainBackoff.onSuccess()
        }
        // `syncFault` keeps its clear-on-success semantics — a trailing
        // success clearing the banner is a stated decision, pinned twice in
        // `DrainQueueLoopTest`, and this does not reverse it. The permanent
        // rejections ride a separate field precisely because they must
        // survive that clear: the banner is about this pass, a refused entry
        // is about the queue (decisions § 1347).
        _state.value = _state.value.copy(
            syncFault = result.lastFault,
            syncBlockedBy = result.blockedBy,
            rejectedRunIds = rejectedAfterPass(
                previouslyRejected = _state.value.rejectedRunIds,
                queuedIdsBeforePass = snapshot.map { it.id },
                result = result,
            ),
        )
    }

    /// Drop the queue entries the server has permanently refused, and their
    /// tracks with them.
    ///
    /// The only exit from a stuck entry. `drainQueue` cannot clear it — the
    /// server refuses it on every pass — and the PostRun `discard` acts on
    /// `thisRunId`, the run the runner just finished, so it stops being
    /// reachable the moment they leave that screen. Guarded by the estate's
    /// two-press confirm at the call site (decisions § 1347).
    ///
    /// Scoped to the ids the last drain pass judged rather than to the queue
    /// as it stands: a run saved between the pass and the tap has never been
    /// tried, and clearing "everything queued" would destroy it unasked.
    ///
    /// Entry first, file second — the same ordering the drain uses, so a
    /// process death between the two leaves a stranded file for
    /// `sweepOrphanTracks` rather than an entry pointing at a payload that is
    /// gone.
    fun discardRejectedRuns() {
        val ids = _state.value.rejectedRunIds
        if (ids.isEmpty()) return
        launchGuarded {
            val snapshot = try {
                store.queue.first()
            } catch (e: Throwable) {
                // Same surface the drain raises for the same fault, so the two
                // readers of one file cannot leave the screen claiming
                // different things about it.
                Log.e(TAG, "run queue unreadable — discard skipped", e)
                _state.value = _state.value.copy(
                    queueUnreadable = true,
                    syncFault = SyncFault.QueueUnreadable,
                )
                return@launchGuarded
            }
            for (id in ids) {
                dropQueuedRun(id, snapshot)
            }
            _state.value = _state.value.copy(
                rejectedRunIds = emptySet(),
                syncFault = null,
            )
        }
    }

    /// Drop one queue entry and the track file it points at, in that order.
    ///
    /// Queue entry first, file second. The reverse order lets a process death
    /// between the two leave an entry pointing at a payload that is gone,
    /// which the next drain would then re-post with a null `track_url` —
    /// clobbering the track it had in fact already uploaded. This way the only
    /// crash residue is a stranded file, swept by `reconcileTrackStorage`.
    ///
    /// One home for that ordering because both callers need it and neither is
    /// the obvious owner: the drain drops a run it has just uploaded, the
    /// rejected-queue discard drops one that never will. It was two
    /// byte-identical copies until § 1347 added the second caller.
    ///
    /// `snapshot` is the queue as the caller read it — the path is looked up
    /// there rather than re-read, so a concurrent write cannot make the delete
    /// miss the file the entry named.
    ///
    /// Finished even when the drain is ended meanwhile: an uploaded run whose
    /// entry stayed would be uploaded again.
    private suspend fun dropQueuedRun(id: String, snapshot: List<QueuedRun>): Unit = withContext(NonCancellable) {
        store.remove(id)
        val run = snapshot.firstOrNull { it.id == id }
        if (run != null) {
            withContext(Dispatchers.IO) {
                // The queue entry is removed first, so a failed delete costs
                // bytes rather than correctness and has nothing left to point
                // at. `sweepOrphanTracks` reclaims it on the next pass.
                runCatching { File(run.trackFilePath).delete() }
            }
        }
    }

    private suspend fun pushRun(run: QueuedRun, uid: String) {
        // A queued run whose payload is gone is uploaded without one rather
        // than left in the queue promising a sync that can never happen. The
        // file is only ever deleted after the entry is removed, so a missing
        // file means the track was never uploaded — posting a null
        // `track_url` cannot erase one already in Storage.
        val trackFile = withContext(Dispatchers.IO) {
            File(run.trackFilePath).takeIf { it.exists() }
        }
        val metadata: JsonObject = buildRunMetadata(
            activityType = run.activityType,
            avgBpm = run.avgBpm,
            hrCoverage = run.hrCoverage,
            steps = run.steps,
            laps = run.laps,
            lastModifiedAtIso = Instant.now().toString(),
            distanceEstimator = run.distanceEstimator,
            distanceStepFilledM = run.distanceStepFilledM,
            distanceStepOverChordM = run.distanceStepOverChordM,
            distanceSegments = run.distanceSegments,
            locationProvider = run.locationProvider,
            gnssSignal = run.gnssSignal,
            trackComplete = run.trackComplete && trackFile != null,
            workout = run.workoutReview,
            raceUndoneFinishAt = run.raceUndoneFinishAt,
        )
        // A direct sign-in changes the client's account before its session is
        // adopted and this drain is ended. Nothing suspends between here and
        // `saveRun` reading the credentials.
        if (supabase.authedUserId != uid) throw CancellationException("the account changed during the drain")
        supabase.saveRun(
            runId = run.id,
            startedAtIso = run.startedAtIso,
            durationS = run.durationS,
            distanceM = run.distanceM,
            trackFile = trackFile,
            metadata = metadata,
            isPublic = run.isPublic,
            routeId = run.routeId,
        )
        if (trackFile != null) attestUploadedRun(run.id, trackFile)
    }

    /// Hands a run whose track this push uploaded to [runAttestor]. The hash
    /// is taken now, while the file the upload read is still on disk (the
    /// drain deletes it once the queue entry is gone); the token request and
    /// the POST run off the drain, so a slow Play Integrity call never holds
    /// the queue.
    private suspend fun attestUploadedRun(runId: String, trackFile: File) {
        val attestor = runAttestor ?: return
        val trackSha = try {
            withContext(Dispatchers.IO) { sha256HexOfFile(trackFile) }
        } catch (e: java.io.IOException) {
            Log.w(TAG, "run $runId not attested: track not hashed", e)
            return
        }
        launchGuarded { attestor.attest(runId, trackSha) }
    }

    /// Bring the track directory and the upload queue back into agreement.
    /// Runs once per process, under `drainMutex` so no upload can observe a
    /// half-migrated queue.
    private suspend fun reconcileTrackStorage() {
        if (trackStorageReconciled) return
        trackStorageReconciled = true
        val app = getApplication<Application>()
        val durableDir = TrackStorage.durableDir(app)
        val queued = try {
            store.migrateTrackFiles(TrackStorage.legacyCacheDir(app), durableDir)
        } catch (e: CancellationException) {
            trackStorageReconciled = false
            throw e
        } catch (_: Throwable) {
            // A failed migration must not block the drain — the entries that
            // did move are already persisted, the rest retry next launch.
            return
        }
        // Sweeping while a recording is live would race the open writer, whose
        // file is not in the queue yet — leave it to a later launch.
        if (RecordingRepository.metrics.value.stage != RecordingRepository.Stage.Idle) return
        val keep = buildSet {
            queued.forEach { add(it.trackFilePath) }
            // The crash checkpoint's track is the payload a pending recovery
            // rebuilds the run from; it is not queued until the runner
            // accepts the prompt.
            checkpoints.all().forEach { add(it.trackFilePath) }
            RecordingRepository.metrics.value.trackFilePath?.let { add(it) }
        }
        withContext(Dispatchers.IO) {
            sweepOrphanTracks(durableDir, keep, System.currentTimeMillis())
        }
    }

    /// Turn the service's raw lap list (cumulative marks) into split-per-lap
    /// rows suitable for the post-run table. The final "bonus" row is the
    /// partial between the last lap mark and the stop — only included when
    /// it's non-trivial (≥ 1s and ≥ 1m).
    private fun buildFinishedLaps(
        m: RecordingRepository.Metrics,
        totalDurationS: Int,
    ): List<FinishedLap> = buildFinishedLapsList(
        laps = m.laps,
        totalDistanceM = m.distanceM,
        totalDurationS = totalDurationS,
    )

    companion object {
        private const val AUTH_WAIT_MS = 3_000L
        private const val TAG = "RunViewModel"
    }

    class Factory(private val application: Application) : ViewModelProvider.Factory {
        @Suppress("UNCHECKED_CAST")
        override fun <T : ViewModel> create(modelClass: Class<T>): T =
            RunViewModel(application) as T
    }
}
