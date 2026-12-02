package com.runapp.watchwear

import kotlin.math.abs
import kotlin.math.max

/// What the live course timer needs of a park course: its catalogue
/// segment's stored length and start and end lines, and the course's ordered
/// checkpoints.
data class CourseTimingSpec(
    val distanceM: Double,
    val startGate: Gate,
    val endGate: Gate,
    val checkpoints: List<GatePoint> = emptyList(),
    /// The course line, which the missed-checkpoint warning follows the
    /// runner along ([CourseLinePlacer]). Empty: only the finish-box entry
    /// can warn.
    val line: List<GatePoint> = emptyList(),
)

/// Course timing constants: the `segments` pair's
/// `GLOBAL_SEGMENT_BOX_SLACK_M`, `GLOBAL_SEGMENT_FINISH_MAX_GAP_S`, the two
/// `GLOBAL_SEGMENT_GAP_SPEED_*`, the 25 % length guard and the checkpoint
/// match tolerance (decisions § 2589).
const val COURSE_BOX_SLACK_M = 5.0
const val COURSE_FINISH_MAX_GAP_S = 300.0
const val COURSE_GAP_SPEED_MIN = 0.4
const val COURSE_GAP_SPEED_MAX = 1.5
const val COURSE_LENGTH_TOLERANCE = 0.25
const val COURSE_CHECKPOINT_TOLERANCE_M = 35.0

/// Line fixes the timer keeps before the earliest start that can still
/// finish, so the physics check reads the fixes either side of it as the
/// server does (a lone spike is judged by its neighbours), and how many
/// fixes may arrive between trims while a lap is being timed.
private const val HISTORY_CONTEXT_FIXES = 4
private const val HISTORY_TRIM_EVERY = 600

/// What one fix did to the course timing.
sealed interface CourseEvent {
    /// The runner left the start box going forward with no lap being timed:
    /// "Timing started".
    data class Started(val atMs: Double) : CourseEvent

    /// The runner entered the finish box having passed every checkpoint in
    /// order, within the length guard: "Finished! 8:42:10". Every complete
    /// lap finishes; the board keeps the fastest.
    data class Finished(val startMs: Double, val endMs: Double) : CourseEvent {
        val elapsedS: Double get() = (endMs - startMs) / 1000.0
    }

    /// The matcher timed this lap, but the effort the board keeps (the
    /// fastest lap so far) fails the physics check `segment-match` applies
    /// before it writes one, so the board gets no time: "This won't count as
    /// a course time." (decisions § 2616, § 2707).
    data class Refused(val startMs: Double, val endMs: Double, val reason: EffortPhysicsRefusal) : CourseEvent

    /// Timing, and the lap followed passed checkpoint [number] of [count]
    /// in order: "Checkpoint 2 of 6". Several on one fix say only the last.
    data class Checkpoint(val number: Int, val count: Int) : CourseEvent

    /// Timing, and the runner got past checkpoint [number] without passing
    /// it, or entered the finish box without it: "Missed checkpoint 3. Go
    /// back to it, or this run won't count." Said once per checkpoint
    /// (decisions § 2642).
    data class MissedCheckpoint(val number: Int, val count: Int) : CourseEvent
}

/// Times a park course live, fix by fix, by the server matcher's rule
/// (matcher version 4, decisions § 2589): the clock starts when the run
/// leaves the start box going forward and stops when it next enters the
/// finish box, with the covered distance within 25 % of the course and every
/// checkpoint passed in order between the two; 5 m of GPS slack on a
/// recording begun on the line or ended short of the box; a gap of up to
/// 5 minutes across the finish when crossed at the runner's own pace; every
/// lap a candidate. A one-way streaming port of `_scoreByGates` in the
/// `segments` pair (`apps/mobile_android/lib/segments.dart`), held to
/// `fixtures/park_course_runs.json` by `LiveCourseTimerTest`: the fastest lap
/// this timer finishes is the matcher's effort, to the millisecond.
///
/// Each lap it would finish is then held to the physics check the server
/// applies before it writes an effort ([effortPhysicsRefusal], over every
/// fix offered, off-track and mocked ones included, as the track file
/// stores them), with [activityType] the recording's `runs.activity_type`:
/// when the board's effort fails it, the lap is [CourseEvent.Refused], never
/// "Finished!" (decisions § 2707).
///
/// The watch's cue only; the time on the board is still the server's, from
/// the uploaded track. Not thread-safe: feed it from one place.
class LiveCourseTimer(private val spec: CourseTimingSpec, private val activityType: String? = null) {
    private val len = spec.distanceM
    private val minCovered = len * (1 - COURSE_LENGTH_TOLERANCE)
    private val maxCovered = len * (1 + COURSE_LENGTH_TOLERANCE)

