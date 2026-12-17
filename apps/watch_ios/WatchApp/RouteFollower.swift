import Foundation

// Where a runner following a planned line is on it: the model behind "to go",
// the off-route state and the lap count. A one-way port of the web's
// `apps/web/src/lib/routes/route_follow.ts` (Dart twin
// `packages/core_models/lib/src/route_follow.dart`, Wear OS port
// `RouteFollower.kt`), same names, same constants, same order of operations.
// `RouteFollowFixtureTests` replays every case of
// `fixtures/route_follow_cases.json` through it, so a change to the model
// fails there until this file follows. The rules are written down once, in
// docs/features/trail_navigation.md § Where the runner is. Foundation only, so
// the replay also runs on a Mac host.

struct LinePoint: Equatable {
    let lat: Double
    let lng: Double
}

struct LineMatch: Equatable {
    let alongM: Double
    let offM: Double
}

enum RouteDirection: Equatable {
    case forward, reverse, unknown
}

enum RouteState: Equatable {
    case approaching, following, offRoute, complete
}

enum ProgressBasis: Equatable {
    case matched, estimated, held
}

struct WayBack: Equatable {
    let alongM: Double
    let remainingM: Double
    let bearingDeg: Double
    let turnDeg: Double?
}

struct RouteProgress: Equatable {
    let joined: Bool
    let offRouteM: Double
    let alongM: Double?
    let remainingM: Double?
    let direction: RouteDirection
    let lap: Int
    let complete: Bool
    let held: Bool
    let state: RouteState
    let basis: ProgressBasis
    let lapsDone: Int
    let headingDeg: Double?
    let back: WayBack?
}

enum RouteFollow {
    static let onRouteM = 40.0
    static let backOnRouteM = 20.0
    static let wayBackBiasPerM = 0.01
    static let wayBackMaxBiasM = 5.0
    static let creditShownM = 20.0
    static let headingM = 10.0
    static let closedGapM = 50.0
    static let windowM = 50.0
    static let aheadBiasPerM = 0.05
    static let behindBiasPerM = 0.5
    static let maxBiasM = 20.0
    static let sameGroundPerM = 1e-6
    static let startZoneM = 200.0
    static let startZoneFraction = 0.1
    static let directionM = 30.0
    static let turnBackM = 40.0
    static let fitChordM = 35.0
    static let fitSteps = 3
    static let fitMaxWander = 1.5
    static let fitAlongRatio = 0.8
    static let fitMaxStretch = 3.0
    static let reversalCostM = 40.0
    static let fitMaxBiasM = 15.0
    static let wrongStretchM = 15.0
    static let wrongStretchForM = 30.0
    static let passRiseM = 10.0
    static let endM = 20.0
    static let completeFraction = 0.5
    static let nextLapM = 100.0
    static let trailStepM = 3.0
    static let trailPoints = 64
    static let replayBudget = 50_000_000.0

    static let radPerDeg = Double.pi / 180
    static let earthM = 6_371_000.0
    static let mPerDeg = earthM * radPerDeg

    static func foldTurns(_ deg: Double) -> Double {
        deg - 360 * ((deg + 180) / 360).rounded(.down)
    }

    static func lonDeltaDeg(_ fromDeg: Double, _ toDeg: Double) -> Double {
        foldTurns(toDeg - fromDeg)
    }

    static func metresBetween(_ a: LinePoint, _ b: LinePoint) -> Double {
        let dLat = (b.lat - a.lat) * radPerDeg
        let dLng = (b.lng - a.lng) * radPerDeg
        let s1 = sin(dLat / 2)
        let s2 = sin(dLng / 2)
        let h = s1 * s1 + cos(a.lat * radPerDeg) * cos(b.lat * radPerDeg) * s2 * s2
        return 2 * earthM * atan2(h.squareRoot(), (1 - h).squareRoot())
    }

    /// Compass bearing from `a` to `b`, degrees clockwise from north, in [0, 360).
    static func bearingBetween(_ a: LinePoint, _ b: LinePoint) -> Double {
        let lat1 = a.lat * radPerDeg
        let lat2 = b.lat * radPerDeg
        let dLng = lonDeltaDeg(a.lng, b.lng) * radPerDeg
        let y = sin(dLng) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLng)
        return (atan2(y, x) / radPerDeg + 360).truncatingRemainder(dividingBy: 360)
    }

    /// `toDeg` as seen from `fromDeg`, in (-180, 180]: positive is to the right.
    static func turnBetween(_ fromDeg: Double, _ toDeg: Double) -> Double {
        let d = ((toDeg - fromDeg).truncatingRemainder(dividingBy: 360) + 360)
            .truncatingRemainder(dividingBy: 360)
        return d > 180 ? d - 360 : d
    }
}

