package com.runapp.watchwear

/// The state once the server says [runId] was deleted on another device
/// (decisions § 3649). The summary of that run goes; the stage does not move,
/// so a runner on the summary screen stays there with the way on to the next
/// run, and one who comes back to it from the sign-in screen is not shown a
/// run that no longer exists. Any other run's summary is left alone.
internal fun UiState.withoutDeletedRun(runId: String): UiState =
    if (thisRunId == runId) copy(lastRunSummary = null) else this
