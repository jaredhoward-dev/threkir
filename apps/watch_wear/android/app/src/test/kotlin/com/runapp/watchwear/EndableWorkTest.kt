package com.runapp.watchwear

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/// The shape `RunViewModel.drainQueue` runs in: a sign-out ends the drain that
/// holds the lock and every one waiting for it, and not the jobs that asked
/// (decisions § 3759).
class EndableWorkTest {

    @Test fun `end stops the holder and the waiters, and their callers go on`() = runBlocking {
        withTimeout(5_000) {
            val work = EndableWork()
            val lock = Mutex()
            val holding = CompletableDeferred<Unit>()
            var waiterRan = false
            var callersOn = 0

            val holder = launch {
                work.run {
                    lock.withLock {
                        holding.complete(Unit)
                        awaitCancellation()
                    }
                }
                callersOn++
            }
            holding.await()
            val waiting = CompletableDeferred<Unit>()
            val waiter = launch {
                work.run {
                    waiting.complete(Unit)
                    lock.withLock { waiterRan = true }
                }
                callersOn++
            }
            waiting.await()

            work.end()
            holder.join()
            waiter.join()
            assertEquals(2, callersOn)
            assertFalse(waiterRan)

            var nextRan = false
            work.run { lock.withLock { nextRan = true } }
            assertTrue("the lock is free for the next account", nextRan)
        }
    }

    @Test fun `a failure reaches the caller as itself`() = runBlocking {
        val failed = runCatching { EndableWork().run { throw IllegalArgumentException("boom") } }
        assertTrue(failed.exceptionOrNull() is IllegalArgumentException)
    }

    @Test fun `a cancelled caller takes its block with it`() = runBlocking {
        withTimeout(5_000) {
            val work = EndableWork()
            val started = CompletableDeferred<Unit>()
            val ended = CompletableDeferred<Unit>()
            val caller = launch {
                work.run {
                    try {
                        started.complete(Unit)
                        awaitCancellation()
                    } finally {
                        ended.complete(Unit)
                    }
                }
            }
            started.await()
            caller.cancel()
            ended.await()
        }
    }
}