/// A planned line, measured once so a fix costs arithmetic rather than trigonometry.
final class RouteLine {
    let totalM: Double
    let closed: Bool
    private let points: [LinePoint]
    private let cum: [Double]
    private let mPerLng: [Double]
    private let bx: [Double]
    private let by: [Double]
    private var t = 0.0

    private init(_ points: [LinePoint]) {
        let n = points.count - 1
        var cum = [0.0]
        var mPerLng: [Double] = []
        var bx: [Double] = []
        var by: [Double] = []
        cum.reserveCapacity(n + 1)
        for i in 0..<n {
            let a = points[i]
            let b = points[i + 1]
            cum.append(cum[i] + RouteFollow.metresBetween(a, b))
            let scale = cos(a.lat * RouteFollow.radPerDeg) * RouteFollow.mPerDeg
            mPerLng.append(scale)
            bx.append(RouteFollow.lonDeltaDeg(a.lng, b.lng) * scale)
            by.append((b.lat - a.lat) * RouteFollow.mPerDeg)
        }
        self.points = points
        self.cum = cum
        self.mPerLng = mPerLng
        self.bx = bx
        self.by = by
        totalM = cum[n]
        let gap = RouteFollow.metresBetween(points[0], points[n])
        closed = gap <= RouteFollow.closedGapM && cum[n] > 4 * RouteFollow.closedGapM
    }

    /// Nil for a line with nothing to follow: under two points, no length, or
    /// a non-finite point.
    static func of(_ points: [LinePoint]) -> RouteLine? {
        guard points.count >= 2 else { return nil }
        for p in points where !p.lat.isFinite || !p.lng.isFinite { return nil }
        let line = RouteLine(points)
        return line.totalM > 0 && line.totalM.isFinite ? line : nil
    }

    var segments: Int { points.count - 1 }

    /// Distance from `p` to segment `i`, with its foot held between `tLo` and
    /// `tHi`; leaves the foot in `t`.
    private func offset(_ i: Int, _ p: LinePoint, _ tLo: Double = 0, _ tHi: Double = 1) -> Double {
        let a = points[i]
        let px = RouteFollow.lonDeltaDeg(a.lng, p.lng) * mPerLng[i]
        let py = (p.lat - a.lat) * RouteFollow.mPerDeg
        let sx = bx[i]
        let sy = by[i]
        let lenSq = sx * sx + sy * sy
        let free = lenSq > 0 ? (px * sx + py * sy) / lenSq : 0
        t = min(tHi, max(tLo, free))
        let dx = px - sx * t
        let dy = py - sy * t
        return (dx * dx + dy * dy).squareRoot()
    }

