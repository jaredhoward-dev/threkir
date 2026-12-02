package com.runapp.watchwear

import kotlin.math.ln
import kotlin.math.min
import kotlin.math.pow

/// The physics check `segment-match` applies to a catalogue effort the
/// matcher timed before it writes one (issue #1455, decisions § 2616): a
/// one-way port of `globalSegmentEffortPhysicsRefusal` and
/// `effortWorldBestSeconds` in the `segments` pair
/// (`apps/mobile_android/lib/segments.dart`, `apps/web/src/lib/segments/segments.ts`,
/// which documents the rule), held case for case to
/// `fixtures/segment_effort_physics_cases.json` by `EffortPhysicsTest`. The
/// live course timer runs it on each lap it would finish, so the wrist never
/// says "Finished!" for an effort the board refuses (decisions § 2707).

/// The men's world bests the on-foot check is anchored to, as
/// `(distanceM, seconds)`: `EFFORT_WORLD_BESTS` / `kEffortWorldBests`.
val EFFORT_WORLD_BESTS: List<Pair<Double, Double>> = listOf(
    800.0 to 100.91,
    1000.0 to 131.96,
    1500.0 to 206.0,
    5000.0 to 755.0,
    10000.0 to 1571.0,
    21097.5 to 3450.0,
    42195.0 to 7170.0,
)

const val EFFORT_WORLD_BEST_MARGIN = 0.05
const val EFFORT_WORLD_BEST_MIN_DISTANCE_M = 400.0
const val EFFORT_SPRINT_CEILING_FOOT_MPS = 11.0
const val EFFORT_SPRINT_CEILING_CYCLE_MPS = 25.0
const val EFFORT_SUSTAINED_WINDOW_S = 30.0
const val EFFORT_TELEPORT_MIN_JUMP_M = 100.0
const val EFFORT_TELEPORT_MPS = 50.0

/// Why the physics check refused an effort; [wire] is the web's string.
enum class EffortPhysicsRefusal(val wire: String) {
    MOCKED_LOCATION("mocked_location"),
    TELEPORT("teleport"),
    OVER_SPRINT_CEILING("over_sprint_ceiling"),
    BEATS_WORLD_BEST("beats_world_best"),
}

/// One stored fix as the check reads it: [tMs] its stored `ts`, [mocked] and
/// [offTrack] as the track file writes them. An off-track fix counts only for
/// the mocked stretch, as the server's `trackLine` leaves it out of the rest.
data class EffortFix(
    val lat: Double,
    val lng: Double,
    val tMs: Double,
    val mocked: Boolean = false,
    val offTrack: Boolean = false,
)

/// The world-best time for [distanceM] on foot, or null below
/// [EFFORT_WORLD_BEST_MIN_DISTANCE_M]: a power law between the two records
/// either side, the last pair extended past the marathon.
fun effortWorldBestSeconds(distanceM: Double): Double? {
    if (!distanceM.isFinite() || !(distanceM >= EFFORT_WORLD_BEST_MIN_DISTANCE_M)) return null
    val table = EFFORT_WORLD_BESTS
    var i = 0
    while (i < table.size - 2 && distanceM > table[i + 1].first) i++
    val (d1, t1) = table[i]
    val (d2, t2) = table[i + 1]
    val k = ln(t2 / t1) / ln(d2 / d1)
    return t1 * (distanceM / d1).pow(k)
}

private fun isLoneSpike(raw: List<EffortFix>, k: Int): Boolean {
    if (k == 0 || k == raw.size - 1) return false
    val a = raw[k - 1]
    val b = raw[k]
    val c = raw[k + 1]
    val out = courseHaversineM(a.lat, a.lng, b.lat, b.lng)
    val back = courseHaversineM(b.lat, b.lng, c.lat, c.lng)
    return out >= EFFORT_TELEPORT_MIN_JUMP_M &&
        back >= EFFORT_TELEPORT_MIN_JUMP_M &&
        courseHaversineM(a.lat, a.lng, c.lat, c.lng) < min(out, back) / 2
}

