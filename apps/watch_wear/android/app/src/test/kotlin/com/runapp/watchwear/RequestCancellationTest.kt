package com.runapp.watchwear

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.Call
import okhttp3.Interceptor
import okhttp3.MediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody
import okio.Buffer
import okio.BufferedSource
import okio.ForwardingSource
import okio.buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/// A request ends with the coroutine that asked for it (decisions § 3759). The
/// server here never answers until the test lets it, as on a network that died.
class RequestCancellationTest {

    @get:Rule
    val folder = TemporaryFolder()

    private val asked = CompletableDeferred<Call>()
    private val answer = CountDownLatch(1)
    private val bodyClosed = CountDownLatch(1)

    private val http = OkHttpClient.Builder()
        .addInterceptor(
            Interceptor { chain ->
                asked.complete(chain.call())
                answer.await(10, TimeUnit.SECONDS)
                Response.Builder()
                    .request(chain.request())
                    .protocol(Protocol.HTTP_1_1)
                    .code(200)
                    .message("OK")
                    .body(trackedBody())
                    .build()
            },
        )
        .build()

    private fun trackedBody(): ResponseBody {
        val tracked = object : ForwardingSource(Buffer().writeUtf8("[]")) {
            override fun close() {
                super.close()
                bodyClosed.countDown()
            }
        }.buffer()
        return object : ResponseBody() {
            override fun contentType(): MediaType? = null
            override fun contentLength(): Long = -1L
            override fun source(): BufferedSource = tracked
        }
    }

    private fun client() = SupabaseClient("http://localhost", "anon", http).apply {
        applyCredentials(
            accessToken = "access",
            refreshToken = "refresh",
            userId = "user-a",
            baseUrl = "http://localhost",
            anonKey = "anon",
        )
    }

    /// Starts [request], cancels it while it waits for the server, and returns
    /// how it ended.
    private fun cancelledMidRequest(request: suspend (SupabaseClient) -> Any?): Throwable? = runBlocking {
        var ended: Throwable? = null
        val job = async(Dispatchers.Default) {
            try {
                request(client())
            } catch (e: Throwable) {
                ended = e
                throw e
            }
        }
        try {
            val call = withTimeout(5_000) { asked.await() }
            withTimeout(5_000) { job.cancelAndJoin() }
            assertTrue("the call itself is cancelled, not only forgotten", call.isCanceled())
        } finally {
            answer.countDown()
        }
        ended
    }

    @Test fun `a cancelled request ends at once, and a late answer is closed`() {
        val ended = cancelledMidRequest { it.runOnServer("run-1") }
        assertTrue("got $ended", ended is CancellationException)
        assertTrue("the body is not leaked", bodyClosed.await(5, TimeUnit.SECONDS))
    }

    @Test fun `a cancelled settings read is not an empty answer`() {
        val ended = cancelledMidRequest { it.fetchUniversalSettings() }
        assertTrue("got $ended", ended is CancellationException)
    }

    @Test fun `a cancelled routes read is not an empty answer`() {
        val ended = cancelledMidRequest { it.fetchRoutes() }
        assertTrue("got $ended", ended is CancellationException)
    }

    @Test fun `a cancelled upload keeps the track and leaves no copy of it`() {
        val track = folder.newFile("run-1.json").apply { writeText("[]") }
        val ended = cancelledMidRequest {
            it.saveRun(
                runId = "run-1",
                startedAtIso = "2026-01-01T00:00:00Z",
                durationS = 60,
                distanceM = 100.0,
                trackFile = track,
                metadata = null,
            )
        }
        assertTrue("got $ended", ended is CancellationException)
        assertEquals(listOf("run-1.json"), folder.root.list()?.toList())
    }

    private fun raceClient() = RaceSessionClient("http://localhost", "anon", http)

    @Test fun `a cancelled race read ends at once`() {
        val ended = cancelledMidRequest { raceClient().fetchActive("access", "user-a") }
        assertTrue("got $ended", ended is CancellationException)
    }

    @Test fun `a cancelled race ping ends at once`() {
        val ended = cancelledMidRequest {
            raceClient().pushPing(
                accessToken = "access",
                eventId = "event-1",
                instanceStart = "2026-01-01T00:00:00+00:00",
                userId = "user-a",
                lat = 1.0,
                lng = 1.0,
                distanceM = 10.0,
                elapsedS = 5,
                bpm = null,
            )
        }
        assertTrue("got $ended", ended is CancellationException)
    }

    @Test fun `a cancelled clock sample ends at once`() {
        val ended = cancelledMidRequest { raceClient().sampleServerNow("access") }
        assertTrue("got $ended", ended is CancellationException)
    }

    @Test fun `an answered request returns its body and closes it`() = runBlocking {
        answer.countDown()
        assertEquals(emptyList<SavedRoute>(), client().fetchRoutes())
        assertTrue(bodyClosed.await(5, TimeUnit.SECONDS))
    }
}