    val usable: Boolean = len.isFinite() && len > 0.0 &&
        gateUsable(spec.startGate) && gateUsable(spec.endGate)

    private val edges = gateTimingEdges(spec.startGate, spec.endGate)
    private val exit = edges.startExit
    private val entry = edges.finishEntry
    private val startDetector = GateCrossingDetector(exit)
    private val endDetector = GateCrossingDetector(entry)
    private val chained = edges.layout == GateBoxLayout.APART && linesChain(spec.startGate, spec.endGate)

    private class Pending(
        val crossing: GateCrossing,
        /// The distance covered at the accepted fix before the crossing,
        /// where the course line placer opens (the crossing's own for a
        /// start at the recording's first fix).
        val fromCoveredM: Double = crossing.coveredM,
        /// The accepted fix it opened on, counted from 1.
        val openedAt: Long = 0,
    ) {
        /// Index of the next checkpoint still to pass.
        var cursor = 0

        /// [cursor] as it stood at the first fix of the stretch the recording
        /// ends in (the finish box and its slack), for [settle].
        var tailCursor: Int? = null
    }

    private class Gap(val fromCoveredM: Double, val fromMs: Double, val gapS: Double, val valid: Boolean)

    private var pending = mutableListOf<Pending>()
    private var accepted = false
    private var prevMs = Double.NEGATIVE_INFINITY
    private var prevCoveredM = 0.0
    private var lastLat = Double.NaN
    private var lastLng = Double.NaN
    private var coveredM = 0.0
    private var anyFix = false
    private var acceptedFixes = 0L

    /// Fixes since the last accepted one (that one first): a start opened at
    /// a fix counts checkpoints from the accepted fix before it.
    private val sinceAccepted = mutableListOf<LineFix>()

    /// A fix of the line and the distance covered at it, summed over every
    /// fix as the attempt diagnosis sums it (decisions § 2648).
    private class LineFix(val lat: Double, val lng: Double, val coveredM: Double)

    private var tailOpen = false
    private var tailCoveredM = 0.0
    private var tailMs = Double.NaN
    private var tailGap = Gap(0.0, Double.NaN, 0.0, false)
    private var prevEntry = GateProjection(Double.NaN, Double.NaN)

    private class Lap(val startMs: Double, val endMs: Double, val refusal: EffortPhysicsRefusal?)

    /// Every lap the matcher timed, refused or not, in order.
    private val laps = mutableListOf<Lap>()
    private val finishes = mutableListOf<CourseEvent.Finished>()

    /// The fixes offered, as the track file stores them, for the physics
    /// check: trimmed to the earliest start that can still finish.
    private val history = mutableListOf<EffortFix>()
    private var trimAtSize = HISTORY_TRIM_EVERY

    /// The lap the checkpoint and missed-checkpoint cues follow: the newest
    /// start, the one the matcher would time, and only before the first
    /// finish (decisions § 2646).
    private var followed: Pending? = null
    private var followSuspended: Pending? = null
    private var placer: CourseLinePlacer? = null
    private var announced = 0
    private var missedWarned = 0
    private var openCoveredM = 0.0
    private val finishesThroughStartExit = edges.layout == GateBoxLayout.SHARED &&
        bearingDelta(spec.startGate.bearingDeg, spec.endGate.bearingDeg) > 90.0

    /// The checkpoint the runner got past without passing, 1-based, while
    /// it is still not passed; null otherwise. Passing it clears it.
    val missedCheckpoint: Int?
        get() {
            val p = followed ?: return null
            return if (missedWarned > p.cursor) missedWarned else null
        }

    /// Every lap said "Finished!" so far, in order.
    val finished: List<CourseEvent.Finished> get() = finishes.toList()

    private val boardLap: Lap? get() = laps.minByOrNull { it.endMs - it.startMs }

    /// The fastest lap the matcher timed, when it passes the physics check:
    /// the time the board will show. Null when there is none, or when it is
    /// refused ([refusal]).
    val best: CourseEvent.Finished?
        get() = boardLap?.takeIf { it.refusal == null }?.let { CourseEvent.Finished(it.startMs, it.endMs) }

    /// Why the board will get no time from this run although the matcher
    /// timed a lap: its fastest lap's physics refusal. Null otherwise.
    val refusal: EffortPhysicsRefusal? get() = boardLap?.refusal

