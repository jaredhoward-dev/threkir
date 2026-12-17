package com.runapp.watchwear.recording

/// Whether the runner is off the route they follow: on past
/// [OFF_ROUTE_TRIGGER_M], off again under [OFF_ROUTE_REARM_M], the limits the
/// phone and the Apple Watch use. Held by `RunRecordingService`, so the buzz
/// and the always-on line do not depend on the run screen being composed.
class OffRouteLatch {
    var isOff: Boolean = false
        private set

    /// Feeds one distance from the line. True on the fix that takes the
    /// runner off the route, which is the one fix that buzzes. A missing or
    /// non-finite distance changes nothing.
    fun update(deviationM: Double?): Boolean {
        if (deviationM == null || !deviationM.isFinite()) return false
        if (!isOff && deviationM > OFF_ROUTE_TRIGGER_M) {
            isOff = true
            return true
        }
        if (isOff && deviationM < OFF_ROUTE_REARM_M) isOff = false
        return false
    }

    fun reset() {
        isOff = false
    }

    companion object {
        const val OFF_ROUTE_TRIGGER_M = 40.0
        const val OFF_ROUTE_REARM_M = 20.0

        /// Two long pulses: wait, buzz, gap, buzz, in milliseconds.
        val BUZZ_TIMINGS_MS: LongArray
            get() = longArrayOf(0, 200, 180, 200)
    }
}