/// A fix stored `mocked` from the last fix at or before [startMs] to the
/// first at or after [endMs], over every stored fix (off-track ones too).
private fun stretchHasMockedFix(track: List<EffortFix>, startMs: Double, endMs: Double): Boolean {
    if (track.none { it.mocked }) return false
    val timed = track.filter { it.tMs.isFinite() }
    var lo = 0
    while (lo + 1 < timed.size && timed[lo + 1].tMs <= startMs) lo++
    var hi = lo
    while (hi + 1 < timed.size && timed[hi].tMs < endMs) hi++
    for (k in lo..hi) if (k < timed.size && timed[k].mocked) return true
    return false
}

/// Whether an effort the matcher timed from [startMs] for [timeSeconds] over
/// [track] is physically possible for [activityType] (`runs.activity_type`;
/// only `cycle` is held to the ride ceiling and spared the world best), and
/// if not, why. [segmentDistanceM] is the catalogue segment's stored length.
fun effortPhysicsRefusal(
    track: List<EffortFix>,
    startMs: Double,
    timeSeconds: Double,
    segmentDistanceM: Double?,
    activityType: String?,
): EffortPhysicsRefusal? {
    val cycle = activityType == "cycle"
    val endMs = startMs + timeSeconds * 1000
    val ceiling = if (cycle) EFFORT_SPRINT_CEILING_CYCLE_MPS else EFFORT_SPRINT_CEILING_FOOT_MPS

    if (endMs.isFinite() && stretchHasMockedFix(track, startMs, endMs)) {
        return EffortPhysicsRefusal.MOCKED_LOCATION
    }

    val raw = track.filter { !it.offTrack && it.tMs.isFinite() && it.lat.isFinite() && it.lng.isFinite() }
    // A lone out-and-back spike is dropped before either check.
    val fixes = raw.filterIndexed { k, _ -> !isLoneSpike(raw, k) }
    if (endMs.isFinite()) {
        var lo = 0
        while (lo + 1 < fixes.size && fixes[lo + 1].tMs <= startMs) lo++
        var hi = lo
        while (hi + 1 < fixes.size && fixes[hi].tMs < endMs) hi++

        for (i in lo until hi) {
            val a = fixes[i]
            val b = fixes[i + 1]
            val d = courseHaversineM(a.lat, a.lng, b.lat, b.lng)
            val dtS = (b.tMs - a.tMs) / 1000
            if (d >= EFFORT_TELEPORT_MIN_JUMP_M && (dtS <= 0 || d / dtS > EFFORT_TELEPORT_MPS)) {
                return EffortPhysicsRefusal.TELEPORT
            }
        }

        var j = lo
        for (i in lo until hi) {
            if (j < i) j = i
            while (j < hi && fixes[j].tMs - fixes[i].tMs < EFFORT_SUSTAINED_WINDOW_S * 1000) j++
            val dtS = (fixes[j].tMs - fixes[i].tMs) / 1000
            if (dtS < EFFORT_SUSTAINED_WINDOW_S) break
            val d = courseHaversineM(fixes[i].lat, fixes[i].lng, fixes[j].lat, fixes[j].lng)
            if (d / dtS > ceiling) return EffortPhysicsRefusal.OVER_SPRINT_CEILING
        }
    }

    if (segmentDistanceM != null && timeSeconds > 0 && segmentDistanceM / timeSeconds > ceiling) {
        return EffortPhysicsRefusal.OVER_SPRINT_CEILING
    }
    if (!cycle && segmentDistanceM != null && timeSeconds > 0) {
        val best = effortWorldBestSeconds(segmentDistanceM)
        if (best != null &&
            segmentDistanceM / timeSeconds > (segmentDistanceM / best) * (1 + EFFORT_WORLD_BEST_MARGIN)
        ) {
            return EffortPhysicsRefusal.BEATS_WORLD_BEST
        }
    }
    return null
}