    /// Whether a lap is being timed: a start is open.
    val timing: Boolean get() = pending.isNotEmpty()

    private fun advance(p: Pending, lat: Double, lng: Double) {
        val cps = spec.checkpoints
        while (p.cursor < cps.size &&
            courseHaversineM(lat, lng, cps[p.cursor].lat, cps[p.cursor].lng) <= COURSE_CHECKPOINT_TOLERANCE_M
        ) {
            p.cursor++
        }
    }

    private fun passed(cursor: Int?): Boolean = cursor != null && cursor >= spec.checkpoints.size

    /// Offer one fix: [tMs] epoch milliseconds, [mocked] and [offTrack] as
    /// the track file stores it. An off-track fix is read by the physics
    /// check alone, as the server leaves it out of the line it times. Returns
    /// what it did, in order (a chained loop's finish can open the next lap
    /// on the same fix, which is not announced as a start).
    fun offer(
        lat: Double,
        lng: Double,
        tMs: Double,
        mocked: Boolean = false,
        offTrack: Boolean = false,
    ): List<CourseEvent> {
        if (!usable || !tMs.isFinite()) return emptyList()
        history.add(EffortFix(lat, lng, tMs, mocked, offTrack))
        if (offTrack || !lat.isFinite() || !lng.isFinite()) return emptyList()
        if (anyFix) coveredM += courseHaversineM(lastLat, lastLng, lat, lng)
        anyFix = true
        lastLat = lat
        lastLng = lng
        for (p in pending) advance(p, lat, lng)
        sinceAccepted.add(LineFix(lat, lng, coveredM))
        if (tMs <= prevMs) return emptyList()

        val wasTiming = pending.isNotEmpty()
        val events = mutableListOf<CourseEvent>()
        val fix = GateFix(lat = lat, lng = lng, tMs = tMs, coveredM = coveredM)
        val endCrossing = endDetector.offer(fix)
        val startCrossing = startDetector.offer(fix)

        val gap = Gap(prevCoveredM, prevMs, (tMs - prevMs) / 1000.0, accepted)
        val inFinish = gateProjection(entry, lat, lng)
        if (inFinish.s >= -COURSE_BOX_SLACK_M && inFinish.s <= edges.depthM && abs(inFinish.u) <= entry.halfWidthM) {
            if (!tailOpen) {
                tailOpen = true
                tailCoveredM = coveredM
                tailMs = tMs
                tailGap = gap
                for (p in pending) p.tailCursor = p.cursor
            }
        } else {
            tailOpen = false
        }

        val entered: GateCrossing? = when {
            endCrossing != null && endCrossing.direction == GateDirection.FORWARD -> endCrossing
            gap.gapS > GATE_REJECT_GAP_S && gap.gapS <= COURSE_FINISH_MAX_GAP_S ->
                enteredAcrossGap(prevEntry, inFinish, fix, pending.lastOrNull())
            else -> null
        }
        // The finish as the attempt card reads it (`attemptFinishEntry`,
        // decisions § 2648), for the missed-checkpoint warning: a forward
        // crossing of the finish edge, or the lane reached across a gap the
        // line rule refuses; the distance at the edge.
        val finishEntryM: Double? = when {
            endCrossing != null && endCrossing.direction == GateDirection.FORWARD -> endCrossing.coveredM
            accepted && gap.gapS > GATE_REJECT_GAP_S && intoFinishLane(prevEntry, inFinish) ->
                max(prevCoveredM, coveredM - inFinish.s)
            else -> null
        }
        prevEntry = inFinish
        acceptedFixes++

        var closedBy: GateCrossing? = null
        if (entered != null) {
            val chosen = pick(entered.coveredM, entered.tMs, gap, coveredM) { it.cursor }
            if (chosen != null) {
                events.add(lapDone(chosen.crossing.tMs, entered.tMs))
                pending = mutableListOf()
                closedBy = entered
            }
        }
        if (closedBy != null && chained) pending.add(open(closedBy))
        if (startCrossing != null && startCrossing.direction == GateDirection.FORWARD &&
            (closedBy == null || startCrossing.tMs >= closedBy.tMs)
        ) {
            pending.add(open(startCrossing))
        } else if (!accepted) {
            val atStart = gateProjection(exit, lat, lng)
            if (atStart.s >= 0.0 && atStart.s <= COURSE_BOX_SLACK_M && abs(atStart.u) <= exit.halfWidthM) {
                val p = Pending(
                    GateCrossing(
                        direction = GateDirection.FORWARD,
                        fraction = 0.0,
                        tMs = tMs,
                        coveredM = coveredM,
                        offsetM = atStart.u,
                        gapped = false,
                    ),
                    openedAt = acceptedFixes,
                )
                advance(p, lat, lng)
                pending.add(p)
            }
        }
        if (closedBy == null && !wasTiming && pending.isNotEmpty()) {
            events.add(CourseEvent.Started(pending.first().crossing.tMs))
        }
        if (startCrossing != null && startCrossing.direction == GateDirection.BACKWARD &&
            !finishesThroughStartExit && followed != null
        ) {
            followSuspended = followed
        }
        follow(if (closedBy == null) finishEntryM else null, events)

        accepted = true
        prevMs = tMs
        prevCoveredM = coveredM
        sinceAccepted.clear()
        sinceAccepted.add(LineFix(lat, lng, coveredM))
        trimHistory(force = pending.isEmpty() || closedBy != null)
        return events
    }

