package com.runapp.watchwear

import java.io.Reader

/// The band a watch track's climb is gated on: `kElevationGainMinDeltaM` in
/// core_models, which the run page uses for every `watch` run.
private const val CLIMB_MIN_DELTA_M = 3.0

private val ELE_FIELD = Regex("\"ele\"\\s*:\\s*(-?[0-9.]+(?:[eE][-+]?[0-9]+)?)")
private val OFF_TRACK_FIELD = Regex("\"offTrack\"\\s*:\\s*true")

/// The climb to store for a finished run, in whole metres, or null when no fix
/// on the line carries an altitude. Null is "unknown" and never 0, which is a
/// flat run. A port of `storableRunClimbMetres` in
/// `packages/core_models/lib/src/run_altitude.dart` for `source = watch`
/// (docs/architecture/parity_pairs.md).
///
/// Reads the track file [com.runapp.watchwear.recording.TrackWriter] wrote one
/// fix at a time: a day-long track is tens of megabytes and must not be held
/// in memory. The writer's points are flat objects, so a `}` ends one.
internal fun trackClimbMetres(track: Reader): Double? {
    val fix = StringBuilder()
    val buffer = CharArray(8192)
    var gain = 0.0
    var ref: Double? = null
    while (true) {
        val n = track.read(buffer)
        if (n < 0) break
        for (i in 0 until n) {
            val c = buffer[i]
            if (c != '}') {
                fix.append(c)
                continue
            }
            val ele = if (OFF_TRACK_FIELD.containsMatchIn(fix)) {
                null
            } else {
                ELE_FIELD.find(fix)?.groupValues?.get(1)?.toDoubleOrNull()?.takeIf { it.isFinite() }
            }
            fix.setLength(0)
            if (ele == null) continue
            val from = ref
            if (from == null) {
                ref = ele
            } else if (ele - from >= CLIMB_MIN_DELTA_M) {
                gain += ele - from
                ref = ele
            } else if (ele - from <= -CLIMB_MIN_DELTA_M) {
                ref = ele
            }
        }
    }
    return if (ref != null && gain.isFinite()) Math.round(gain).toDouble() else null
}
