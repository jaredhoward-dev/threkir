package com.runapp.watchwear

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

/// Runs blocks that [end] can stop without stopping their callers. A drain is
/// awaited by jobs that outlive it, such as the connectivity collector, so a
/// sign-out must not cancel those. [run] returns normally for a block that was
/// ended and throws what a failed block threw. Not thread-safe: every caller is
/// on the view model's main dispatcher.
internal class EndableWork {
    private val running = mutableSetOf<Job>()

    suspend fun run(block: suspend CoroutineScope.() -> Unit) {
        coroutineScope {
            // Lazy, so it is registered before its first line runs.
            val job = launch(start = CoroutineStart.LAZY, block = block)
            running += job
            try {
                job.join()
            } finally {
                running -= job
            }
        }
    }

    fun end() {
        running.toList().forEach { it.cancel() }
    }
}
