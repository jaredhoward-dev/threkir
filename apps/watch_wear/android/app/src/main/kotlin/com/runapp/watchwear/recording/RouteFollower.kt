package com.runapp.watchwear.recording

import com.runapp.watchwear.recording.RouteMath.LatLng
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/// Where a runner following a planned line is on it: the model behind "to
/// go", the off-route state and the lap count. A one-way port of the web's
/// `apps/web/src/lib/routes/route_follow.ts` (Dart twin
/// `packages/core_models/lib/src/route_follow.dart`, Apple Watch port
/// `RouteFollower.swift`), same names, same constants, same order of
/// operations. `RouteFollowFixtureTest` replays every case of
/// `fixtures/route_follow_cases.json` through it, so a change to the model
/// fails here until this file follows. The rules are written down once, in
/// docs/features/trail_navigation.md § Where the runner is.

enum class RouteDirection { FORWARD, REVERSE, UNKNOWN }

enum class RouteState { APPROACHING, FOLLOWING, OFF_ROUTE, COMPLETE }

enum class ProgressBasis { MATCHED, ESTIMATED, HELD }

data class LineMatch(val alongM: Double, val offM: Double)

data class WayBack(
    val alongM: Double,
    val remainingM: Double,
    val bearingDeg: Double,
    val turnDeg: Double?,
)

data class RouteProgress(
    val joined: Boolean,
    val offRouteM: Double,
    val alongM: Double?,
    val remainingM: Double?,
    val direction: RouteDirection,
    val lap: Int,
    val complete: Boolean,
    val held: Boolean,
    val state: RouteState,
    val basis: ProgressBasis,
    val lapsDone: Int,
    val headingDeg: Double?,
    val back: WayBack?,
)

object RouteFollow {
    const val ON_ROUTE_M = 40.0
    const val BACK_ON_ROUTE_M = 20.0
    internal const val WAY_BACK_BIAS_PER_M = 0.01
    internal const val WAY_BACK_MAX_BIAS_M = 5.0
    internal const val CREDIT_SHOWN_M = 20.0
    internal const val HEADING_M = 10.0
    internal const val CLOSED_GAP_M = 50.0
    internal const val WINDOW_M = 50.0
    internal const val AHEAD_BIAS_PER_M = 0.05
    internal const val BEHIND_BIAS_PER_M = 0.5
    internal const val MAX_BIAS_M = 20.0
    internal const val SAME_GROUND_PER_M = 1e-6
    internal const val START_ZONE_M = 200.0
    internal const val START_ZONE_FRACTION = 0.1
    internal const val DIRECTION_M = 30.0
    internal const val TURN_BACK_M = 40.0
    internal const val FIT_CHORD_M = 35.0
    internal const val FIT_STEPS = 3
    internal const val FIT_MAX_WANDER = 1.5
    internal const val FIT_ALONG_RATIO = 0.8
    internal const val FIT_MAX_STRETCH = 3.0
    internal const val REVERSAL_COST_M = 40.0
    internal const val FIT_MAX_BIAS_M = 15.0
    internal const val WRONG_STRETCH_M = 15.0
    internal const val WRONG_STRETCH_FOR_M = 30.0
    internal const val PASS_RISE_M = 10.0
    internal const val END_M = 20.0
    internal const val COMPLETE_FRACTION = 0.5
    internal const val NEXT_LAP_M = 100.0
    internal const val TRAIL_STEP_M = 3.0
    internal const val TRAIL_POINTS = 64
    internal const val REPLAY_BUDGET = 50_000_000.0

    internal const val RAD_PER_DEG = PI / 180.0
    internal const val EARTH_M = 6_371_000.0
    internal const val M_PER_DEG = EARTH_M * RAD_PER_DEG

    internal fun foldTurns(deg: Double): Double = deg - 360.0 * floor((deg + 180.0) / 360.0)

    internal fun lonDeltaDeg(fromDeg: Double, toDeg: Double): Double = foldTurns(toDeg - fromDeg)