    /// A lap the matcher times, from [startMs] to [endMs]: "Finished!" when
    /// the board's effort (the fastest lap, this one included) passes the
    /// physics check, [CourseEvent.Refused] when it does not.
    private fun lapDone(startMs: Double, endMs: Double): CourseEvent {
        val refusal = effortPhysicsRefusal(history, startMs, (endMs - startMs) / 1000.0, len, activityType)
        laps.add(Lap(startMs, endMs, refusal))
        val board = boardLap!!.refusal ?: return CourseEvent.Finished(startMs, endMs).also { finishes.add(it) }
        return CourseEvent.Refused(startMs, endMs, board)
    }

    /// Drops the fixes no later lap can read: those before the earliest start
    /// still within the length guard of any finish to come, less
    /// [HISTORY_CONTEXT_FIXES] line fixes. Walked when nothing is being timed
    /// (a few fixes) or a lap closed, else every [HISTORY_TRIM_EVERY] fixes.
    private fun trimHistory(force: Boolean) {
        if (!force && history.size < trimAtSize) return
        val reach = if (tailOpen) minOf(tailCoveredM, coveredM) else coveredM
        val from = pending.filter { reach - it.crossing.coveredM <= maxCovered }.minOfOrNull { it.crossing.tMs }
            ?: Double.POSITIVE_INFINITY
        var i = history.size - 1
        while (i >= 0 && (history[i].offTrack || history[i].tMs > from)) i--
        var kept = 0
        while (i > 0 && kept < HISTORY_CONTEXT_FIXES) {
            i--
            if (!history[i].offTrack) kept++
        }
        if (i > 0) history.subList(0, i).clear()
        trimAtSize = history.size + HISTORY_TRIM_EVERY
    }

    /// The checkpoint cues for the followed lap, after this fix's start and
    /// finish: a port of the phone's `LiveCourseTracker._follow` /
    /// `_watchForMissed` (decisions § 2642, § 2648). Every fix of the line is
    /// placed, the ones the timer skips (a repeated timestamp) included, from
    /// the fix before the start crossing, and the length guard is measured
    /// from the interpolated start crossing to the finish entry.
    private fun follow(finishEntryM: Double?, events: MutableList<CourseEvent>) {
        val cps = spec.checkpoints
        if (laps.isNotEmpty() || cps.isEmpty()) {
            followed = null
            return
        }
        val newest = pending.lastOrNull()
        if (newest == null || newest === followSuspended) {
            followed = null
            return
        }
        if (newest !== followed) {
            followed = newest
            followSuspended = null
            announced = 0
            missedWarned = 0
            openCoveredM = newest.crossing.coveredM
            placer = CourseLinePlacer.of(spec.line, cps, newest.fromCoveredM)
            // Opened on this fix: from the fix before the crossing on.
            val fixes = if (newest.openedAt == acceptedFixes) sinceAccepted else sinceAccepted.drop(1)
            for (f in fixes) placer?.place(f.lat, f.lng, f.coveredM)
        } else {
            for (f in sinceAccepted.drop(1)) placer?.place(f.lat, f.lng, f.coveredM)
        }
        val p = newest
        if (p.cursor > announced) {
            announced = p.cursor
            events.add(CourseEvent.Checkpoint(p.cursor, cps.size))
        }
        val entered = finishEntryM != null && finishEntryM - openCoveredM >= minCovered
        if (p.cursor >= cps.size || p.cursor + 1 <= missedWarned) return
        val beyond = placer?.let { it.furthestM > it.checkpointAlongM(p.cursor) + COURSE_CHECKPOINT_TOLERANCE_M } ?: false
        if (entered || beyond) {
            missedWarned = p.cursor + 1
            events.add(CourseEvent.MissedCheckpoint(p.cursor + 1, cps.size))
        }
    }

