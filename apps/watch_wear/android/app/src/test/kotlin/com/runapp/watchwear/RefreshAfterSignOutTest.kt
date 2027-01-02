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
import java.util.Base64
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/// A sign-out does not wait for a token refresh, so the answer can arrive
/// for an account that has left (decisions § 3649).
class RefreshAfterSignOutTest {

    private var renewedAccess = "new-access"
    private val body get() = """{"access_token":"$renewedAccess","refresh_token":"new-refresh","expires_in":3600}"""

    private fun tokenIssuedAt(iat: Long): String {
        val payload = """{"iat":$iat,"exp":${iat + 3600}}"""
        return "h." + Base64.getUrlEncoder().withoutPadding().encodeToString(payload.toByteArray()) + ".s"
    }

    private fun SupabaseClient.pushed(access: String) = applyCredentials(
        accessToken = access,
        refreshToken = "pushed-refresh",
        userId = "user-a",
        baseUrl = "http://localhost",
        anonKey = "anon",
    )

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
    fun `newer tokens the phone pushed meanwhile are kept`() = runBlocking {
        renewedAccess = tokenIssuedAt(1_000)
        val pushed = tokenIssuedAt(2_000)
        val client = signedInClient { it.pushed(pushed) }
        val session = client.refreshAccessToken()
        assertEquals(pushed, client.currentAccessToken)
        assertEquals("the caller saves the pair the client holds", pushed, session.accessToken)
        assertEquals("pushed-refresh", session.refreshToken)
        assertEquals(5_600_000L, session.expiresAtMs)
    }

    /// The renewal spent what an older push carries, so the push is the dead one.
    @Test
    fun `a stale push does not keep a renewal out`() = runBlocking {
        renewedAccess = tokenIssuedAt(2_000)
        val client = signedInClient { it.pushed(tokenIssuedAt(1_000)) }
        assertEquals("new-refresh", client.refreshAccessToken().refreshToken)
        assertEquals(renewedAccess, client.currentAccessToken)
    }

    @Test
    fun `a push whose age cannot be read gives way to the renewal`() = runBlocking {
        renewedAccess = tokenIssuedAt(2_000)
        val client = signedInClient { it.pushed("not-a-jwt") }
        client.refreshAccessToken()
        assertEquals(renewedAccess, client.currentAccessToken)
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