    fun metresBetween(a: LatLng, b: LatLng): Double {
        val dLat = (b.lat - a.lat) * RAD_PER_DEG
        val dLng = (b.lng - a.lng) * RAD_PER_DEG
        val s1 = sin(dLat / 2)
        val s2 = sin(dLng / 2)
        val h = s1 * s1 + cos(a.lat * RAD_PER_DEG) * cos(b.lat * RAD_PER_DEG) * s2 * s2
        return 2 * EARTH_M * atan2(sqrt(h), sqrt(1 - h))
    }

    /// Compass bearing from [a] to [b], degrees clockwise from north, in [0, 360).
    fun bearingBetween(a: LatLng, b: LatLng): Double {
        val lat1 = a.lat * RAD_PER_DEG
        val lat2 = b.lat * RAD_PER_DEG
        val dLng = lonDeltaDeg(a.lng, b.lng) * RAD_PER_DEG
        val y = sin(dLng) * cos(lat2)
        val x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLng)
        return (atan2(y, x) / RAD_PER_DEG + 360.0) % 360.0
    }

    /// [toDeg] as seen from [fromDeg], in (-180, 180]: positive is to the right.
    fun turnBetween(fromDeg: Double, toDeg: Double): Double {
        val d = (((toDeg - fromDeg) % 360.0) + 360.0) % 360.0
        return if (d > 180.0) d - 360.0 else d
    }

    /// How many fixes of a stored track of [trackPoints] `replay` steps over
    /// at a time on a line of [segments], so a long run on a detailed line is
    /// restored within the budget.
    fun replayStride(trackPoints: Int, segments: Int): Int =
        max(1, ceil(trackPoints.toDouble() * segments / REPLAY_BUDGET).toInt())
}

/// A planned line, measured once so a fix costs arithmetic rather than trigonometry.
class RouteLine private constructor(private val points: List<LatLng>) {
    val totalM: Double
    val closed: Boolean
    private val cum: DoubleArray
    private val mPerLng: DoubleArray
    private val bx: DoubleArray
    private val by: DoubleArray
    private var t = 0.0

    init {
        val n = points.size - 1
        cum = DoubleArray(n + 1)
        mPerLng = DoubleArray(n)
        bx = DoubleArray(n)
        by = DoubleArray(n)
        for (i in 0 until n) {
            val a = points[i]
            val b = points[i + 1]
            cum[i + 1] = cum[i] + RouteFollow.metresBetween(a, b)
            mPerLng[i] = cos(a.lat * RouteFollow.RAD_PER_DEG) * RouteFollow.M_PER_DEG
            bx[i] = RouteFollow.lonDeltaDeg(a.lng, b.lng) * mPerLng[i]
            by[i] = (b.lat - a.lat) * RouteFollow.M_PER_DEG
        }
        totalM = cum[n]
        val gap = RouteFollow.metresBetween(points[0], points[n])
        closed = gap <= RouteFollow.CLOSED_GAP_M && totalM > 4 * RouteFollow.CLOSED_GAP_M
    }

    val segments: Int get() = points.size - 1

    /// Distance from [p] to segment [i], with its foot held between [tLo] and
    /// [tHi]; leaves the foot in [t].
    private fun offset(i: Int, p: LatLng, tLo: Double = 0.0, tHi: Double = 1.0): Double {
        val a = points[i]
        val px = RouteFollow.lonDeltaDeg(a.lng, p.lng) * mPerLng[i]
        val py = (p.lat - a.lat) * RouteFollow.M_PER_DEG
        val sx = bx[i]
        val sy = by[i]
        val lenSq = sx * sx + sy * sy
        val free = if (lenSq > 0) (px * sx + py * sy) / lenSq else 0.0
        t = min(tHi, max(tLo, free))
        val dx = px - sx * t
        val dy = py - sy * t
        return sqrt(dx * dx + dy * dy)
    }

    private fun segmentAt(alongM: Double): Int {
        var lo = 0
        var hi = cum.size - 2
        while (lo < hi) {
            val mid = (lo + hi) shr 1
            if (cum[mid + 1] < alongM) lo = mid + 1 else hi = mid
        }
        return lo
    }