    /// The recording stopped. One that ends in the finish box, or 5 m short
    /// of it, without having entered finishes where its last stretch there
    /// began. Returns that finish ([CourseEvent.Finished], or
    /// [CourseEvent.Refused] when the physics check refuses the board's
    /// effort), if any; nothing is offered after.
    fun settle(): CourseEvent? {
        if (!usable || !tailOpen || pending.isEmpty()) return null
        val chosen = pick(tailCoveredM, tailMs, tailGap, tailCoveredM) { it.tailCursor } ?: return null
        val done = lapDone(chosen.crossing.tMs, tailMs)
        tailOpen = false
        pending = mutableListOf()
        return done
    }

    /// A start at the current fix: checkpoints count from the accepted fix
    /// before it.
    private fun open(crossing: GateCrossing): Pending {
        val p = Pending(crossing, prevCoveredM, acceptedFixes)
        for (pt in sinceAccepted) advance(p, pt.lat, pt.lng)
        return p
    }

    private fun pick(
        endCoveredM: Double,
        endMs: Double,
        gap: Gap,
        toCoveredM: Double,
        cursorOf: (Pending) -> Int?,
    ): Pending? {
        pending = pending.filter { endCoveredM - it.crossing.coveredM <= maxCovered }.toMutableList()
        var picked: Pending? = null
        for (s in pending) {
            if (endCoveredM - s.crossing.coveredM < minCovered) continue
            if (!(endMs > s.crossing.tMs)) continue
            if (gap.gapS > GATE_REJECT_GAP_S && !plausibleGap(s, gap, toCoveredM)) continue
            if (!passed(cursorOf(s))) continue
            picked = s
        }
        return picked
    }

    /// `_intoFinishLane`: outside the finish lane before, at or past the edge
    /// within it now.
    private fun intoFinishLane(prev: GateProjection, cur: GateProjection): Boolean =
        (prev.s < 0.0 || abs(prev.u) > entry.halfWidthM) && cur.s >= 0.0 && abs(cur.u) <= entry.halfWidthM

    private fun plausibleGap(start: Pending, gap: Gap, toCoveredM: Double): Boolean {
        if (gap.gapS > COURSE_FINISH_MAX_GAP_S || !gap.valid) return false
        val soFarS = (gap.fromMs - start.crossing.tMs) / 1000.0
        val soFarM = gap.fromCoveredM - start.crossing.coveredM
        if (!(soFarS > 0.0) || !(soFarM > 0.0)) return false
        val avg = soFarM / soFarS
        val across = (toCoveredM - gap.fromCoveredM) / gap.gapS
        return across >= COURSE_GAP_SPEED_MIN * avg && across <= COURSE_GAP_SPEED_MAX * avg
    }

    private fun enteredAcrossGap(
        prev: GateProjection,
        cur: GateProjection,
        fix: GateFix,
        since: Pending?,
    ): GateCrossing? {
        if (since == null ||
            !(prev.s < 0.0 || abs(prev.u) > entry.halfWidthM) ||
            cur.s < 0.0 ||
            abs(cur.u) > entry.halfWidthM
        ) {
            return null
        }
        val paceS = (prevMs - since.crossing.tMs) / 1000.0
        val paceM = prevCoveredM - since.crossing.coveredM
        if (!(paceS > 0.0) || !(paceM > 0.0)) return null
        val backS = cur.s / (paceM / paceS)
        val tMs = max(prevMs, fix.tMs - backS * 1000.0)
        return GateCrossing(
            direction = GateDirection.FORWARD,
            fraction = (tMs - prevMs) / (fix.tMs - prevMs),
            tMs = tMs,
            coveredM = max(prevCoveredM, fix.coveredM - cur.s),
            offsetM = cur.u,
            gapped = true,
        )
    }
}

/// A course time as the runner reads it: whole seconds, "8:42:10" from an
/// hour, "16:05" under one.
fun formatCourseTime(elapsedS: Double): String {
    val total = Math.round(elapsedS.coerceAtLeast(0.0))
    val h = total / 3600
    val m = (total % 3600) / 60
    val sec = total % 60
    return if (h > 0) {
        String.format(java.util.Locale.ROOT, "%d:%02d:%02d", h, m, sec)
    } else {
        String.format(java.util.Locale.ROOT, "%d:%02d", m, sec)
    }
}

