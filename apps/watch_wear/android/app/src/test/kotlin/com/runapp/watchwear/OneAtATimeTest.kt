package com.runapp.watchwear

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
/// sign-out ends it without waiting for its reads (decisions § 3648).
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
            val one = OneAtATime { block -> scope.launch(block = block) }
            val started = CompletableDeferred<Unit>()
            val release = CompletableDeferred<Unit>()
            val done = CompletableDeferred<Unit>()
            var second = false
            one.launch {
                started.complete(Unit)
                release.await()
                done.complete(Unit)
            }
            started.await()
            one.launch { second = true }
            release.complete(Unit)
            done.await()
            assertTrue("the first ran to its end", done.isCompleted)
            assertEquals(false, second)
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
            var finished = false
            one.launch {
                started.complete(Unit)
                never.await()
                finished = true
            }
            started.await()
            one.cancel()
            val next = CompletableDeferred<Unit>()
            one.launch { next.complete(Unit) }
            next.await()
            assertEquals(false, finished)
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