    /// The nearest point of the whole line; where two legs lie on the same
    /// ground, the earlier.
    fun nearest(p: LatLng): LineMatch {
        var alongM = 0.0
        var offM = Double.POSITIVE_INFINITY
        var bestCost = Double.POSITIVE_INFINITY
        for (i in bx.indices) {
            val d = offset(i, p)
            val at = cum[i] + t * (cum[i + 1] - cum[i])
            val cost = d + at * RouteFollow.SAME_GROUND_PER_M
            if (cost < bestCost) {
                bestCost = cost
                offM = d
                alongM = at
            }
        }
        return LineMatch(alongM, offM)
    }

    /// The nearest point of the whole line, leaning towards [expectedM] where
    /// two stretches are about as near.
    fun nearestTo(p: LatLng, expectedM: Double): LineMatch {
        var found = LineMatch(0.0, Double.POSITIVE_INFINITY)
        var bestCost = Double.POSITIVE_INFINITY
        for (i in bx.indices) {
            val offM = offset(i, p)
            val alongM = cum[i] + t * (cum[i + 1] - cum[i])
            val cost = offM + min(
                RouteFollow.WAY_BACK_MAX_BIAS_M,
                apartM(alongM, expectedM) * RouteFollow.WAY_BACK_BIAS_PER_M,
            )
            if (cost < bestCost) {
                bestCost = cost
                found = LineMatch(alongM, offM)
            }
        }
        return found
    }

    /// The best point between [fromM] and [toM], ranked by distance off the
    /// line plus [aheadPerM] for every metre past [expectedM] in the direction
    /// of [sense] and [behindPerM] for every metre short of it, capped. On a
    /// closed line the range may run past either end, and the answer with it.
    fun bestBetween(
        p: LatLng,
        fromM: Double,
        toM: Double,
        expectedM: Double,
        sense: Int,
        aheadPerM: Double,
        behindPerM: Double,
    ): LineMatch? {
        var found: LineMatch? = null
        var bestCost = Double.POSITIVE_INFINITY
        val turns = if (closed) 1 else 0
        for (k in -turns..turns) {
            val shift = k * totalM
            val from = max(0.0, fromM - shift)
            val to = min(totalM, toM - shift)
            if (from > to) continue
            var i = segmentAt(from)
            while (i < bx.size && cum[i] <= to) {
                val start = cum[i]
                val len = cum[i + 1] - start
                val tLo = if (len > 0) max(0.0, (from - start) / len) else 0.0
                val tHi = if (len > 0) min(1.0, (to - start) / len) else 0.0
                val offM = offset(i, p, min(1.0, tLo), max(0.0, tHi))
                val alongM = shift + start + t * len
                val gap = (alongM - expectedM) * sense
                val cost = offM + min(
                    RouteFollow.MAX_BIAS_M,
                    if (gap >= 0) gap * aheadPerM else -gap * behindPerM,
                )
                if (cost < bestCost) {
                    bestCost = cost
                    found = LineMatch(alongM, offM)
                }
                i++
            }
        }
        return found
    }

    /// Every separate approach of the line to [p] within `ON_ROUTE_M`, at its
    /// nearest point.
    fun passes(p: LatLng): List<LineMatch> {
        val out = ArrayList<LineMatch>()
        var low: LineMatch? = null
        var high = Double.POSITIVE_INFINITY
        fun visit(alongM: Double, offM: Double) {
            val held = low
            if (held == null) {
                if (offM < high) {
                    if (offM <= RouteFollow.ON_ROUTE_M && offM <= high - RouteFollow.PASS_RISE_M) {
                        low = LineMatch(alongM, offM)
                    }
                } else {
                    high = offM
                }
            } else if (offM < held.offM) {
                low = LineMatch(alongM, offM)
            } else if (offM > held.offM + RouteFollow.PASS_RISE_M || offM > RouteFollow.ON_ROUTE_M) {
                out.add(held)
                low = null
                high = offM
            }
        }
        for (i in bx.indices) {
            val start = cum[i]
            visit(start, offset(i, p, 0.0, 0.0))
            val offM = offset(i, p)
            visit(start + t * (cum[i + 1] - start), offM)
            visit(cum[i + 1], offset(i, p, 1.0, 1.0))
        }
        low?.let { out.add(it) }
        return out
    }