/// What the running screen and the summary say about the course: "Timing
/// started" until a lap finishes, then "Finished!" with the FASTEST lap's
/// time, the one the board keeps, for the rest of the run ("Finished! Best
/// 21:42" once there is more than one). Each lap is still announced with its
/// own time as it finishes. Before the first finish it says the last
/// checkpoint passed ("Checkpoint 2 of 6"), and a missed one while it is
/// still missed (decisions § 2646). [refused]: the board's effort failed the
/// physics check, so it says the phone's "This won't count as a course
/// time." until a faster lap passes it (decisions § 2707). Null before the
/// first start.
data class CourseCueView(
    val finishedS: Double?,
    val laps: Int = 0,
    val checkpoint: Int? = null,
    val checkpointCount: Int? = null,
    val missed: Int? = null,
    val refused: Boolean = false,
) {
    /// A lap the matcher timed has closed, counted or refused.
    val closed: Boolean get() = finishedS != null || refused
}

/// The words of [cue], the same ones the running screen, the tile and the
/// phone's park course cue say: "Timing started", "Finished! 21:42", or
/// "Finished! Best 21:42" once more than one lap has finished. [getString] is
/// `Context.getString`, passed in so the tile, the screen and a JVM test
/// share one rule.
fun courseCueLabel(cue: CourseCueView, getString: (Int, Array<out Any>) -> String): String =
    if (cue.refused) getString(R.string.course_refused, emptyArray()) else when (val s = cue.finishedS) {
        null -> when {
            cue.missed != null -> getString(R.string.course_missed_checkpoint, arrayOf(cue.missed))
            cue.checkpoint != null && cue.checkpointCount != null ->
                getString(R.string.course_checkpoint, arrayOf(cue.checkpoint, cue.checkpointCount))
            else -> getString(R.string.course_timing_started, emptyArray())
        }
        else -> getString(
            if (cue.laps > 1) R.string.course_finished_best else R.string.course_finished,
            arrayOf(formatCourseTime(s)),
        )
    }

/// The cue after [events], from [current]. A start after a finish keeps the
/// finish: a loop's next lap must not hide the time the board will show.
/// A missed checkpoint shows until a later checkpoint event passes it; the
/// view model also restates it from [LiveCourseTimer.missedCheckpoint]
/// ([withMissed]), which clears it when the lap restarts.
fun courseCueAfter(current: CourseCueView?, events: List<CourseEvent>): CourseCueView? {
    var cue = current
    for (e in events) {
        cue = when (e) {
            is CourseEvent.Checkpoint ->
                if (cue?.closed == true) cue
                else (cue ?: CourseCueView(finishedS = null)).copy(
                    checkpoint = e.number,
                    checkpointCount = e.count,
                    missed = cue?.missed?.takeIf { it > e.number },
                )
            is CourseEvent.MissedCheckpoint ->
                if (cue?.closed == true) cue
                else (cue ?: CourseCueView(finishedS = null)).copy(missed = e.number, checkpointCount = e.count)
            is CourseEvent.Started -> if (cue?.closed == true) cue else CourseCueView(finishedS = null)
            is CourseEvent.Finished -> {
                val best = cue?.finishedS
                CourseCueView(
                    finishedS = if (best == null) e.elapsedS else minOf(best, e.elapsedS),
                    laps = (cue?.laps ?: 0) + 1,
                )
            }
            is CourseEvent.Refused -> CourseCueView(finishedS = null, laps = (cue?.laps ?: 0) + 1, refused = true)
        }
    }
    return cue
}

/// [cue] with the timer's current missed checkpoint, so going back into the
/// start box and leaving again does not leave an old warning on screen.
fun CourseCueView?.withMissed(missed: Int?): CourseCueView? =
    if (this == null || closed || this.missed == missed) this else copy(missed = missed)

/// The timer for a run on [route] recorded as [activityType]: the course it
/// is, when it is one of [courses] and the timer can time it; null for a
/// saved route, a course no longer offered, or one without a usable pair of
/// lines or a length.
fun courseTimerFor(route: SavedRoute?, courses: List<ParkCourse>, activityType: String?): LiveCourseTimer? {
    val id = route?.courseId ?: return null
    val course = courses.firstOrNull { it.id == id } ?: return null
    return LiveCourseTimer(course.timing, activityType).takeIf { it.usable }
}
