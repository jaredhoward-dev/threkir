package com.runapp.watchwear

import com.runapp.watchwear.recording.Checkpoint

/// The account a run is saved for: the one signed in when it started, even if
/// another has signed in since. A run started signed out, or a checkpoint from
/// a build that named no account, takes the one signed in now, if any
/// (decisions § 3759).
internal fun runOwner(startedUnder: String?, signedInNow: String?): String? = startedUnder ?: signedInNow

/// The account that is leaving: the one whose session is applied, or the stored
/// one when it is replaced or signed out before it was restored.
internal fun leavingAccount(applied: String?, stored: String?): String? = applied ?: stored

/// When another account replaces [leavingUserId], what names no account until
/// then is the leaving one's, since it was the one that would have uploaded it.
internal fun queueAfterClaim(raw: String?, leavingUserId: String): String =
    encodeQueue(decodeQueue(raw).map { if (it.ownerUserId == null) it.copy(ownerUserId = leavingUserId) else it })

internal fun Checkpoint.claimedFor(leavingUserId: String): Checkpoint =
    if (ownerUserId == null) copy(ownerUserId = leavingUserId) else this

/// Whether this crashed run is some account's other than [userId]. One that
/// names no account is anybody's, as a queued run is ([runsUploadableBy]).
internal fun Checkpoint.owedToAnother(userId: String?): Boolean = ownerUserId != null && ownerUserId != userId

/// What to do with a crashed run found while [userId] is the watch's account.
internal enum class CrashedRunFate {
    /// Show the recovery prompt: it is this account's, or nobody's.
    Offer,

    /// Queue it for its own account without asking: this one may neither see
    /// it nor discard it.
    Queue,

    /// It is being recorded now, or its owner is unknown to a signed-out watch.
    Leave,
}

internal fun crashedRunFate(cp: Checkpoint, userId: String?, liveRunId: String?): CrashedRunFate = when {
    cp.runId == liveRunId -> CrashedRunFate.Leave
    !cp.owedToAnother(userId) -> CrashedRunFate.Offer
    userId == null -> CrashedRunFate.Leave
    else -> CrashedRunFate.Queue
}

/// Tells an answer that was asked for under one account and arrives under the
/// next. Counted rather than compared by user id, so an answer also goes when
/// its account has signed out and in again. Main thread only.
internal class AccountEpoch {
    private var epoch = 0

    fun accountChanged() {
        epoch++
    }

    fun mark(): Int = epoch

    fun isLate(mark: Int): Boolean = mark != epoch

    /// What [read] answers, or null once the account it was asked for has gone.
    suspend fun <T : Any> answer(read: suspend () -> T?): T? {
        val asked = mark()
        return read().takeUnless { isLate(asked) }
    }
}

/// Whether something the phone sent, or the watch kept, is [account]'s to see.
/// A value that names no account is nobody's: it is fetched again, never
/// guessed at.
internal fun ownedBy(ownerUserId: String?, account: String?): Boolean =
    ownerUserId != null && ownerUserId == account

/// Whether a kept value outlives the sign-out of [leavingUserId]: only one that
/// names another account.
internal fun staysThroughSignOut(ownerUserId: String?, leavingUserId: String?): Boolean =
    ownerUserId != null && ownerUserId != leavingUserId

/// The screen once another account has replaced the one it was showing. A run
/// being recorded stays on it, with its route.
internal fun UiState.forNextAccount(): UiState {
    val recording = stage == Stage.Running || stage == Stage.Paused
    val fresh = UiState()
    return copy(
        stage = if (recording || stage == Stage.SignIn) stage else Stage.PreRun,
        thisRunId = if (recording) thisRunId else null,
        lastRunSummary = null,
        selectedRoute = if (recording) selectedRoute else null,
        routes = emptyList(),
        routesLoading = false,
        activeRace = null,
        pendingRecovery = null,
        rejectedRunIds = emptySet(),
        syncFault = null,
        syncBlockedBy = null,
        hrZoneCutoffs = null,
        bodyWeightKg = null,
        showCalories = fresh.showCalories,
        voiceFeedbackEnabled = fresh.voiceFeedbackEnabled,
        voiceFeedbackVerbosity = fresh.voiceFeedbackVerbosity,
        workoutStepCuesEnabled = fresh.workoutStepCuesEnabled,
        parkCourseCuesEnabled = fresh.parkCourseCuesEnabled,
        phoneParkCourseVoice = null,
        phoneVoiceFeedbackEnabled = null,
        todaysWorkout = null,
        followWorkout = fresh.followWorkout,
        courses = emptyList(),
        targetPaceSecPerKm = if (recording) targetPaceSecPerKm else null,
        activityType = if (recording) activityType else fresh.activityType,
        preferredUnit = if (recording) preferredUnit else fresh.preferredUnit,
    )
}