    /// The shorter way between two positions, round the closure when the line
    /// is closed.
    fun apartM(a: Double, b: Double): Double {
        if (!closed) return abs(a - b)
        val d = abs(a - b) % totalM
        return min(d, totalM - d)
    }

    fun pointAt(alongM: Double): LatLng {
        val x = min(totalM, max(0.0, alongM))
        val i = segmentAt(x)
        val a = points[i]
        val b = points[i + 1]
        val len = cum[i + 1] - cum[i]
        val f = if (len > 0) (x - cum[i]) / len else 0.0
        return LatLng(
            lat = a.lat + (b.lat - a.lat) * f,
            lng = RouteFollow.foldTurns(a.lng + RouteFollow.lonDeltaDeg(a.lng, b.lng) * f),
        )
    }

    companion object {
        /// Null for a line with nothing to follow: under two points, no
        /// length, or a non-finite point.
        fun of(points: List<LatLng>): RouteLine? {
            if (points.size < 2) return null
            for (p in points) {
                if (!p.lat.isFinite() || !p.lng.isFinite()) return null
            }
            val line = RouteLine(points.toList())
            return if (line.totalM > 0 && line.totalM.isFinite()) line else null
        }
    }
}

/// Follows one runner along one line, a fix at a time. Feed it every fix the
/// recording trusts for position, in order; [progress] is the answer after
/// the latest.
class RouteFollower(val line: RouteLine) {
    var progress: RouteProgress? = null
        private set
    private var lastFix: LatLng? = null
    private val trail = ArrayList<LatLng>()
    private var joined = false

    // Position along the line. Forward it runs up to `totalM`, in reverse down
    // to 0; a closed line joined just short of its own start sits below 0 (or
    // past `totalM` in reverse), so "to go" counts the whole lap still ahead.
    private var at = 0.0
    private var sense = 1
    private var directionKnown = false
    private var furthest = 0.0
    private var held = false
    private var heldForM = 0.0
    private var wrongForM = 0.0
    private var coveredM = 0.0
    private var fromM = 0.0
    private var toM = 0.0
    private var lap = 1
    private var lapDone = false
    private var offRoute = false
    private var creditedM = 0.0

    fun reset() {
        progress = null
        lastFix = null
        trail.clear()
        joined = false
        startLap(0.0)
        lap = 1
        held = false
        heldForM = 0.0
        wrongForM = 0.0
        sense = 1
        directionKnown = false
        offRoute = false
        creditedM = 0.0
    }

    /// Rebuilds the state of a run from its recorded line, after the process
    /// that held it died.
    fun replay(track: List<LatLng>) {
        val stride = RouteFollow.replayStride(track.size, line.segments)
        var i = 0
        while (i < track.size) {
            update(track[i])
            i += stride
        }
        if (track.isNotEmpty() && (track.size - 1) % stride != 0) update(track[track.size - 1])
    }

    /// Null, and no change, for a fix that is not a position.
    fun update(p: LatLng): RouteProgress? {
        if (!p.lat.isFinite() || !p.lng.isFinite()) return null
        val before = lastFix
        val first = before == null
        val stepM = if (before == null) 0.0 else max(RouteFollow.metresBetween(before, p), creditedM)
        creditedM = 0.0
        val fix = LatLng(p.lat, p.lng)
        lastFix = fix
        val tail = trail.lastOrNull()
        if (tail == null || RouteFollow.metresBetween(tail, p) >= RouteFollow.TRAIL_STEP_M) {
            trail.add(fix)
            if (trail.size > RouteFollow.TRAIL_POINTS) trail.removeAt(0)
        }
        val offRouteM = line.nearest(p).offM
        if (joined) {
            track(p, stepM, offRouteM)
        } else if (offRouteM <= RouteFollow.ON_ROUTE_M) {
            join(p, first)
        }
        if (!joined || offRouteM <= RouteFollow.BACK_ON_ROUTE_M) {
            offRoute = false
        } else if (offRouteM > RouteFollow.ON_ROUTE_M) {
            offRoute = true
        }
        return snapshot(offRouteM).also { progress = it }
    }

