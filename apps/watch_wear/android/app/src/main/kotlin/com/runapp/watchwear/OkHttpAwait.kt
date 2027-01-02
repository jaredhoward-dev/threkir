package com.runapp.watchwear

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asExecutor
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Response

/// Makes the call on the IO dispatcher and hands the response to [read],
/// closing it whatever happens. Cancelling the coroutine cancels the call and
/// returns at once, without waiting for the blocked thread; an answer that
/// still arrives is closed and dropped.
///
/// The blocking `execute()` rather than `enqueue()`: OkHttp rethrows anything
/// but an `IOException` on its own thread, which ends the process the
/// recording service is in.
internal suspend fun <T> Call.await(read: (Response) -> T): T = awaitBlocking { it.execute().use(read) }

/// [await] for a block that makes the blocking call itself, on the IO thread it
/// is handed: a clock sample times the call, not the wait for a thread.
internal suspend fun <T> Call.awaitBlocking(block: (Call) -> T): T {
    val call = this
    return suspendCancellableCoroutine { cont ->
        cont.invokeOnCancellation { call.cancel() }
        Dispatchers.IO.asExecutor().execute {
            cont.resumeWith(runCatching { block(call) })
        }
    }
}
