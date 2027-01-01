package com.runapp.watchwear.complications

import com.runapp.watchwear.RunOnServer

/// Drop the last-run entry when the server says that run was deleted on
/// another device (decisions § 3621). True when it dropped it.
///
/// A run still in the upload queue is not asked about until its upload has
/// been tried: the server's answer about it can still change. Anything but
/// [RunOnServer.Deleted] leaves the entry alone, and so does a throw from
/// either read, which the caller catches.
internal suspend fun forgetLastRunIfDeleted(
    store: LastRunStore,
    queuedRunIds: suspend () -> Set<String>,
    runOnServer: suspend (runId: String) -> RunOnServer,
): Boolean {
    val runId = store.current()?.runId ?: return false
    if (runId in queuedRunIds()) return false
    if (runOnServer(runId) != RunOnServer.Deleted) return false
    store.clearIfFor(runId)
    return true
}