    /// Distance the recording counted from a fix it does not trust for
    /// position (weak GPS). The place on the line is not moved: once 20 m has
    /// been credited "to go" comes down by the distance and is marked
    /// estimated, or stays held where nothing says which way along the line
    /// the distance went. The next [update] looks for the runner that much
    /// further afield. Null before the first fix.
    fun credit(distanceM: Double): RouteProgress? {
        val latest = progress
        if (latest == null || !distanceM.isFinite() || distanceM <= 0) return latest
        creditedM += distanceM
        return snapshot(latest.offRouteM).also { progress = it }
    }

    private val zoneM: Double
        get() = min(RouteFollow.START_ZONE_M, line.totalM * RouteFollow.START_ZONE_FRACTION)

    private val nextLapM: Double
        get() = min(RouteFollow.NEXT_LAP_M, line.totalM * RouteFollow.START_ZONE_FRACTION)

    private val coveredMost: Boolean
        get() = coveredM >= line.totalM * RouteFollow.COMPLETE_FRACTION

    private val leftM: Double
        get() = if (sense > 0) line.totalM - at else at

    private val complete: Boolean
        get() = lapDone || (lap > 1 && coveredM < nextLapM)

    private fun snapshot(offRouteM: Double): RouteProgress {
        val headingDeg = heading()
        if (!joined) {
            return RouteProgress(
                joined = false,
                offRouteM = offRouteM,
                alongM = null,
                remainingM = null,
                direction = RouteDirection.UNKNOWN,
                lap = 1,
                complete = false,
                held = false,
                state = RouteState.APPROACHING,
                basis = ProgressBasis.HELD,
                lapsDone = 0,
                headingDeg = headingDeg,
                back = wayBack(0.0, headingDeg),
            )
        }
        val complete = this.complete
        val state = when {
            complete -> RouteState.COMPLETE
            offRoute -> RouteState.OFF_ROUTE
            else -> RouteState.FOLLOWING
        }
        val credited = if (creditedM >= RouteFollow.CREDIT_SHOWN_M) creditedM else 0.0
        val estimated = credited > 0 && !held && !offRoute && directionKnown && !complete
        val shown = if (estimated) at + sense * min(credited, max(0.0, leftM)) else at
        return RouteProgress(
            joined = true,
            offRouteM = offRouteM,
            alongM = min(line.totalM, max(0.0, shown)),
            remainingM = if (complete) 0.0 else max(0.0, if (sense > 0) line.totalM - shown else shown),
            direction = when {
                !directionKnown -> RouteDirection.UNKNOWN
                sense > 0 -> RouteDirection.FORWARD
                else -> RouteDirection.REVERSE
            },
            lap = if (complete && !lapDone) lap - 1 else lap,
            complete = complete,
            held = held,
            state = state,
            basis = when {
                estimated -> ProgressBasis.ESTIMATED
                held || credited > 0 -> ProgressBasis.HELD
                else -> ProgressBasis.MATCHED
            },
            lapsDone = if (lapDone) lap else lap - 1,
            headingDeg = headingDeg,
            back = if (state == RouteState.OFF_ROUTE) wayBack(at, headingDeg) else null,
        )
    }

    private fun heading(): Double? {
        val p = lastFix ?: return null
        for (i in trail.indices.reversed()) {
            if (RouteFollow.metresBetween(trail[i], p) >= RouteFollow.HEADING_M) {
                return RouteFollow.bearingBetween(trail[i], p)
            }
        }
        return null
    }

