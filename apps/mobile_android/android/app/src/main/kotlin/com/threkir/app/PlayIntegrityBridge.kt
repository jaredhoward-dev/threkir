package com.threkir.app

import android.content.Context
import com.google.android.play.core.integrity.IntegrityManagerFactory
import com.google.android.play.core.integrity.StandardIntegrityManager.PrepareIntegrityTokenRequest
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityTokenProvider
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityTokenRequest
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/// Play Integrity Standard API tokens for run attestation (issue #1455,
/// decisions § 2670), over `run_app/play_integrity`. Dart side:
/// `lib/run_attestation.dart`, which only calls this while the server's
/// `park_course_attestation` gate is on and a Cloud project number was built
/// in, and never lets a failure here touch recording or upload.
///
/// The token provider is prepared once per Cloud project number and reused;
/// a failed request drops it so the next call prepares a fresh one (Google
/// returns INTEGRITY_TOKEN_PROVIDER_INVALID once a provider expires).
/// https://developer.android.com/google/play/integrity/standard
class PlayIntegrityBridge(context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {

    private val manager = IntegrityManagerFactory.createStandard(context)
    private val channel = MethodChannel(messenger, "run_app/play_integrity")
    private var provider: StandardIntegrityTokenProvider? = null
    private var providerProject: Long? = null

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "requestToken") {
            result.notImplemented()
            return
        }
        val args = try {
            parsePlayIntegrityArgs(call.arguments)
        } catch (e: PlayIntegrityArgsException) {
            result.error("bad_args", e.message, null)
            return
        }
        withProvider(args.cloudProjectNumber, result) { p ->
            p.request(StandardIntegrityTokenRequest.builder().setRequestHash(args.requestHash).build())
                .addOnSuccessListener { token -> result.success(token.token()) }
                .addOnFailureListener { e ->
                    provider = null
                    result.error("unavailable", e.javaClass.simpleName, null)
                }
        }
    }

    private fun withProvider(
        project: Long,
        result: MethodChannel.Result,
        use: (StandardIntegrityTokenProvider) -> Unit,
    ) {
        val cached = provider
        if (cached != null && providerProject == project) {
            use(cached)
            return
        }
        manager.prepareIntegrityToken(
            PrepareIntegrityTokenRequest.builder().setCloudProjectNumber(project).build()
        )
            .addOnSuccessListener { p ->
                provider = p
                providerProject = project
                use(p)
            }
            .addOnFailureListener { e -> result.error("unavailable", e.javaClass.simpleName, null) }
    }
}

class PlayIntegrityArgsException(message: String) : IllegalArgumentException(message)

data class PlayIntegrityArgs(val requestHash: String, val cloudProjectNumber: Long)

/// Google caps requestHash at 500 bytes; ours is always 64 lower-case hex.
private val REQUEST_HASH = Regex("^[0-9a-f]{64}$")

/// Strict: the Dart side always sends both fields, so a missing or malformed
/// one is a bug there, and no token is requested for it.
fun parsePlayIntegrityArgs(raw: Any?): PlayIntegrityArgs {
    val map = raw as? Map<*, *> ?: throw PlayIntegrityArgsException("arguments must be a Map")
    val hash = map["requestHash"] as? String
        ?: throw PlayIntegrityArgsException("requestHash missing")
    if (!REQUEST_HASH.matches(hash)) throw PlayIntegrityArgsException("requestHash must be 64 lower-case hex")
    val project = when (val n = map["cloudProjectNumber"]) {
        is Long -> n
        is Int -> n.toLong()
        is String -> n.toLongOrNull()
        else -> null
    } ?: throw PlayIntegrityArgsException("cloudProjectNumber missing")
    if (project <= 0) throw PlayIntegrityArgsException("cloudProjectNumber must be positive")
    return PlayIntegrityArgs(hash, project)
}