    private func segmentAt(_ alongM: Double) -> Int {
        var lo = 0
        var hi = cum.count - 2
        while lo < hi {
            let mid = (lo + hi) >> 1
            if cum[mid + 1] < alongM { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// The nearest point of the whole line; where two legs lie on the same
    /// ground, the earlier.
    func nearest(_ p: LinePoint) -> LineMatch {
        var alongM = 0.0
        var offM = Double.infinity
        var bestCost = Double.infinity
        for i in bx.indices {
            let d = offset(i, p)
            let at = cum[i] + t * (cum[i + 1] - cum[i])
            let cost = d + at * RouteFollow.sameGroundPerM
            if cost < bestCost {
                bestCost = cost
                offM = d
                alongM = at
            }
        }
        return LineMatch(alongM: alongM, offM: offM)
    }

    /// The nearest point of the whole line, leaning towards `expectedM` where
    /// two stretches are about as near.
    func nearestTo(_ p: LinePoint, expectedM: Double) -> LineMatch {
        var found = LineMatch(alongM: 0, offM: .infinity)
        var bestCost = Double.infinity
        for i in bx.indices {
            let offM = offset(i, p)
            let alongM = cum[i] + t * (cum[i + 1] - cum[i])
            let cost = offM + min(
                RouteFollow.wayBackMaxBiasM,
                apartM(alongM, expectedM) * RouteFollow.wayBackBiasPerM
            )
            if cost < bestCost {
                bestCost = cost
                found = LineMatch(alongM: alongM, offM: offM)
            }
        }
        return found
    }

    /// The best point between `fromM` and `toM`, ranked by distance off the
    /// line plus `aheadPerM` for every metre past `expectedM` in the direction
    /// of `sense` and `behindPerM` for every metre short of it, capped. On a
    /// closed line the range may run past either end, and the answer with it.
    func bestBetween(
        _ p: LinePoint,
        fromM: Double,
        toM: Double,
        expectedM: Double,
        sense: Double,
        aheadPerM: Double,
        behindPerM: Double
    ) -> LineMatch? {
        var found: LineMatch?
        var bestCost = Double.infinity
        let turns = closed ? 1 : 0
        for k in -turns...turns {
            let shift = Double(k) * totalM
            let from = max(0, fromM - shift)
            let to = min(totalM, toM - shift)
            if from > to { continue }
            var i = segmentAt(from)
            while i < bx.count && cum[i] <= to {
                let start = cum[i]
                let len = cum[i + 1] - start
                let tLo = len > 0 ? max(0, (from - start) / len) : 0
                let tHi = len > 0 ? min(1, (to - start) / len) : 0
                let offM = offset(i, p, min(1, tLo), max(0, tHi))
                let alongM = shift + start + t * len
                let gap = (alongM - expectedM) * sense
                let cost = offM + min(
                    RouteFollow.maxBiasM,
                    gap >= 0 ? gap * aheadPerM : -gap * behindPerM
                )
                if cost < bestCost {
                    bestCost = cost
                    found = LineMatch(alongM: alongM, offM: offM)
                }
                i += 1
            }
        }
        return found
    }

    /// Every separate approach of the line to `p` within `onRouteM`, at its
    /// nearest point.
    func passes(_ p: LinePoint) -> [LineMatch] {
        var out: [LineMatch] = []
        var low: LineMatch?
        var high = Double.infinity
        func visit(_ alongM: Double, _ offM: Double) {
            guard let held = low else {
                if offM < high {
                    if offM <= RouteFollow.onRouteM && offM <= high - RouteFollow.passRiseM {
                        low = LineMatch(alongM: alongM, offM: offM)
                    }
                } else {
                    high = offM
                }
                return
            }
            if offM < held.offM {
                low = LineMatch(alongM: alongM, offM: offM)
            } else if offM > held.offM + RouteFollow.passRiseM || offM > RouteFollow.onRouteM {
                out.append(held)
                low = nil
                high = offM
            }
        }
        for i in bx.indices {
            let start = cum[i]
            visit(start, offset(i, p, 0, 0))
            let offM = offset(i, p)
            visit(start + t * (cum[i + 1] - start), offM)
            visit(cum[i + 1], offset(i, p, 1, 1))
        }
        if let low { out.append(low) }
        return out
    }

    /// The shorter way between two positions, round the closure when the line
    /// is closed.
    func apartM(_ a: Double, _ b: Double) -> Double {
        guard closed else { return abs(a - b) }
        let d = abs(a - b).truncatingRemainder(dividingBy: totalM)
        return min(d, totalM - d)
    }

    func pointAt(_ alongM: Double) -> LinePoint {
        let x = min(totalM, max(0, alongM))
        let i = segmentAt(x)
        let a = points[i]
        let b = points[i + 1]
        let len = cum[i + 1] - cum[i]
        let f = len > 0 ? (x - cum[i]) / len : 0
        return LinePoint(
            lat: a.lat + (b.lat - a.lat) * f,
            lng: RouteFollow.foldTurns(a.lng + RouteFollow.lonDeltaDeg(a.lng, b.lng) * f)
        )
    }
}

/// Feeds a stored track to a follower one point at a time, stepping over
/// points so a long run on a detailed line is restored within the budget.
/// `trackPoints` may overstate the points offered: the stride is then longer
/// than it need be, never shorter.
struct RouteReplay {
    let stride: Int
    private var seen = 0
    private var skipped: LinePoint?

    init(trackPoints: Int, segments: Int) {
        let spend = Double(trackPoints) * Double(segments) / RouteFollow.replayBudget
        stride = max(1, Int(spend.rounded(.up)))
    }

    mutating func offer(_ p: LinePoint, to follower: RouteFollower) {
        if seen % stride == 0 {
            follower.update(p)
            skipped = nil
        } else {
            skipped = p
        }
        seen += 1
    }

    /// The run's last point is always fed, so the place restored is where the
    /// run had reached.
    mutating func finish(_ follower: RouteFollower) {
        if let skipped { follower.update(skipped) }
        skipped = nil
    }
}

/// Follows one runner along one line, a fix at a time. Feed it every fix the
/// recording trusts for position, in order; `progress` is the answer after
/// the latest.
final class RouteFollower {
    let line: RouteLine
    private(set) var progress: RouteProgress?
    private var lastFix: LinePoint?
    private var trail: [LinePoint] = []
    private var joined = false
    // Position along the line. Forward it runs up to `totalM`, in reverse down
    // to 0; a closed line joined just short of its own start sits below 0 (or
    // past `totalM` in reverse), so "to go" counts the whole lap still ahead.
    private var at = 0.0
    private var sense = 1.0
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

    init(_ line: RouteLine) {
        self.line = line
    }

    func reset() {
        progress = nil
        lastFix = nil
        trail = []
        joined = false
        startLap(0)
        lap = 1
        held = false
        heldForM = 0
        wrongForM = 0
        sense = 1
        directionKnown = false
        offRoute = false
        creditedM = 0
    }

    /// Rebuilds the state of a run from its recorded line, after the process
    /// that held it died.
    func replay(_ track: [LinePoint]) {
        var replay = RouteReplay(trackPoints: track.count, segments: line.segments)
        for p in track { replay.offer(p, to: self) }
        replay.finish(self)
    }

    /// Nil, and no change, for a fix that is not a position.
    @discardableResult
    func update(_ p: LinePoint) -> RouteProgress? {
        guard p.lat.isFinite, p.lng.isFinite else { return nil }
        let first = lastFix == nil
        let stepM = lastFix.map { max(RouteFollow.metresBetween($0, p), creditedM) } ?? 0
        creditedM = 0
        lastFix = p
        if trail.last.map({ RouteFollow.metresBetween($0, p) >= RouteFollow.trailStepM }) ?? true {
            trail.append(p)
            if trail.count > RouteFollow.trailPoints { trail.removeFirst() }
        }
        let offRouteM = line.nearest(p).offM
        if joined {
            track(p, stepM: stepM, offRouteM: offRouteM)
        } else if offRouteM <= RouteFollow.onRouteM {
            join(p, first: first)
        }
        if !joined || offRouteM <= RouteFollow.backOnRouteM {
            offRoute = false
        } else if offRouteM > RouteFollow.onRouteM {
            offRoute = true
        }
        let latest = snapshot(offRouteM)
        progress = latest
        return latest
    }

    /// Distance the recording counted from a fix it does not trust for
    /// position (weak GPS). The place on the line is not moved: once 20 m has
    /// been credited "to go" comes down by the distance and is marked
    /// estimated, or stays held where nothing says which way along the line
    /// the distance went. The next `update` looks for the runner that much
    /// further afield. Nil before the first fix.
    @discardableResult
    func credit(_ distanceM: Double) -> RouteProgress? {
        guard let latest = progress, distanceM.isFinite, distanceM > 0 else { return progress }
        creditedM += distanceM
        let next = snapshot(latest.offRouteM)
        progress = next
        return next
    }

    private var zoneM: Double {
        min(RouteFollow.startZoneM, line.totalM * RouteFollow.startZoneFraction)
    }

    private var nextLapM: Double {
        min(RouteFollow.nextLapM, line.totalM * RouteFollow.startZoneFraction)
    }

    private var coveredMost: Bool {
        coveredM >= line.totalM * RouteFollow.completeFraction
    }

    private var leftM: Double {
        sense > 0 ? line.totalM - at : at
    }

    private var complete: Bool {
        lapDone || (lap > 1 && coveredM < nextLapM)
    }

    private func snapshot(_ offRouteM: Double) -> RouteProgress {
        let headingDeg = heading()
        guard joined else {
            return RouteProgress(
                joined: false,
                offRouteM: offRouteM,
                alongM: nil,
                remainingM: nil,
                direction: .unknown,
                lap: 1,
                complete: false,
                held: false,
                state: .approaching,
                basis: .held,
                lapsDone: 0,
                headingDeg: headingDeg,
                back: wayBack(expectedM: 0, headingDeg: headingDeg)
            )
        }
        let complete = self.complete
        let state: RouteState = complete ? .complete : offRoute ? .offRoute : .following
        let credited = creditedM >= RouteFollow.creditShownM ? creditedM : 0
        let estimated = credited > 0 && !held && !offRoute && directionKnown && !complete
        let shown = estimated ? at + sense * min(credited, max(0, leftM)) : at
        return RouteProgress(
            joined: true,
            offRouteM: offRouteM,
            alongM: min(line.totalM, max(0, shown)),
            remainingM: complete ? 0 : max(0, sense > 0 ? line.totalM - shown : shown),
            direction: !directionKnown ? .unknown : sense > 0 ? .forward : .reverse,
            lap: complete && !lapDone ? lap - 1 : lap,
            complete: complete,
            held: held,
            state: state,
            basis: estimated ? .estimated : held || credited > 0 ? .held : .matched,
            lapsDone: lapDone ? lap : lap - 1,
            headingDeg: headingDeg,
            back: state == .offRoute ? wayBack(expectedM: at, headingDeg: headingDeg) : nil
        )
    }

    private func heading() -> Double? {
        guard let p = lastFix else { return nil }
        for q in trail.reversed() where RouteFollow.metresBetween(q, p) >= RouteFollow.headingM {
            return RouteFollow.bearingBetween(q, p)
        }
        return nil
    }

    private func wayBack(expectedM: Double, headingDeg: Double?) -> WayBack? {
        guard let p = lastFix else { return nil }
        let alongM = line.nearestTo(p, expectedM: expectedM).alongM
        let bearingDeg = RouteFollow.bearingBetween(p, line.pointAt(alongM))
        return WayBack(
            alongM: alongM,
            remainingM: sense > 0 ? line.totalM - alongM : alongM,
            bearingDeg: bearingDeg,
            turnDeg: headingDeg.map { RouteFollow.turnBetween($0, bearingDeg) }
        )
    }

    /// The first fix, or one near an end of the line, joins at once. Anywhere
    /// else the runner has to be moving along the line, or crossing it on the
    /// way to the start would join half way round.
    private func join(_ p: LinePoint, first: Bool) {
        let totalM = line.totalM
        let closed = line.closed
        func toAnEnd(_ u: Double) -> Double { min(u, totalM - u) }
        var best: LineMatch?
        var bestCost = Double.infinity
        for pass in line.passes(p) {
            if !first && toAnEnd(pass.alongM) > zoneM { continue }
            let cost = pass.offM
                + min(RouteFollow.fitMaxBiasM, toAnEnd(pass.alongM) * RouteFollow.aheadBiasPerM)
            if cost < bestCost {
                bestCost = cost
                best = pass
            }
        }
        if let best {
            joined = true
            directionKnown = false
            sense = !closed && totalM - best.alongM <= zoneM ? -1 : 1
            place(best.alongM)
            startLap(at)
            return
        }
        guard let fit = fit(p, awayM: { closed ? min($0, totalM - $0) : $0 }) else { return }
        joined = true
        directionKnown = true
        sense = fit.sense
        place(fit.alongM)
        startLap(at)
    }

    private func startLap(_ at: Double) {
        self.at = at
        furthest = at
        coveredM = 0
        fromM = at
        toM = at
        lapDone = false
    }

    /// Sets `at`, reading a closed line's last stretch as the approach to its
    /// start until most of it is run.
    private func place(_ alongM: Double) {
        at = alongM
        if !line.closed || coveredMost { return }
        if sense > 0 && line.totalM - alongM < zoneM { at = alongM - line.totalM }
        if sense < 0 && alongM < zoneM { at = alongM + line.totalM }
    }

    private func track(_ p: LinePoint, stepM: Double, offRouteM: Double) {
        let reach = stepM + RouteFollow.windowM
        let near = line.bestBetween(
            p,
            fromM: at - reach,
            toM: at + reach,
            expectedM: held ? at : at + sense * stepM,
            sense: sense,
            aheadPerM: RouteFollow.aheadBiasPerM,
            behindPerM: directionKnown ? RouteFollow.behindBiasPerM : RouteFollow.aheadBiasPerM
        )
        if let near, near.offM <= RouteFollow.onRouteM {
            wrongForM = near.offM > offRouteM + RouteFollow.wrongStretchM ? wrongForM + stepM : 0
            if wrongForM >= RouteFollow.wrongStretchForM && refit(p) { return }
            held = false
            heldForM = 0
            moveTo(near.alongM)
            let backM = (furthest - at) * sense
            if backM >= (directionKnown ? RouteFollow.turnBackM : RouteFollow.directionM) && !refit(p) {
                furthest = at
            }
            return
        }
        heldForM += stepM
        if offRouteM <= RouteFollow.onRouteM && refit(p) { return }
        // Leaving a line before moving along it was only passing by.
        if !directionKnown && offRouteM > RouteFollow.onRouteM { joined = false } else { held = true }
    }

    private func moveTo(_ alongM: Double) {
        let totalM = line.totalM
        at = alongM
        if alongM > toM {
            coveredM += alongM - toM
            toM = alongM
        } else if alongM < fromM {
            coveredM += fromM - alongM
            fromM = alongM
        }
        if (alongM - furthest) * sense > 0 { furthest = alongM }
        if !directionKnown {
            let start = sense > 0 ? fromM : toM
            if (alongM - start) * sense >= RouteFollow.directionM { directionKnown = true }
        }
        if !directionKnown { return }
        if !lapDone && leftM <= RouteFollow.endM && coveredMost { lapDone = true }
        if line.closed && leftM <= 0 {
            let shift = -sense * totalM
            if lapDone {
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
    private func refit(_ p: LinePoint) -> Bool {
        let totalM = line.totalM
        let closed = line.closed
        let expected = at + sense * heldForM
        guard let fit = fit(p, awayM: { self.line.apartM($0, expected) }) else { return false }
        let turned = fit.sense != sense
        // Finished: only setting off round the line again brings the route back.
        if complete {
            let fromStartM = fit.sense > 0 ? fit.alongM : totalM - fit.alongM
            if !closed || fromStartM > zoneM { return false }
        }
        let jumpM = fit.alongM - at
        let pastTheEnd = closed && !turned && jumpM * sense < -totalM / 2 && coveredMost
        held = false
        heldForM = 0
        wrongForM = 0
        sense = fit.sense
        directionKnown = true
        if lapDone || pastTheEnd {
            lap += 1
            startLap(fit.alongM)
            return true
        }
        place(fit.alongM)
        let shift = at - fit.alongM
        furthest = at
        if fit.alongM >= fromM && fit.alongM <= toM {
            fromM += shift
            toM += shift
        } else {
            fromM = at
            toM = at
        }
        return true
    }

    /// The stretch of line the runner's last few tens of metres fit, and the
    /// way they covered it: both ends of that stretch on the line, with as
    /// much ground between them along it as the runner made. Where two
    /// stretches fit, as on the two legs of an out-and-back, the one that does
    /// not need the runner to have turned round wins, then the nearer to where
    /// `awayM` says they should be.
    private func fit(
        _ p: LinePoint, awayM: (Double) -> Double
    ) -> (alongM: Double, sense: Double)? {
        var q: LinePoint?
        var chordM = 0.0
        var ranM = 0.0
        var i = trail.count - 1
        while i >= 0 && q == nil {
            ranM += RouteFollow.metresBetween(trail[i], i + 1 < trail.count ? trail[i + 1] : p)
            chordM = RouteFollow.metresBetween(trail[i], p)
            if chordM >= RouteFollow.fitChordM && trail.count - i > RouteFollow.fitSteps { q = trail[i] }
            i -= 1
        }
        // Wandering about on the spot is not a direction.
        guard let q, ranM <= chordM * RouteFollow.fitMaxWander else { return nil }
        var found: (alongM: Double, sense: Double)?
        var bestCost = Double.infinity
        let reach = chordM * RouteFollow.fitMaxStretch
        for pass in line.passes(p) {
            guard let before = line.bestBetween(
                q,
                fromM: pass.alongM - reach,
                toM: pass.alongM + reach,
                expectedM: pass.alongM,
                sense: 1,
                aheadPerM: RouteFollow.aheadBiasPerM,
                behindPerM: RouteFollow.aheadBiasPerM
            ), before.offM <= RouteFollow.onRouteM else { continue }
            let alongM = pass.alongM - before.alongM
            if abs(alongM) < chordM * RouteFollow.fitAlongRatio { continue }
            let fitSense = alongM > 0 ? 1.0 : -1.0
            let cost = pass.offM
                + before.offM
                + min(RouteFollow.fitMaxBiasM, awayM(pass.alongM) * RouteFollow.aheadBiasPerM)
                + (fitSense == sense ? 0 : RouteFollow.reversalCostM)
            if cost < bestCost {
                bestCost = cost
                found = (pass.alongM, fitSense)
            }
        }
        return found
    }
}
