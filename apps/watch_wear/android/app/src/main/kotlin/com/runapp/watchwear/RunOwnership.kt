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
