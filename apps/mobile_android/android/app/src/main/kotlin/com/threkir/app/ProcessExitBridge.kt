package com.threkir.app

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/// Why the last process ended, for the deaths Sentry never sees (decisions
/// § 2700). A low-memory kill is a SIGKILL from the system: no handler runs, so
/// sentry-android 8.43.2 reports crashes (Java, NDK, tombstones) and ANRs from
/// `ApplicationExitInfo` but nothing for `REASON_LOW_MEMORY`. This bridge reads
/// the record on the next launch and Dart reports it.
///
/// The process state summary (API 30+, at most 128 bytes) is the one place a
/// killed process can leave a note: Dart writes the showing screen into it on
/// every navigation, and the OS hands it back inside the exit record. Dart
/// writes it only while error reporting is on, so a record without one came
/// from a process the runner had opted out in, and is never reported.
///
/// Dart side: `lib/crash_context.dart` over `run_app/process_exit`.
class ProcessExitBridge(private val context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "run_app/process_exit"
        const val MAX_SUMMARY_BYTES = 128
        private const val PREFS = "process_exit"
        private const val LAST_SEEN = "last_seen_timestamp"
        private const val SIGKILL = 9

        /// The name Dart reports [reason] under, or null when it is not ours to
        /// report: Sentry already covers crashes, native crashes and ANRs; a
        /// force stop, an update or the app's own exit is not a failure; and a
        /// kill while the app sat in the background is Android reclaiming memory
        /// as designed. A SIGKILL is reported only on a device that cannot say
        /// "low memory", where that is what the low-memory killer leaves.
        fun classify(
            reason: Int,
            status: Int,
            importance: Int,
            lowMemoryKillReportSupported: Boolean,
            hasSummary: Boolean,
        ): String? {
            if (!hasSummary) return null
            if (importance > ActivityManager.RunningAppProcessInfo.IMPORTANCE_PERCEPTIBLE) {
                return null
            }
            return when (reason) {
                ApplicationExitInfo.REASON_LOW_MEMORY -> "low_memory"
                ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "excessive_resource_usage"
                ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "initialization_failure"
                ApplicationExitInfo.REASON_SIGNALED ->
                    if (status == SIGKILL && !lowMemoryKillReportSupported) "possible_low_memory" else null
                else -> null
            }
        }

        /// [screen] as UTF-8, cut to the OS limit on a character boundary.
        fun summaryBytes(screen: String): ByteArray {
            val out = StringBuilder()
            var size = 0
            var i = 0
            while (i < screen.length) {
                val cp = screen.codePointAt(i)
                val chunk = String(Character.toChars(cp))
                val n = chunk.toByteArray(Charsets.UTF_8).size
                if (size + n > MAX_SUMMARY_BYTES) break
                out.append(chunk)
                size += n
                i += Character.charCount(cp)
            }
            return out.toString().toByteArray(Charsets.UTF_8)
        }
    }

    private val methodChannel = MethodChannel(messenger, CHANNEL)

    init {
        methodChannel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setScreen" -> {
                setScreen(call.argument<String>("screen") ?: "")
                result.success(null)
            }
            "previousExit" -> result.success(previousExit())
            else -> result.notImplemented()
        }
    }

    private fun activityManager(): ActivityManager? =
        context.getSystemService(ActivityManager::class.java)

    private fun setScreen(screen: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        activityManager()?.setProcessStateSummary(summaryBytes(screen))
    }

    /// The main process's last exit, once: the timestamp of every record read
    /// is kept, so a second launch never reports the same death again.
    private fun previousExit(): Map<String, Any?>? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
        val am = activityManager() ?: return null
        val exit = am.getHistoricalProcessExitReasons(context.packageName, 0, 5)
            .firstOrNull { it.processName == context.packageName } ?: return null
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (exit.timestamp <= prefs.getLong(LAST_SEEN, 0L)) return null
        prefs.edit().putLong(LAST_SEEN, exit.timestamp).apply()
        val summary = exit.processStateSummary
        val kind = classify(
            reason = exit.reason,
            status = exit.status,
            importance = exit.importance,
            lowMemoryKillReportSupported = ActivityManager.isLowMemoryKillReportSupported(),
            hasSummary = summary != null && summary.isNotEmpty(),
        ) ?: return null
        return mapOf(
            "reason" to kind,
            "status" to exit.status,
            "importance" to exit.importance,
            "pssKb" to exit.pss,
            "rssKb" to exit.rss,
            "timestamp" to exit.timestamp,
            "screen" to summary?.toString(Charsets.UTF_8),
            "description" to exit.description,
        )
    }
}
