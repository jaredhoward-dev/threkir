package com.runapp.watchwear

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job

/// Starts a block through [start] unless the one it started before is still
/// running, in which case the new one is dropped. [cancel] ends the running
/// one, and the next [launch] starts afresh. Not thread-safe: every caller is
/// on the view model's main dispatcher.
internal class OneAtATime(
    private val start: (suspend CoroutineScope.() -> Unit) -> Job,
) {
    private var job: Job? = null

    fun launch(block: suspend CoroutineScope.() -> Unit) {
        if (job?.isActive == true) return
        job = start(block)
    }

    fun cancel() {
        job?.cancel()
    }
}
