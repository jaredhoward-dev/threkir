package com.threkir.app

import android.app.ActivityManager.RunningAppProcessInfo
import android.app.ApplicationExitInfo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/// Pins which process deaths reach Sentry from [ProcessExitBridge] and the
/// wire constants Dart matches by string (`lib/crash_context.dart`). The
/// ActivityManager calls can't run on a host JVM; [ProcessExitBridge.classify]
/// and [ProcessExitBridge.summaryBytes] are the testable seam.
class ProcessExitBridgeTest {

    private fun classify(
        reason: Int,
        status: Int = 0,
        importance: Int = RunningAppProcessInfo.IMPORTANCE_FOREGROUND,
        lmkSupported: Boolean = true,
        hasSummary: Boolean = true,
    ) = ProcessExitBridge.classify(reason, status, importance, lmkSupported, hasSummary)

    @Test
    fun `CHANNEL matches the Dart processExitChannelName`() {
        assertEquals("run_app/process_exit", ProcessExitBridge.CHANNEL)
    }

    @Test
    fun `a foreground low-memory kill is reported`() {
        assertEquals("low_memory", classify(ApplicationExitInfo.REASON_LOW_MEMORY))
    }

    @Test
    fun `a kill while recording under a foreground service is reported`() {
        assertEquals(
            "low_memory",
            classify(
                ApplicationExitInfo.REASON_LOW_MEMORY,
                importance = RunningAppProcessInfo.IMPORTANCE_FOREGROUND_SERVICE,
            ),
        )
    }

    @Test
    fun `a background kill is Android reclaiming memory, not a failure`() {
        assertNull(
            classify(
                ApplicationExitInfo.REASON_LOW_MEMORY,
                importance = RunningAppProcessInfo.IMPORTANCE_CACHED,
            ),
        )
    }

    @Test
    fun `a process that never wrote a summary had reporting off and is never reported`() {
        assertNull(classify(ApplicationExitInfo.REASON_LOW_MEMORY, hasSummary = false))
    }

    @Test
    fun `crashes and ANRs are left to Sentry's own integrations`() {
        assertNull(classify(ApplicationExitInfo.REASON_CRASH))
        assertNull(classify(ApplicationExitInfo.REASON_CRASH_NATIVE))
        assertNull(classify(ApplicationExitInfo.REASON_ANR))
    }

    @Test
    fun `a force stop, an update or the app's own exit is not a failure`() {
        assertNull(classify(ApplicationExitInfo.REASON_USER_REQUESTED))
        assertNull(classify(ApplicationExitInfo.REASON_PACKAGE_UPDATED))
        assertNull(classify(ApplicationExitInfo.REASON_EXIT_SELF))
    }

    @Test
    fun `resource and start-up kills are reported`() {
        assertEquals(
            "excessive_resource_usage",
            classify(ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE),
        )
        assertEquals(
            "initialization_failure",
            classify(ApplicationExitInfo.REASON_INITIALIZATION_FAILURE),
        )
    }

    @Test
    fun `a SIGKILL counts as a possible low-memory kill only where the device cannot say so`() {
        assertEquals(
            "possible_low_memory",
            classify(ApplicationExitInfo.REASON_SIGNALED, status = 9, lmkSupported = false),
        )
        assertNull(classify(ApplicationExitInfo.REASON_SIGNALED, status = 9, lmkSupported = true))
        assertNull(classify(ApplicationExitInfo.REASON_SIGNALED, status = 15, lmkSupported = false))
    }

    @Test
    fun `the summary fits the OS limit without splitting a character`() {
        assertEquals("races/courses", String(ProcessExitBridge.summaryBytes("races/courses")))
        val long = "x".repeat(127) + "é"
        val bytes = ProcessExitBridge.summaryBytes(long)
        assertEquals(127, bytes.size)
        assertEquals("x".repeat(127), String(bytes, Charsets.UTF_8))
    }
}
