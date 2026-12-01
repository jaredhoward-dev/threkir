package com.runapp.watchwear

import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/// Follows a runner along a course line: each fix within [toleranceM] of the
/// line is placed at the point of it nearest to where the runner should be by
/// now, searched in a window that follows the distance covered, so a loop's
/// shared start and finish or an out-and-back's two legs cannot jump it. A
/// one-way port of `CourseLinePlacer` and `_courseLine` in
/// `apps/mobile_android/lib/segments.dart` (the attempt diagnosis's
/// `skipped_checkpoint` rule, decisions § 2642), which the live
/// missed-checkpoint warning reads. Null from [of] for a line under two
/// points.
class CourseLinePlacer private constructor(
    private val origin: GatePoint,
    private val xs: DoubleArray,
    private val ys: DoubleArray,
    private val along: DoubleArray,
    private val checkpointAlong: DoubleArray,
    private var lastCoveredM: Double,
    val toleranceM: Double,
) {
    private var pos = 0.0
    private var furthest = 0.0

    /// The furthest point placed so far, metres along the course line.
    val furthestM: Double get() = furthest

    /// Metres along the course line of checkpoint [k] (0-based), each placed
    /// at or after the previous one.
    fun checkpointAlongM(k: Int): Double = checkpointAlong[k]

    /// Places the fix at ([lat], [lng]), [coveredM] along the run; returns
    /// where along the course line, or null when it is not placed.
    fun place(lat: Double, lng: Double, coveredM: Double): Double? {
        if (!lat.isFinite() || !lng.isFinite()) return null
        val (fx, fy) = planeXY(origin, GatePoint(lat, lng))
        val sinceM = coveredM - lastCoveredM
        val lo = pos - 2 * toleranceM
        val hi = pos + 1.5 * sinceM + 2 * toleranceM
        val expect = pos + sinceM
        var placed = Double.NaN
        var placedOff = Double.POSITIVE_INFINITY
        var k = 0
        while (k + 1 < xs.size) {
            if (along[k + 1] < lo) { k++; continue }
            if (along[k] > hi) break
            val len = along[k + 1] - along[k]
            if (!(len > 0)) { k++; continue }
            val dx = xs[k + 1] - xs[k]
            val dy = ys[k + 1] - ys[k]
            val t = min(1.0, max(0.0, ((fx - xs[k]) * dx + (fy - ys[k]) * dy) / (len * len)))
            if (hypot(xs[k] + t * dx - fx, ys[k] + t * dy - fy) > toleranceM) { k++; continue }
            val a = along[k] + t * len
            if (a < lo || a > hi) { k++; continue }
            val off = abs(a - expect)
            if (off < placedOff) {
                placedOff = off
                placed = a
            }
            k++
        }
        if (placed.isNaN()) return null
        pos = placed
        lastCoveredM = coveredM
        if (placed > furthest) furthest = placed
        return placed
    }

    companion object {
        /// A placer for the course [line] and its [checkpoints], whose
        /// attempt opens at [fromCoveredM], the distance the run had covered
        /// at the fix before the start crossing.
        fun of(
            line: List<GatePoint>,
            checkpoints: List<GatePoint>,
            fromCoveredM: Double,
            toleranceM: Double = COURSE_CHECKPOINT_TOLERANCE_M,
        ): CourseLinePlacer? {
            if (line.size < 2) return null
            val origin = line.first()
            val n = line.size
            val xs = DoubleArray(n)
            val ys = DoubleArray(n)
            val along = DoubleArray(n)
            for (k in 0 until n) {
                val (x, y) = planeXY(origin, line[k])
                xs[k] = x
                ys[k] = y
                if (k > 0) along[k] = along[k - 1] + hypot(xs[k] - xs[k - 1], ys[k] - ys[k - 1])
            }
            val cpAlong = DoubleArray(checkpoints.size)
            var from = 0.0
            for ((i, cp) in checkpoints.withIndex()) {
                val (qx, qy) = planeXY(origin, cp)
                var bestD = Double.POSITIVE_INFINITY
                var bestA = from
                for (k in 0 until n - 1) {
                    val len = along[k + 1] - along[k]
                    if (!(len > 0) || along[k + 1] < from) continue
                    val dx = xs[k + 1] - xs[k]
                    val dy = ys[k + 1] - ys[k]
                    var t = ((qx - xs[k]) * dx + (qy - ys[k]) * dy) / (len * len)
                    t = max(max(t, (from - along[k]) / len), 0.0)
                    t = min(t, 1.0)
                    val d = hypot(xs[k] + t * dx - qx, ys[k] + t * dy - qy)
                    if (d < bestD) {
                        bestD = d
                        bestA = along[k] + t * len
                    }
                }
                cpAlong[i] = bestA
                from = bestA
            }
            return CourseLinePlacer(origin, xs, ys, along, cpAlong, fromCoveredM, toleranceM)
        }
    }
}
