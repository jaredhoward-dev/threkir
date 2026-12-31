package com.runapp.watchwear

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/// Which token renewals may be written to disk. One answered after its account
/// left used to be saved by the drain, which signed that account back in at the
/// next start (decisions § 3649).
class RenewedSessionTest {

    private val stored = StoredSession(
        accessToken = "old-access",
        refreshToken = "old-refresh",
        userId = "user-a",
        baseUrl = "http://localhost",
        anonKey = "anon",
        expiresAtMs = 1_000L,
    )

    private val refreshed = SupabaseClient.RefreshedSession(
        accessToken = "new-access",
        refreshToken = "new-refresh",
        expiresAtMs = 9_000L,
    )

    @Test
    fun `a renewal for the account signed in is saved with its new tokens`() {
        assertEquals(
            stored.copy(accessToken = "new-access", refreshToken = "new-refresh", expiresAtMs = 9_000L),
            renewedSessionToSave(stored, "user-a", "new-access", refreshed),
        )
    }

    @Test
    fun `one answered after a sign-out is not saved, before or after the store is wiped`() {
        assertNull(renewedSessionToSave(stored, null, null, refreshed))
        assertNull(renewedSessionToSave(null, null, null, refreshed))
    }

    @Test
    fun `one answered after another account signed in is not saved over it`() {
        val other = stored.copy(accessToken = "b-access", refreshToken = "b-refresh", userId = "user-b")
        assertNull(renewedSessionToSave(other, "user-b", "b-access", refreshed))
        assertNull(renewedSessionToSave(stored, "user-b", "b-access", refreshed))
    }

    @Test
    fun `one a later renewal has replaced is not saved over the newer tokens`() {
        assertNull(renewedSessionToSave(stored, "user-a", "newest-access", refreshed))
    }
}
