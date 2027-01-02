package com.runapp.watchwear

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/// A sign-out does not wait for a token refresh, so the answer can arrive
/// for an account that has left (decisions § 3649).
class RefreshAfterSignOutTest {

    private val body = """{"access_token":"new-access","refresh_token":"new-refresh","expires_in":3600}"""

    /// A client signed in as `user-a` whose refresh is answered after [meanwhile].
    private fun signedInClient(meanwhile: (SupabaseClient) -> Unit): SupabaseClient {
        lateinit var client: SupabaseClient
        val http = OkHttpClient.Builder()
            .addInterceptor(
                Interceptor { chain ->
                    meanwhile(client)
                    Response.Builder()
                        .request(chain.request())
                        .protocol(Protocol.HTTP_1_1)
                        .code(200)
                        .message("OK")
                        .body(body.toResponseBody())
                        .build()
                },
            )
            .build()
        client = SupabaseClient(baseUrl = "http://localhost", anonKey = "anon", http = http)
        client.signedInAs("user-a")
        return client
    }

    private fun SupabaseClient.signedInAs(userId: String) = applyCredentials(
        accessToken = "access-$userId",
        refreshToken = "refresh-$userId",
        userId = userId,
        baseUrl = "http://localhost",
        anonKey = "anon",
    )

    @Test
    fun `a refresh answered while signed in is taken`() = runBlocking {
        val client = signedInClient {}
        assertEquals("new-access", client.refreshAccessToken().accessToken)
        assertEquals("new-access", client.currentAccessToken)
    }

    @Test
    fun `one answered after a sign-out leaves the client signed out`() = runBlocking {
        val client = signedInClient { it.clearCredentials() }
        assertTrue(runCatching { client.refreshAccessToken() }.isFailure)
        assertNull(client.currentAccessToken)
    }

    @Test
    fun `one answered after another account signed in leaves that account its own token`() = runBlocking {
        val client = signedInClient { it.signedInAs("user-b") }
        assertTrue(runCatching { client.refreshAccessToken() }.isFailure)
        assertEquals("access-user-b", client.currentAccessToken)
    }

    @Test
    fun `one answered after the same account signed in again leaves the new session its token`() = runBlocking {
        val client = signedInClient {
            it.clearCredentials()
            it.signedInAs("user-a")
        }
        assertTrue(runCatching { client.refreshAccessToken() }.isFailure)
        assertEquals("access-user-a", client.currentAccessToken)
    }

    @Test
    fun `the next account's renewal does not join the one still in flight`() = runBlocking {
        val firstAsked = CompletableDeferred<Unit>()
        val release = CountDownLatch(1)
        val requests = AtomicInteger()
        val client = signedInClient {
            if (requests.incrementAndGet() == 1) {
                firstAsked.complete(Unit)
                release.await(10, TimeUnit.SECONDS)
            }
        }
        val left = async(Dispatchers.Default) { runCatching { client.refreshAccessToken() } }
        try {
            withTimeout(5_000) {
                firstAsked.await()
                client.clearCredentials()
                client.signedInAs("user-b")
                assertEquals("new-access", client.refreshAccessToken().accessToken)
            }
        } finally {
            release.countDown()
        }
        assertTrue("the first account's renewal is not answered", left.await().isFailure)
        assertEquals(2, requests.get())
        assertEquals("new-access", client.currentAccessToken)
    }
}
