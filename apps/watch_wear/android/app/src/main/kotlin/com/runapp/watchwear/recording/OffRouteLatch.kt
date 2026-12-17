package com.runapp.watchwear.recording

/// Whether the runner is off the route they follow, read from the route
/// model ([RouteFollower]): off past 40 m once the route is joined, back on
/// within 20 m, never while still on the way to it and never after it is
/// complete. Held by `RunRecordingService`, so the buzz and the always-on
/// line do not depend on the run screen being composed.
class OffRouteLatch {
    var isOff: Boolean = false
        private set

    /// Feeds the model's answer for one fix. True on the fix that takes the
    /// runner off the route, which is the one fix that buzzes. No answer
    /// changes nothing.
    fun update(progress: RouteProgress?): Boolean {
        if (progress == null) return false
        val off = progress.state == RouteState.OFF_ROUTE
        val left = off && !isOff
        isOff = off
        return left
    }

    fun reset() {
        isOff = false
    }

    companion object {
        /// Two long pulses: wait, buzz, gap, buzz, in milliseconds.
        val BUZZ_TIMINGS_MS: LongArray
            get() = longArrayOf(0, 200, 180, 200)
    }
}