    private fun wayBack(expectedM: Double, headingDeg: Double?): WayBack? {
        val p = lastFix ?: return null
        val alongM = line.nearestTo(p, expectedM).alongM
        val bearingDeg = RouteFollow.bearingBetween(p, line.pointAt(alongM))
        return WayBack(
            alongM = alongM,
            remainingM = if (sense > 0) line.totalM - alongM else alongM,
            bearingDeg = bearingDeg,
            turnDeg = headingDeg?.let { RouteFollow.turnBetween(it, bearingDeg) },
        )
    }

    /// The first fix, or one near an end of the line, joins at once. Anywhere
    /// else the runner has to be moving along the line, or crossing it on the
    /// way to the start would join half way round.
    private fun join(p: LatLng, first: Boolean) {
        val totalM = line.totalM
        val closed = line.closed
        fun toAnEnd(u: Double) = min(u, totalM - u)
        var best: LineMatch? = null
        var bestCost = Double.POSITIVE_INFINITY
        for (pass in line.passes(p)) {
            if (!first && toAnEnd(pass.alongM) > zoneM) continue
            val cost = pass.offM +
                min(RouteFollow.FIT_MAX_BIAS_M, toAnEnd(pass.alongM) * RouteFollow.AHEAD_BIAS_PER_M)
            if (cost < bestCost) {
                bestCost = cost
                best = pass
            }
        }
        val near = best
        if (near != null) {
            joined = true
            directionKnown = false
            sense = if (!closed && totalM - near.alongM <= zoneM) -1 else 1
            place(near.alongM)
            startLap(at)
            return
        }
        val fit = fit(p) { u -> if (closed) min(u, totalM - u) else u } ?: return
        joined = true
        directionKnown = true
        sense = fit.second
        place(fit.first)
        startLap(at)
    }

    private fun startLap(at: Double) {
        this.at = at
        furthest = at
        coveredM = 0.0
        fromM = at
        toM = at
        lapDone = false
    }

    /// Sets [at], reading a closed line's last stretch as the approach to its
    /// start until most of it is run.
    private fun place(alongM: Double) {
        at = alongM
        if (!line.closed || coveredMost) return
        if (sense > 0 && line.totalM - alongM < zoneM) at = alongM - line.totalM
        if (sense < 0 && alongM < zoneM) at = alongM + line.totalM
    }

    private fun track(p: LatLng, stepM: Double, offRouteM: Double) {
        val reach = stepM + RouteFollow.WINDOW_M
        val near = line.bestBetween(
            p,
            at - reach,
            at + reach,
            if (held) at else at + sense * stepM,
            sense,
            RouteFollow.AHEAD_BIAS_PER_M,
            if (directionKnown) RouteFollow.BEHIND_BIAS_PER_M else RouteFollow.AHEAD_BIAS_PER_M,
        )
        if (near != null && near.offM <= RouteFollow.ON_ROUTE_M) {
            wrongForM = if (near.offM > offRouteM + RouteFollow.WRONG_STRETCH_M) wrongForM + stepM else 0.0
            if (wrongForM >= RouteFollow.WRONG_STRETCH_FOR_M && refit(p)) return
            held = false
            heldForM = 0.0
            moveTo(near.alongM)
            val backM = (furthest - at) * sense
            val limit = if (directionKnown) RouteFollow.TURN_BACK_M else RouteFollow.DIRECTION_M
            if (backM >= limit && !refit(p)) furthest = at
            return
        }
        heldForM += stepM
        if (offRouteM <= RouteFollow.ON_ROUTE_M && refit(p)) return
        // Leaving a line before moving along it was only passing by.
        if (!directionKnown && offRouteM > RouteFollow.ON_ROUTE_M) joined = false else held = true
    }

