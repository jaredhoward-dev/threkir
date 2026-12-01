package com.runapp.watchwear

import android.content.Context
import com.google.android.play.core.integrity.IntegrityManagerFactory
import com.google.android.play.core.integrity.StandardIntegrityManager.PrepareIntegrityTokenRequest
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityTokenProvider
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityTokenRequest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.tasks.await

/// Play Integrity Standard API tokens for run attestation on the watch
/// (decisions § 2670, § 2682), the watch's copy of the phone's
/// `PlayIntegrityBridge.kt`. The token provider is prepared once and reused;
/// a failed request drops it so the next call prepares a fresh one (Google
/// returns INTEGRITY_TOKEN_PROVIDER_INVALID once a provider expires).
/// https://developer.android.com/google/play/integrity/standard
///
/// Not thread-safe on its own: [RunAttestor] calls it one run at a time.
internal class PlayIntegrityTokenSource(context: Context, private val cloudProjectNumber: Long) {
    private val manager = IntegrityManagerFactory.createStandard(context.applicationContext)
    private var provider: StandardIntegrityTokenProvider? = null

    suspend fun requestToken(requestHash: String): String {
        val p = provider ?: manager.prepareIntegrityToken(
            PrepareIntegrityTokenRequest.builder().setCloudProjectNumber(cloudProjectNumber).build()
        ).await().also { provider = it }
        return try {
            p.request(StandardIntegrityTokenRequest.builder().setRequestHash(requestHash).build())
                .await()
                .token()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            // Dropped so the next run prepares a fresh provider; the failure
            // itself goes on to RunAttestor, which reports it.
            provider = null
            throw e
        }
    }
}
