package com.runapp.watchwear

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/// The deleted-run check runs as its own job: never two at once, and a
/// sign-out ends it without waiting for its reads (decisions § 3649).
class OneAtATimeTest {

    private fun withScope(block: suspend (CoroutineScope) -> Unit) = runBlocking {
        val scope = CoroutineScope(Dispatchers.Default + SupervisorJob())
        try {
            withTimeout(5_000) { block(scope) }
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `a second launch while the first is running is dropped`() {
        withScope { scope ->
            var starts = 0
            val one = OneAtATime { block ->
                starts++
                scope.launch(block = block)
            }
            val started = CompletableDeferred<Unit>()
            val release = CompletableDeferred<Unit>()
            val done = CompletableDeferred<Unit>()
            one.launch {
                started.complete(Unit)
                release.await()
                done.complete(Unit)
            }
            started.await()
            one.launch { }
            assertEquals("the second was never started", 1, starts)
            release.complete(Unit)
            done.await()
        }
    }

    @Test
    fun `a launch after the first has ended runs`() {
        withScope { scope ->
            val one = OneAtATime { block -> scope.launch(block = block) }
            val first = CompletableDeferred<Unit>()
            one.launch { first.complete(Unit) }
            first.await()
            val second = CompletableDeferred<Unit>()
            // The job may still be finishing after its last line.
            while (!second.isCompleted) {
                one.launch { second.complete(Unit) }
                kotlinx.coroutines.yield()
            }
            second.await()
        }
    }

    @Test
    fun `cancel ends a stalled block, and the next launch starts afresh`() {
        withScope { scope ->
            val one = OneAtATime { block -> scope.launch(block = block) }
            val started = CompletableDeferred<Unit>()
            val never = CompletableDeferred<Unit>()
            val ended = CompletableDeferred<Throwable?>()
            one.launch {
                try {
                    started.complete(Unit)
                    never.await()
                    ended.complete(null)
                } catch (e: CancellationException) {
                    ended.complete(e)
                    throw e
                }
            }
            started.await()
            one.cancel()
            val next = CompletableDeferred<Unit>()
            one.launch { next.complete(Unit) }
            next.await()
            assertTrue("the stalled block was cancelled", ended.await() is CancellationException)
        }
    }

    @Test
    fun `cancel with nothing running does nothing`() {
        withScope { scope ->
            val one = OneAtATime { block -> scope.launch(block = block) }
            one.cancel()
            val ran = CompletableDeferred<Unit>()
            one.launch { ran.complete(Unit) }
            ran.await()
        }
    }
}