    private fun moveTo(alongM: Double) {
        val totalM = line.totalM
        at = alongM
        if (alongM > toM) {
            coveredM += alongM - toM
            toM = alongM
        } else if (alongM < fromM) {
            coveredM += fromM - alongM
            fromM = alongM
        }
        if ((alongM - furthest) * sense > 0) furthest = alongM
        if (!directionKnown) {
            val start = if (sense > 0) fromM else toM
            if ((alongM - start) * sense >= RouteFollow.DIRECTION_M) directionKnown = true
        }
        if (!directionKnown) return
        if (!lapDone && leftM <= RouteFollow.END_M && coveredMost) lapDone = true
        if (line.closed && leftM <= 0) {
            val shift = -sense * totalM
            if (lapDone) {
                lap += 1
                startLap(alongM + shift)
            } else {
                at += shift
                furthest += shift
                fromM += shift
                toM += shift
            }
        }
    }

    /// Looks for the runner over the whole line again. False when nothing fits.
    private fun refit(p: LatLng): Boolean {
        val totalM = line.totalM
        val closed = line.closed
        val expected = at + sense * heldForM
        val fit = fit(p) { u -> line.apartM(u, expected) } ?: return false
        val (fitAlongM, fitSense) = fit
        val turned = fitSense != sense
        // Finished: only setting off round the line again brings the route back.
        if (complete) {
            val fromStartM = if (fitSense > 0) fitAlongM else totalM - fitAlongM
            if (!closed || fromStartM > zoneM) return false
        }
        val jumpM = fitAlongM - at
        val pastTheEnd = closed && !turned && jumpM * sense < -totalM / 2 && coveredMost
        held = false
        heldForM = 0.0
        wrongForM = 0.0
        sense = fitSense
        directionKnown = true
        if (lapDone || pastTheEnd) {
            lap += 1
            startLap(fitAlongM)
            return true
        }
        place(fitAlongM)
        val shift = at - fitAlongM
        furthest = at
        if (fitAlongM >= fromM && fitAlongM <= toM) {
            fromM += shift
            toM += shift
        } else {
            fromM = at
            toM = at
        }
        return true
    }

    /// The stretch of line the runner's last few tens of metres fit, and the
    /// way they covered it, as (along, sense): both ends of that stretch on
    /// the line, with as much ground between them along it as the runner made.
    /// Where two stretches fit, as on the two legs of an out-and-back, the one
    /// that does not need the runner to have turned round wins, then the
    /// nearer to where [awayM] says they should be.
    private fun fit(p: LatLng, awayM: (Double) -> Double): Pair<Double, Int>? {
        var q: LatLng? = null
        var chordM = 0.0
        var ranM = 0.0
        var i = trail.size - 1
        while (i >= 0 && q == null) {
            ranM += RouteFollow.metresBetween(trail[i], trail.getOrNull(i + 1) ?: p)
            chordM = RouteFollow.metresBetween(trail[i], p)
            if (chordM >= RouteFollow.FIT_CHORD_M && trail.size - i > RouteFollow.FIT_STEPS) q = trail[i]
            i--
        }
        // Wandering about on the spot is not a direction.
        val from = q
        if (from == null || ranM > chordM * RouteFollow.FIT_MAX_WANDER) return null
        var found: Pair<Double, Int>? = null
        var bestCost = Double.POSITIVE_INFINITY
        val reach = chordM * RouteFollow.FIT_MAX_STRETCH
        for (pass in line.passes(p)) {
            val before = line.bestBetween(
                from,
                pass.alongM - reach,
                pass.alongM + reach,
                pass.alongM,
                1,
                RouteFollow.AHEAD_BIAS_PER_M,
                RouteFollow.AHEAD_BIAS_PER_M,
            )
            if (before == null || before.offM > RouteFollow.ON_ROUTE_M) continue
            val alongM = pass.alongM - before.alongM
            if (abs(alongM) < chordM * RouteFollow.FIT_ALONG_RATIO) continue
            val fitSense = if (alongM > 0) 1 else -1
            val cost = pass.offM +
                before.offM +
                min(RouteFollow.FIT_MAX_BIAS_M, awayM(pass.alongM) * RouteFollow.AHEAD_BIAS_PER_M) +
                (if (fitSense == sense) 0.0 else RouteFollow.REVERSAL_COST_M)
            if (cost < bestCost) {
                bestCost = cost
                found = Pair(pass.alongM, fitSense)
            }
        }
        return found
    }
}
