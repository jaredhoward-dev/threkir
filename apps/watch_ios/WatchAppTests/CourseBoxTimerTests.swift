import XCTest
import CoreLocation
@testable import WatchApp

/// The live box timer (`CourseBoxTiming.swift`) against the two case tables
/// the server's matcher is held to: `fixtures/segments_gate_cases.json` (the
/// `segments` pair's catalogue matcher cases, box rule § 2589) and
/// `fixtures/park_course_runs.json` (realistic 1 Hz runs over six real park
/// courses, each scored against all six). Streamed fix by fix and settled at
/// the end, the timer must give the batch matcher's effort to the millisecond
/// — the time the course board will show. Plus the live half the batch
/// matcher has no word for: which events fire, when, and what the runner sees
/// and feels. And the physics check segment-match applies before it writes a
/// time, against `fixtures/segment_effort_physics_cases.json` (the table the
/// phone, web and server read): a lap it refuses is never "Finished!".
final class CourseBoxTimerTests: XCTestCase {

    private func repoURL(_ path: String, file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent() // WatchAppTests
            .deletingLastPathComponent() // watch_ios
            .deletingLastPathComponent() // apps
            .deletingLastPathComponent() // repo root
            .appendingPathComponent(path)
    }

    private func json(_ path: String) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: repoURL(path)))
        return try XCTUnwrap(object as? [String: Any])
    }

    private func d(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? .nan }

    private func gate(_ raw: Any?) -> Gate? {
        guard let g = raw as? [String: Any] else { return nil }
        return Gate(lat: d(g["lat"]), lng: d(g["lng"]), bearingDeg: d(g["bearing_deg"]),
                    halfWidthM: d(g["half_width_m"]))
    }

    private func points(_ raw: Any?) -> [CourseBox.Point] {
        (raw as? [[String: Any]] ?? []).map { CourseBox.Point(lat: d($0["lat"]), lng: d($0["lng"])) }
    }

    private func epochMs(_ iso: String) throws -> Double {
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return try XCTUnwrap(plain.date(from: iso) ?? fractional.date(from: iso)).timeIntervalSince1970 * 1000
    }

    private struct Fix {
        let lat: Double
        let lng: Double
        let tMs: Double
    }

    /// Streams `track` and settles: every event in order, and the settle's.
    private func run(_ timer: CourseBoxTimer, _ track: [Fix]) -> [CourseTimingEvent] {
        var events: [CourseTimingEvent] = []
        for fix in track { events += timer.offer(lat: fix.lat, lng: fix.lng, tMs: fix.tMs) }
        if let last = timer.settle() { events.append(last) }
        return events
    }

    // MARK: - The matcher's own cases

    func testSegmentsGateCasesGiveTheMatchersEffort() throws {
        let fixture = try json("fixtures/segments_gate_cases.json")
        let base = try epochMs(try XCTUnwrap(fixture["base_time"] as? String))
        let cases = try XCTUnwrap(fixture["cases"] as? [[String: Any]])
        var boxCases = 0
        for c in cases {
            let name = c["name"] as? String ?? "?"
            let segment = c["segment"] as? [String: Any] ?? [:]
            guard let start = gate(segment["start_gate"]), let end = gate(segment["end_gate"]) else {
                // No pair of lines: the server times these by its circles,
                // which a wrist never follows, so the timer must refuse them.
                XCTAssertEqual((c["expect"] as? [String: Any])?["matched_by"] as? String, "zone", name)
                continue
            }
            boxCases += 1
            let timer = try XCTUnwrap(CourseBoxTimer(
                startGate: start, endGate: end, distanceM: d(segment["distance_m"]),
                checkpoints: points(segment["checkpoints"])
            ), name)
            // The server's `trackLine`: fixes kept off the line are not read.
            let track = (c["track"] as? [[String: Any]] ?? [])
                .filter { ($0["off_track"] as? Bool) != true }
                .map { Fix(lat: d($0["lat"]), lng: d($0["lng"]), tMs: base + (d($0["t"]) * 1000).rounded()) }
            let events = run(timer, track)

            guard let expect = c["expect"] as? [String: Any] else {
                XCTAssertNil(timer.bestSeconds, "\(name): timed \(timer.bestSeconds ?? 0) s")
                XCTAssertFalse(events.contains { $0.finishSeconds != nil }, "\(name): said Finished!")
                continue
            }
            XCTAssertEqual(expect["matched_by"] as? String, "gate", name)
            let seconds = try XCTUnwrap(timer.bestSeconds, "\(name): no effort")
            XCTAssertEqual(seconds, d(expect["time_seconds"]), accuracy: 0.001, name)
            XCTAssertEqual(Int((timer.bestStartMs! ).rounded()) - Int(base), (expect["started_offset_ms"] as? NSNumber)?.intValue, name)
            // The wrist said "Finished!" with a time, and the fastest one it
            // said is the effort.
            let said = events.compactMap(\.finishSeconds)
            XCTAssertEqual(said.min() ?? -1, seconds, accuracy: 0.001, name)
            XCTAssertEqual(events.first.map { if case .started = $0 { return true } else { return false } }, true,
                           "\(name): timing starts before it finishes")
        }
        XCTAssertEqual(boxCases, 23, "every box case in the table is replayed")
    }

    private func timer(_ course: [String: Any]) throws -> CourseBoxTimer {
        try XCTUnwrap(CourseBoxTimer(
            startGate: try XCTUnwrap(gate(course["start_gate"])), endGate: try XCTUnwrap(gate(course["end_gate"])),
            distanceM: d(course["distance_m"]), checkpoints: points(course["checkpoints"])))
    }

    /// The two synthetic shapes the park lacks (#1446): an out-and-back whose
    /// lines sit at one spot facing opposite ways (the shared box), and a
    /// point to point. Each clean run is timed to the matcher's millisecond
    /// by a finish crossed live, not by `settle`; the stop at the turn, the
    /// early turn, the stop 400 m short and the 260 s dropout across the
    /// finish are never timed, live or at Stop.
    func testTheOutAndBackAndThePointToPointTimeWhatTheMatcherTimed() throws {
        let fixture = try json("fixtures/park_course_runs.json")
        let base = try epochMs(try XCTUnwrap(fixture["base_time"] as? String))
        let courses = try XCTUnwrap(fixture["courses"] as? [[String: Any]])
        let cases = try XCTUnwrap(fixture["cases"] as? [[String: Any]])
        let oab = try XCTUnwrap(courses.first { $0["slug"] as? String == "synthetic-out-and-back" })
        let p2p = try XCTUnwrap(courses.first { $0["slug"] as? String == "synthetic-point-to-point" })
        let oabStart = try XCTUnwrap(gate(oab["start_gate"])), oabEnd = try XCTUnwrap(gate(oab["end_gate"]))
        XCTAssertEqual(CourseBox.timingEdges(oabStart, oabEnd).layout, .shared)
        XCTAssertEqual(CourseBox.timingEdges(try XCTUnwrap(gate(p2p["start_gate"])), try XCTUnwrap(gate(p2p["end_gate"]))).layout, .apart)

        let keys = ["oab_clean", "oab_stopped_at_turn", "oab_turned_early",
                    "ptp_clean", "ptp_stopped_short", "ptp_dropout_at_finish"]
        for key in keys {
            let c = try XCTUnwrap(cases.first { $0["key"] as? String == key }, key)
            let slug = try XCTUnwrap(c["course"] as? String)
            let course = slug == "synthetic-out-and-back" ? oab : p2p
            XCTAssertEqual(course["slug"] as? String, slug, key)
            let t = try timer(course)
            var live: [CourseTimingEvent] = []
            for fix in try decode(try XCTUnwrap(c["track"] as? [String: Any]), base: base) {
                live += t.offer(lat: fix.lat, lng: fix.lng, tMs: fix.tMs)
            }
            let settled = t.settle()
            XCTAssertNil(settled, "\(key): nothing left for settle")
            let finishes = live.compactMap(\.finishSeconds)
            guard let recorded = (c["matched"] as? [String: Any])?[slug] as? [String: Any] else {
                XCTAssertNil(t.bestSeconds, "\(key): timed")
                XCTAssertTrue(finishes.isEmpty, "\(key): said Finished!")
                continue
            }
            XCTAssertEqual(try XCTUnwrap(t.bestSeconds, key), d(recorded["time_seconds"]), accuracy: 0.001, key)
            XCTAssertEqual(Int(t.bestStartMs!.rounded()) - Int(base), (recorded["started_offset_ms"] as? NSNumber)?.intValue, key)
            XCTAssertEqual(finishes.count, 1, "\(key): one lap, finished live")
        }
    }

    /// The phone now settles at Stop too: the clean point to point cut off
    /// with its last fix 3 m short of the finish line (inside the 5 m slack,
    /// never in the box) finishes at that fix on Stop; 8 m short, beyond the
    /// slack, it gets no time.
    func testAPointToPointEndedWithinTheFinishSlackFinishesAtStop() throws {
        let fixture = try json("fixtures/park_course_runs.json")
        let base = try epochMs(try XCTUnwrap(fixture["base_time"] as? String))
        let courses = try XCTUnwrap(fixture["courses"] as? [[String: Any]])
        let cases = try XCTUnwrap(fixture["cases"] as? [[String: Any]])
        let p2p = try XCTUnwrap(courses.first { $0["slug"] as? String == "synthetic-point-to-point" })
        let entry = CourseBox.timingEdges(try XCTUnwrap(gate(p2p["start_gate"])), try XCTUnwrap(gate(p2p["end_gate"]))).finishEntry
        let clean = try XCTUnwrap(cases.first { $0["key"] as? String == "ptp_clean" })
        let fixes = try decode(try XCTUnwrap(clean["track"] as? [String: Any]), base: base)
        let s = fixes.map { gateProjection(entry, $0.lat, $0.lng).s }
        let inBox = try XCTUnwrap(fixes.indices.first { s[$0] >= 0 && abs(gateProjection(entry, fixes[$0].lat, fixes[$0].lng).u) <= entry.halfWidthM })
        let before = try XCTUnwrap((0..<inBox).last { s[$0] < -8 })

        func ending(short: Double) throws -> (CourseBoxTimer, [CourseTimingEvent], CourseTimingEvent?) {
            let a = fixes[before], b = fixes[inBox]
            let f = (-short - s[before]) / (s[inBox] - s[before])
            let last = Fix(lat: a.lat + f * (b.lat - a.lat), lng: a.lng + f * (b.lng - a.lng), tMs: a.tMs + 500)
            XCTAssertEqual(gateProjection(entry, last.lat, last.lng).s, -short, accuracy: 0.2)
            let t = try timer(p2p)
            var events: [CourseTimingEvent] = []
            for fix in fixes[...before] + [last] { events += t.offer(lat: fix.lat, lng: fix.lng, tMs: fix.tMs) }
            return (t, events, t.settle())
        }

        let (_, events, settled) = try ending(short: 3)
        XCTAssertTrue(events.allSatisfy { $0.finishSeconds == nil }, "never entered the box")
        guard case let .finished(_, endMs)? = settled else { return XCTFail("3 m short finishes at Stop") }
        XCTAssertEqual(endMs, fixes[before].tMs + 500, accuracy: 0.0001)
        let (beyond, _, none) = try ending(short: 8)
        XCTAssertNil(none, "8 m short: no time")
        XCTAssertNil(beyond.bestSeconds)
    }

    func testParkCourseRunsAreTimedOnTheirOwnCourseOnly() throws {
        let fixture = try json("fixtures/park_course_runs.json")
        let base = try epochMs(try XCTUnwrap(fixture["base_time"] as? String))
        let courses = try XCTUnwrap(fixture["courses"] as? [[String: Any]])
        let cases = try XCTUnwrap(fixture["cases"] as? [[String: Any]])
        XCTAssertEqual(courses.count, 8)
        XCTAssertEqual(cases.count, 25)
        XCTAssertFalse(cases.isEmpty)

        for c in cases {
            let name = c["name"] as? String ?? "?"
            let track = try decode(try XCTUnwrap(c["track"] as? [String: Any]), base: base)
            let matched = c["matched"] as? [String: Any] ?? [:]
            for course in courses {
                let slug = course["slug"] as? String ?? "?"
                let timer = try XCTUnwrap(CourseBoxTimer(
                    startGate: try XCTUnwrap(gate(course["start_gate"])),
                    endGate: try XCTUnwrap(gate(course["end_gate"])),
                    distanceM: d(course["distance_m"]),
                    checkpoints: points(course["checkpoints"])
                ))
                _ = run(timer, track)
                guard let recorded = matched[slug] as? [String: Any] else {
                    XCTAssertNil(timer.bestSeconds, "\(name) on \(slug): timed \(timer.bestSeconds ?? 0) s")
                    continue
                }
                let seconds = try XCTUnwrap(timer.bestSeconds, "\(name) on \(slug): no effort")
                XCTAssertEqual(seconds, d(recorded["time_seconds"]), accuracy: 0.001, "\(name) on \(slug)")
                XCTAssertEqual(Int(timer.bestStartMs!.rounded()) - Int(base),
                               (recorded["started_offset_ms"] as? NSNumber)?.intValue, "\(name) on \(slug)")
            }
            let want = c["want"] as? [String: Any] ?? [:]
            if want["effort"] as? Bool == true {
                XCTAssertNotNil(matched[c["course"] as? String ?? ""], "\(name): wants an effort on its own course")
            }
        }
    }

    /// The fixture's compact track: micro-degree deltas, one second apart
    /// unless `gaps` says otherwise.
    private func decode(_ track: [String: Any], base: Double) throws -> [Fix] {
        let first = try XCTUnwrap(track["first"] as? [NSNumber]).map(\.intValue)
        let deltas = try XCTUnwrap(track["d"] as? [NSNumber]).map(\.intValue)
        var gaps: [Int: Int] = [:]
        for g in track["gaps"] as? [[NSNumber]] ?? [] { gaps[g[0].intValue] = g[1].intValue }
        var lat = first[0]
        var lng = first[1]
        var t = 0
        var out = [Fix(lat: Double(lat) / 1e6, lng: Double(lng) / 1e6, tMs: base)]
        for i in stride(from: 1, through: deltas.count / 2, by: 1) {
            lat += deltas[2 * i - 2]
            lng += deltas[2 * i - 1]
            t += gaps[i] ?? 1
            out.append(Fix(lat: Double(lat) / 1e6, lng: Double(lng) / 1e6, tMs: base + Double(t) * 1000))
        }
        return out
    }

    // MARK: - The box geometry

    func testBoxCornersAndSharedSpotFollowTheCourseGatesTable() throws {
        let fixture = try json("fixtures/course_gates_cases.json")
        let constants = try XCTUnwrap(fixture["constants"] as? [String: Any])
        XCTAssertEqual(d(constants["boxDepthM"]), CourseBox.depthM)
        XCTAssertEqual(d(constants["sharedSpotM"]), CourseBox.sharedSpotM)
        XCTAssertEqual(d(constants["sharedSpotDeg"]), CourseBox.sharedSpotDeg)
        let tol = d(fixture["degreeTolerance"])
        func camel(_ raw: Any?) -> Gate {
            let g = raw as? [String: Any] ?? [:]
            return Gate(lat: d(g["lat"]), lng: d(g["lng"]), bearingDeg: d(g["bearingDeg"]),
                        halfWidthM: d(g["halfWidthM"]))
        }
        for c in try XCTUnwrap(fixture["boxCorners"] as? [[String: Any]]) {
            let side: CourseBox.Side
            switch c["side"] as? String {
            case "behind": side = .behind
            case "ahead": side = .ahead
            default: side = .centred
            }
            let got = CourseBox.box(camel(c["gate"]), depthM: d(c["depthM"]), side: side,
                                    from: d(c["from"]), to: d(c["to"]))
            let want = points(c["corners"])
            XCTAssertEqual(got.count, want.count)
            for (g, w) in zip(got, want) {
                XCTAssertEqual(g.lat, w.lat, accuracy: tol, c["note"] as? String ?? "")
                XCTAssertEqual(g.lng, w.lng, accuracy: tol, c["note"] as? String ?? "")
            }
        }
        for c in try XCTUnwrap(fixture["sharedSpot"] as? [[String: Any]]) {
            XCTAssertEqual(CourseBox.shareSpot(camel(c["start"]), camel(c["finish"])), c["shared"] as? Bool,
                           c["note"] as? String ?? "")
        }
    }

    // MARK: - Live: what fires, and when

    /// A straight 400 m course due east at 37.5 N: start line at x = 0, finish
    /// line at x = 400 m, both facing east, 15 m half-width.
    private let mPerDegLng = GateConstants.earthRadiusM * Double.pi / 180 * cos(37.5 * Double.pi / 180)
    private func east(_ x: Double) -> Double { -77.5 + x / mPerDegLng }
    private var straightStart: Gate { Gate(lat: 37.5, lng: -77.5, bearingDeg: 90, halfWidthM: 15) }
    private var straightFinish: Gate { Gate(lat: 37.5, lng: east(400), bearingDeg: 90, halfWidthM: 15) }

    /// 4 m/s from `fromX`, one fix a second for `seconds`.
    private func runEast(fromX: Double, seconds: Int, t0: Double = 1_800_000_000_000) -> [Fix] {
        (0...seconds).map { Fix(lat: 37.5, lng: east(fromX + 4 * Double($0)), tMs: t0 + Double($0) * 1000) }
    }

    func testTimingStartsOnLeavingTheStartBoxAndFinishesOnEnteringTheFinishBox() throws {
        let timer = try XCTUnwrap(CourseBoxTimer(startGate: straightStart, endGate: straightFinish, distanceM: 400))
        var started: Int?
        var finished: Int?
        // From 10 m behind the start line to 20 m past the finish.
        for (i, fix) in runEast(fromX: -10, seconds: 107).enumerated() {
            for event in timer.offer(lat: fix.lat, lng: fix.lng, tMs: fix.tMs) {
                switch event {
                case .started: started = started ?? i
                case .finished: finished = finished ?? i
                case .checkpoint, .missedCheckpoint: XCTFail("a course with no checkpoints cues none")
                case .refused: XCTFail("100 s for 400 m on foot stands")
                }
            }
        }
        // x = -10 + 4i crosses 0 between fix 2 and fix 3, and 400 between
        // fix 102 and fix 103: each event fires on the fix that completes the
        // crossing, never earlier.
        XCTAssertEqual(started, 3)
        XCTAssertEqual(finished, 103)
        XCTAssertEqual(try XCTUnwrap(timer.bestSeconds), 100, accuracy: 0.001)
        XCTAssertFalse(timer.isTiming)
        XCTAssertNil(timer.settle(), "a lap already finished is not finished twice")
    }

    func testARunThatStopsShortIsNeverFinished() throws {
        let timer = try XCTUnwrap(CourseBoxTimer(startGate: straightStart, endGate: straightFinish, distanceM: 400))
        let events = run(timer, runEast(fromX: -10, seconds: 60))
        XCTAssertEqual(events.count, 1)
        guard case .started? = events.first else { return XCTFail("timing never started") }
        XCTAssertNil(timer.bestSeconds)
    }

    func testStoppingInsideTheFinishSlackFinishesAtSettle() throws {
        let timer = try XCTUnwrap(CourseBoxTimer(startGate: straightStart, endGate: straightFinish, distanceM: 400))
        // Ends at x = 398: 2 m short of the finish line, inside the 5 m slack.
        var events: [CourseTimingEvent] = []
        for fix in runEast(fromX: -10, seconds: 102) {
            events += timer.offer(lat: fix.lat, lng: fix.lng, tMs: fix.tMs)
        }
        XCTAssertFalse(events.contains { $0.finishSeconds != nil }, "no finish until the run ends")
        let last = try XCTUnwrap(timer.settle())
        // The last stretch within the slack is the final fix alone (fix 101
        // at x = 394 is 6 m short, outside it), so the finish is fix 102's
        // instant, 102 s, against a start crossed at 2.5 s.
        XCTAssertEqual(try XCTUnwrap(last.finishSeconds), 102 - 2.5, accuracy: 0.001)
    }

    func testACourseWithoutAPairOfUsableLinesOrALengthIsNotTimed() {
        XCTAssertNil(CourseBoxTimer(startGate: straightStart, endGate: straightFinish, distanceM: 0))
        XCTAssertNil(CourseBoxTimer(startGate: straightStart, endGate: straightFinish, distanceM: .nan))
        XCTAssertNil(CourseBoxTimer(
            startGate: Gate(lat: .nan, lng: -77.5, bearingDeg: 90, halfWidthM: 15),
            endGate: straightFinish, distanceM: 400))
    }

    // MARK: - What the runner sees and feels

    func testTheDisplayKeepsTheFinishThroughTheNextLapsStart() {
        let finish = CourseTimingEvent.finished(startMs: 0, endMs: 31_330_000)
        var display = CourseTimingDisplay.next(nil, after: [.started(atMs: 0)])
        XCTAssertEqual(display, .timing)
        XCTAssertEqual(CourseTimingDisplay.haptic(for: [.started(atMs: 0)], before: nil), .started)
        XCTAssertNil(CourseTimingDisplay.haptic(for: [.started(atMs: 5)], before: .timing),
                     "a later start while timing does not buzz again")
        XCTAssertEqual(CourseTimingDisplay.haptic(for: [finish, .started(atMs: 1)], before: display), .finished)
        display = CourseTimingDisplay.next(display, after: [finish, .started(atMs: 31_330_000)])
        XCTAssertEqual(display, .finished(seconds: 31_330, laps: 1))
        XCTAssertNil(CourseTimingDisplay.haptic(for: [.started(atMs: 9)], before: display),
                     "no start buzz once a lap has finished")
    }

    /// The board keeps the fastest lap, so the persistent line does too: a
    /// slower later lap never replaces it, a faster one does, and a start
    /// after a finish keeps it.
    func testTheDisplayKeepsTheFastestLapTheBoardKeeps() {
        var display = CourseTimingDisplay.next(nil, after: [.started(atMs: 0), .finished(startMs: 0, endMs: 1_301_600)])
        XCTAssertEqual(display, .finished(seconds: 1301.6, laps: 1))
        display = CourseTimingDisplay.next(display, after: [.started(atMs: 1_400_000)])
        XCTAssertEqual(display, .finished(seconds: 1301.6, laps: 1), "a later start keeps the finish")
        display = CourseTimingDisplay.next(display, after: [.finished(startMs: 1_400_000, endMs: 2_800_000)])
        XCTAssertEqual(display, .finished(seconds: 1301.6, laps: 2), "a slower lap keeps the best")
        display = CourseTimingDisplay.next(display, after: [.finished(startMs: 2_800_000, endMs: 4_000_000)])
        XCTAssertEqual(display, .finished(seconds: 1200, laps: 3), "a faster lap is the new best")
        XCTAssertEqual(CourseTimingDisplay.haptic(for: [.finished(startMs: 0, endMs: 1)], before: display), .finished,
                       "every lap still buzzes")
    }

    /// Beaver Lake three times: the middle lap is the fastest, so the line
    /// left on screen is not the last lap's time but the matcher's effort.
    func testThreeLapsLeaveTheFastestOnScreen() throws {
        let fixture = try json("fixtures/park_course_runs.json")
        let base = try epochMs(try XCTUnwrap(fixture["base_time"] as? String))
        let courses = try XCTUnwrap(fixture["courses"] as? [[String: Any]])
        let cases = try XCTUnwrap(fixture["cases"] as? [[String: Any]])
        let beaver = try XCTUnwrap(courses.first { $0["slug"] as? String == "beaver-lake-trail" })
        let laps = try XCTUnwrap(cases.first { $0["key"] as? String == "beaver_three_laps" })
        let timer = try XCTUnwrap(CourseBoxTimer(
            startGate: try XCTUnwrap(gate(beaver["start_gate"])), endGate: try XCTUnwrap(gate(beaver["end_gate"])),
            distanceM: d(beaver["distance_m"]), checkpoints: points(beaver["checkpoints"])))
        var display: CourseTimingDisplay?
        var said: [Double] = []
        for fix in try decode(try XCTUnwrap(laps["track"] as? [String: Any]), base: base) {
            let events = timer.offer(lat: fix.lat, lng: fix.lng, tMs: fix.tMs)
            said += events.compactMap(\.finishSeconds)
            display = CourseTimingDisplay.next(display, after: events)
        }
        if let last = timer.settle() { said += [last.finishSeconds!]; display = CourseTimingDisplay.next(display, after: [last]) }
        XCTAssertEqual(said.count, 3)
        let best = try XCTUnwrap(timer.bestSeconds)
        XCTAssertEqual(display, .finished(seconds: best, laps: 3))
        XCTAssertNotEqual(said.last, best, "the last lap is not the fastest here")
    }

    /// The board's format: rounded to the nearest second, no hour field under
    /// an hour (`formatDuration` / `formatEffortTime` / `formatCourseTime`).
    func testTheClockReadsWhatTheBoardShows() {
        XCTAssertEqual(CourseTimingDisplay.clock(seconds: 1301.6), "21:42")
        XCTAssertEqual(CourseTimingDisplay.clock(seconds: 59.5), "1:00")
        XCTAssertEqual(CourseTimingDisplay.clock(seconds: 59.4), "0:59")
        XCTAssertEqual(CourseTimingDisplay.clock(seconds: 3599.6), "1:00:00")
        XCTAssertEqual(CourseTimingDisplay.clock(seconds: 31_330.6), "8:42:11")
        XCTAssertEqual(CourseTimingDisplay.clock(seconds: 31_330), "8:42:10")
        XCTAssertEqual(CourseTimingDisplay.clock(seconds: 0), "0:00")
        XCTAssertEqual(CourseTimingDisplay.clock(seconds: -3), "0:00")
        XCTAssertEqual(CourseTimingDisplay.clock(seconds: .nan), "0:00")
    }

    func testTheRecorderBuzzesOnceForTheStartAndOnceForTheFinish() throws {
        let wm = WorkoutManager()
        var buzzes: [CourseTimingHaptic] = []
        wm.courseHaptic = { buzzes.append($0) }
        let course = ParkCourse(id: "c1", name: "Straight", distanceMetres: 400,
                                startGate: straightStart, endGate: straightFinish,
                                checkpointLatitudes: [], checkpointLongitudes: [])
        wm.armCourseTiming(course)

        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let fixes = (0...107).map { i -> CLLocation in
            CLLocation(coordinate: CLLocationCoordinate2D(latitude: 37.5, longitude: east(-10 + 4 * Double(i))),
                       altitude: 10, horizontalAccuracy: 5, verticalAccuracy: 5,
                       timestamp: t0.addingTimeInterval(Double(i)))
        }
        for fix in fixes.prefix(50) { wm.locationManager(CLLocationManager(), didUpdateLocations: [fix]) }
        XCTAssertEqual(wm.courseTiming, .timing)
        XCTAssertEqual(buzzes, [.started])
        wm.locationManager(CLLocationManager(), didUpdateLocations: Array(fixes.dropFirst(50)))
        XCTAssertEqual(wm.courseTiming, .finished(seconds: 100, laps: 1))
        XCTAssertEqual(buzzes, [.started, .finished])
    }

    func testACanopyFixIsNotOnTheLineTheCourseIsTimedBy() throws {
        let wm = WorkoutManager()
        wm.courseHaptic = { _ in }
        wm.armCourseTiming(ParkCourse(id: "c1", name: "Straight", distanceMetres: 400,
                                      startGate: straightStart, endGate: straightFinish,
                                      checkpointLatitudes: [], checkpointLongitudes: []))
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        // Across the start line, but every fix past the 30 m track gate: the
        // server's matcher never reads these, so neither does the wrist.
        let fixes = (0...10).map { i in
            CLLocation(coordinate: CLLocationCoordinate2D(latitude: 37.5, longitude: east(-10 + 4 * Double(i))),
                       altitude: 10, horizontalAccuracy: 40, verticalAccuracy: 5,
                       timestamp: t0.addingTimeInterval(Double(i)))
        }
        wm.locationManager(CLLocationManager(), didUpdateLocations: fixes)
        XCTAssertNil(wm.courseTiming)
    }

    func testNoArmedCourseShowsNothing() {
        let wm = WorkoutManager()
        wm.armCourseTiming(nil)
        wm.locationManager(CLLocationManager(), didUpdateLocations: [
            CLLocation(latitude: 37.5, longitude: -77.5),
        ])
        XCTAssertNil(wm.courseTiming)
    }

    // MARK: - Checkpoint cues (#1438, decisions § 2646)

    private func line(_ course: [String: Any]) throws -> [CourseBox.Point] {
        let gj = try json(try XCTUnwrap(course["geojson"] as? String))
        let features = try XCTUnwrap(gj["features"] as? [[String: Any]])
        let feature = try XCTUnwrap(features.first {
            ($0["geometry"] as? [String: Any])?["type"] as? String == "LineString"
        })
        let coords = try XCTUnwrap((feature["geometry"] as? [String: Any])?["coordinates"] as? [[NSNumber]])
        return coords.map { CourseBox.Point(lat: $0[1].doubleValue, lng: $0[0].doubleValue) }
    }

    private func lineTimer(_ course: [String: Any]) throws -> CourseBoxTimer {
        try XCTUnwrap(CourseBoxTimer(
            startGate: try XCTUnwrap(gate(course["start_gate"])), endGate: try XCTUnwrap(gate(course["end_gate"])),
            distanceM: d(course["distance_m"]), checkpoints: points(course["checkpoints"]),
            line: try line(course)))
    }

    private func missed(_ events: [CourseTimingEvent]) -> [Int] {
        events.compactMap { if case let .missedCheckpoint(n, _) = $0 { return n } else { return nil } }
    }

    private func passed(_ events: [CourseTimingEvent]) -> [Int] {
        events.compactMap { if case let .checkpoint(n, _) = $0 { return n } else { return nil } }
    }

    /// Every fixture run on its own course: the timer warns exactly where the
    /// attempt card reports `skipped_checkpoint`, naming the same checkpoint,
    /// and never on a run the board times (the phone tracker's own check,
    /// and Wear's `LiveCourseCheckpointCuesTest`).
    func testTheMissedCheckpointWarningAgreesWithTheAttemptCard() throws {
        let fixture = try json("fixtures/park_course_runs.json")
        let base = try epochMs(try XCTUnwrap(fixture["base_time"] as? String))
        let courses = try XCTUnwrap(fixture["courses"] as? [[String: Any]])
        let cases = try XCTUnwrap(fixture["cases"] as? [[String: Any]])
        var warned = 0
        for c in cases {
            let key = try XCTUnwrap(c["key"] as? String)
            let slug = try XCTUnwrap(c["course"] as? String)
            let course = try XCTUnwrap(courses.first { $0["slug"] as? String == slug })
            let timer = try lineTimer(course)
            var events: [CourseTimingEvent] = []
            for fix in try decode(try XCTUnwrap(c["track"] as? [String: Any]), base: base) {
                events += timer.offer(lat: fix.lat, lng: fix.lng, tMs: fix.tMs)
            }
            let attempt = (c["attempts"] as? [String: Any])?[slug] as? [String: Any]
            let want: [Int] = attempt?["outcome"] as? String == "skipped_checkpoint"
                ? [try XCTUnwrap((attempt?["missed_checkpoint"] as? NSNumber)?.intValue)] : []
            XCTAssertEqual(missed(events), want, key)
            if (c["matched"] as? [String: Any])?[slug] != nil {
                XCTAssertEqual(missed(events), [], "\(key): warned on a timed run")
            }
            warned += missed(events).count
        }
        XCTAssertEqual(warned, 3, "the three skipped-checkpoint runs")
    }

    /// The straight 400 m course with checkpoints at 100, 200 and 300 m.
    private var checkpointed: [CourseBox.Point] {
        [100, 200, 300].map { CourseBox.Point(lat: 37.5, lng: east($0)) }
    }
    private var straightLine: [CourseBox.Point] {
        stride(from: 0.0, through: 400, by: 50).map { CourseBox.Point(lat: 37.5, lng: east($0)) }
    }
    private let mPerDegLat = GateConstants.earthRadiusM * Double.pi / 180

    /// 1 Hz fixes at 4 m/s through `legs` of (east, north) metres.
    private func path(_ legs: [(Double, Double)], t0: Double = 1_800_000_000_000) -> [Fix] {
        var out: [Fix] = []
        var t = t0
        for k in 0..<(legs.count - 1) {
            let (x0, y0) = legs[k], (x1, y1) = legs[k + 1]
            let steps = max(1, Int(hypot(x1 - x0, y1 - y0) / 4))
            for s in (k == 0 ? 0 : 1)...steps {
                let f = Double(s) / Double(steps)
                out.append(Fix(lat: 37.5 + (y0 + f * (y1 - y0)) / mPerDegLat, lng: east(x0 + f * (x1 - x0)), tMs: t))
                t += 1000
            }
        }
        return out
    }

    private func checkpointTimer(line: Bool = true) throws -> CourseBoxTimer {
        try XCTUnwrap(CourseBoxTimer(startGate: straightStart, endGate: straightFinish, distanceM: 400,
                                     checkpoints: checkpointed, line: line ? straightLine : []))
    }

    func testEveryCheckpointPassedIsSaidOnceAndTheRunFinishes() throws {
        let timer = try checkpointTimer()
        let events = run(timer, path([(-10, 0), (420, 0)]))
        XCTAssertEqual(passed(events), [1, 2, 3])
        XCTAssertEqual(missed(events), [])
        XCTAssertEqual(events.filter { $0.finishSeconds != nil }.count, 1)
        XCTAssertNil(timer.missedCheckpoint)
    }

    func testASkippedCheckpointIsWarnedOnceAndGoingBackClearsIt() throws {
        let timer = try checkpointTimer()
        // Round checkpoint 2 by 80 m north, back on the line at 250 m, on to
        // 280 m and some jitter.
        var events: [CourseTimingEvent] = []
        let out = path([(-10, 0), (150, 0), (200, 80), (250, 0), (280, 0), (270, 0), (280, 0)])
        for fix in out { events += timer.offer(lat: fix.lat, lng: fix.lng, tMs: fix.tMs) }
        XCTAssertEqual(missed(events), [2])
        XCTAssertEqual(passed(events), [1])
        XCTAssertEqual(timer.missedCheckpoint, 2)

        var more: [CourseTimingEvent] = []
        for fix in path([(280, 0), (200, 0), (300, 0)], t0: out.last!.tMs + 1000).dropFirst() {
            more += timer.offer(lat: fix.lat, lng: fix.lng, tMs: fix.tMs)
        }
        XCTAssertEqual(passed(more), [2, 3])
        XCTAssertEqual(missed(more), [])
        XCTAssertNil(timer.missedCheckpoint)
    }

    func testEnteringTheFinishBoxWithoutTheLastCheckpointWarns() throws {
        for withLine in [true, false] {
            let timer = try checkpointTimer(line: withLine)
            let events = run(timer, path([(-10, 0), (250, 0), (300, 80), (405, 0)]))
            XCTAssertEqual(missed(events), [3], "line: \(withLine)")
            XCTAssertEqual(events.filter { $0.finishSeconds != nil }.count, 0)
        }
    }

    func testTheDisplayAndBuzzForCheckpoints() {
        var display = CourseTimingDisplay.next(nil, after: [.started(atMs: 0)])
        XCTAssertEqual(CourseTimingDisplay.haptic(for: [.checkpoint(number: 1, count: 3)], before: display), .checkpoint)
        display = CourseTimingDisplay.next(display, after: [.checkpoint(number: 1, count: 3)])
        XCTAssertEqual(display, .checkpoint(number: 1, count: 3))
        XCTAssertNil(CourseTimingDisplay.haptic(for: [.started(atMs: 9)], before: display),
                     "no second start buzz mid-lap")
        XCTAssertEqual(CourseTimingDisplay.haptic(for: [.missedCheckpoint(number: 2, count: 3)], before: display),
                       .missedCheckpoint)
        display = CourseTimingDisplay.next(display, after: [.missedCheckpoint(number: 2, count: 3)])
        XCTAssertEqual(display, .missed(number: 2))
        XCTAssertEqual(CourseTimingDisplay.reconcile(display, missed: 2), .missed(number: 2))
        XCTAssertEqual(CourseTimingDisplay.reconcile(display, missed: nil), .timing, "the lap started over")
        display = CourseTimingDisplay.next(display, after: [.checkpoint(number: 2, count: 3)])
        XCTAssertEqual(display, .checkpoint(number: 2, count: 3))
        display = CourseTimingDisplay.next(display, after: [.finished(startMs: 0, endMs: 600_000)])
        XCTAssertEqual(CourseTimingDisplay.next(display, after: [.missedCheckpoint(number: 1, count: 3)]), display,
                       "nothing replaces a finish")
        XCTAssertNil(CourseTimingDisplay.haptic(for: [.checkpoint(number: 1, count: 3)], before: display))
    }

    func testTheCourseLineIsTheArmedRouteOnlyWhenItIsThisCourse() {
        let course = ParkCourse(id: "c1", name: "Straight", distanceMetres: 400,
                                startGate: straightStart, endGate: straightFinish,
                                checkpointLatitudes: [], checkpointLongitudes: [])
        let route = ArmedRoute(id: "r1", name: "Straight", distanceMetres: 400,
                               latitudes: [37.5, 37.5], longitudes: [-77.5, east(400)])
        XCTAssertEqual(course.line(from: route).count, 2)
        let other = ArmedRoute(id: "r2", name: "Other", distanceMetres: 400,
                               latitudes: [37.5, 37.5], longitudes: [-77.5, east(400)])
        XCTAssertEqual(course.line(from: other), [])
        XCTAssertEqual(course.line(from: nil), [])
    }

    /// Decisions § 2652: a push that carries the course line is followed by
    /// it, whatever route the wrist has armed since.
    func testThePushedCourseLineWinsOverAnyArmedRoute() {
        let course = ParkCourse(id: "c1", name: "Straight", distanceMetres: 400,
                                startGate: straightStart, endGate: straightFinish,
                                checkpointLatitudes: [], checkpointLongitudes: [],
                                lineLatitudes: [37.5, 37.5, 37.5], lineLongitudes: [-77.5, east(200), east(400)])
        let line = [CourseBox.Point(lat: 37.5, lng: -77.5), CourseBox.Point(lat: 37.5, lng: east(200)),
                    CourseBox.Point(lat: 37.5, lng: east(400))]
        XCTAssertEqual(course.line(from: nil), line)
        let other = ArmedRoute(id: "r2", name: "Other", distanceMetres: 900,
                               latitudes: [38.0, 38.1], longitudes: [-77.0, -77.1])
        XCTAssertEqual(course.line(from: other), line)
        let same = ArmedRoute(id: "r1", name: "Straight", distanceMetres: 400,
                              latitudes: [37.5, 37.5], longitudes: [-77.5, east(400)])
        XCTAssertEqual(course.line(from: same), line, "the pushed line, not the 2-point route")
    }

    // MARK: - The three measurements decisions § 2648 aligned with the card

    private func feed(_ timer: CourseBoxTimer, _ fixes: [Fix]) -> [CourseTimingEvent] {
        fixes.flatMap { timer.offer(lat: $0.lat, lng: $0.lng, tMs: $0.tMs) }
    }

    /// Checkpoint 3 off the straight path (60 m north), so a straight run
    /// never passes it, and no line, so only the finish entry can warn.
    private func offPathTimer(distanceM: Double = 400) throws -> CourseBoxTimer {
        try XCTUnwrap(CourseBoxTimer(
            startGate: straightStart, endGate: straightFinish, distanceM: distanceM,
            checkpoints: [CourseBox.Point(lat: 37.5, lng: east(100)), CourseBox.Point(lat: 37.5, lng: east(200)),
                          CourseBox.Point(lat: 37.5 + 60 / mPerDegLat, lng: east(300))]))
    }

    func testAFixOnARepeatedTimestampIsPlacedAsTheCardPlacesIt() throws {
        // Round checkpoint 2 and back near the line at 220 m, 30 m north (36 m
        // from the checkpoint, so not passed, and placed short of 235 m). Two
        // fixes on the same timestamp sit at 240 and 270 m on the line: the
        // timer skips them, the card does not, and 270 m is past checkpoint 2
        // by more than the tolerance.
        var fixes = path([(-10, 0), (150, 0), (200, 80), (220, 30)])
        let t = fixes.last!.tMs
        let dupes = [Fix(lat: 37.5, lng: east(240), tMs: t), Fix(lat: 37.5, lng: east(270), tMs: t)]
        let back = Fix(lat: 37.5 + 30 / mPerDegLat, lng: east(220), tMs: t + 15_000)
        XCTAssertEqual(missed(feed(try checkpointTimer(), fixes + dupes + [back])), [2])
        fixes.append(back)
        XCTAssertEqual(missed(feed(try checkpointTimer(), fixes)), [], "without them nothing is past it")
    }

    func testTheLengthGuardRunsFromTheStartCrossingToTheFinishCrossing() throws {
        // Fixes every 9 s: 38 m behind the start line, 2 m past it, on in
        // 40 m steps to 362 m, then 399 m and 437 m. The card measures start
        // edge to finish edge, 400 m; the fix after the start to the fix
        // after the finish would be 435 m. At a lower bound of 420 m the card
        // reports no miss, so neither does the wrist; at 390 m both do.
        let xs = [-38.0] + (0...9).map { 2 + 40 * Double($0) } + [399, 437]
        let fixes = xs.enumerated().map { Fix(lat: 37.5, lng: east($1), tMs: 1_800_000_000_000 + 9000 * Double($0)) }
        for (bound, want) in [(420.0, [Int]()), (390.0, [3])] {
            let events = feed(try offPathTimer(distanceM: bound / (1 - CourseBox.lengthTolerance)), fixes)
            XCTAssertTrue(events.contains { if case .started = $0 { return true } else { return false } })
            XCTAssertTrue(events.allSatisfy { $0.finishSeconds == nil })
            XCTAssertEqual(missed(events), want, "bound \(bound)")
        }
    }

    func testAFinishEnteredAcrossADropoutWithoutTheLastCheckpointWarns() throws {
        // 4 m/s to 360 m, then 90 s with no fix, then 30 m past the finish
        // line: past the box's depth, across a gap the line rule refuses.
        var fixes = path([(-10, 0), (360, 0)])
        fixes.append(Fix(lat: 37.5, lng: east(430), tMs: fixes.last!.tMs + 90_000))
        let events = feed(try offPathTimer(), fixes)
        XCTAssertTrue(events.allSatisfy { $0.finishSeconds == nil })
        XCTAssertEqual(missed(events), [3])
    }

    func testTheMissedCheckpointClearsOnTheFixThatPassesIt() throws {
        // The timer's missedCheckpoint reads the followed start's cursor as it
        // stands, so a fix that passes the checkpoint clears it at once, even
        // one the timer does not accept (a repeated timestamp).
        let timer = try checkpointTimer()
        let out = path([(-10, 0), (150, 0), (200, 80), (250, 0)])
        _ = feed(timer, out)
        XCTAssertEqual(timer.missedCheckpoint, 2)
        _ = timer.offer(lat: 37.5, lng: east(200), tMs: out.last!.tMs)
        XCTAssertNil(timer.missedCheckpoint)
    }

    // MARK: - The physics check (decisions § 2616)

    private func physicsFixture() throws -> [String: Any] {
        try json("fixtures/segment_effort_physics_cases.json")
    }

    func testTheWorldBestFollowsTheSharedRecordTable() throws {
        let rows = try XCTUnwrap(physicsFixture()["worldBest"] as? [[String: Any]])
        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            let distance = d(row["distance_m"])
            let got = EffortPhysics.worldBestSeconds(distance)
            if row["seconds"] is NSNull {
                XCTAssertNil(got, "\(distance) m")
            } else {
                XCTAssertEqual(try XCTUnwrap(got, "\(distance) m"), d(row["seconds"]), accuracy: 1e-6, "\(distance) m")
            }
        }
    }

    /// Every case of the table the phone, web and server are held to: the
    /// wrist refuses exactly what segment-match refuses, for the same reason.
    func testThePhysicsCheckRefusesWhatTheServerRefuses() throws {
        let cases = try XCTUnwrap(physicsFixture()["cases"] as? [[String: Any]])
        var reasons = Set<String>()
        for c in cases {
            let name = c["name"] as? String ?? "?"
            let track = try (c["track"] as? [[String: Any]] ?? []).map { p in
                EffortPhysics.Fix(
                    lat: d(p["lat"]), lng: d(p["lng"]),
                    tMs: try (p["ts"] as? String).map { try epochMs($0) },
                    mocked: p["mocked"] as? Bool == true,
                    offTrack: p["offTrack"] as? Bool == true
                )
            }
            let got = EffortPhysics.refusal(
                track: track,
                startedAtMs: try epochMs(try XCTUnwrap(c["started_at"] as? String, name)),
                timeSeconds: d(c["time_seconds"]),
                segmentDistanceM: d(c["distance_m"]),
                activityType: c["activity_type"] as? String
            )
            XCTAssertEqual(got?.rawValue, c["refusal"] as? String, name)
            if let reason = c["refusal"] as? String { reasons.insert(reason) }
        }
        XCTAssertEqual(reasons, ["mocked_location", "teleport", "over_sprint_ceiling", "beats_world_best"],
                       "the table exercises every refusal")
    }

    /// `seconds` fixes a second at `mps` due east from `fromX`.
    private func runEast(fromX: Double, mps: Double, seconds: Int, t0: Double = 1_800_000_000_000) -> [Fix] {
        (0...seconds).map { Fix(lat: 37.5, lng: east(fromX + mps * Double($0)), tMs: t0 + Double($0) * 1000) }
    }

    private func straightTimer(distanceM: Double = 400, activityType: String? = "run") throws -> CourseBoxTimer {
        try XCTUnwrap(CourseBoxTimer(
            startGate: straightStart,
            endGate: Gate(lat: 37.5, lng: east(distanceM), bearingDeg: 90, halfWidthM: 15),
            distanceM: distanceM, activityType: activityType))
    }

    func testAMockedFixInTheLapIsRefusedNeverFinished() throws {
        let timer = try straightTimer()
        var events: [CourseTimingEvent] = []
        for (i, fix) in runEast(fromX: -10, seconds: 107).enumerated() {
            events += timer.offer(lat: fix.lat, lng: fix.lng, tMs: fix.tMs, mocked: i == 50)
        }
        XCTAssertFalse(events.contains { $0.finishSeconds != nil }, "never Finished!")
        XCTAssertTrue(events.contains(.refused(.mockedLocation)))
        XCTAssertEqual(try XCTUnwrap(timer.bestSeconds), 100, accuracy: 0.001, "the box rule still timed the lap")
        XCTAssertEqual(timer.bestRefusal, .mockedLocation)
        XCTAssertNil(timer.settle())
    }

    func testAMockedFixBeforeTheLapIsNotTheLaps() throws {
        // The start is crossed between fix 2 and fix 3; fix 1 is outside the
        // effort's stretch, as the server reads it.
        let timer = try straightTimer()
        var events: [CourseTimingEvent] = []
        for (i, fix) in runEast(fromX: -10, seconds: 107).enumerated() {
            events += timer.offer(lat: fix.lat, lng: fix.lng, tMs: fix.tMs, mocked: i == 1)
        }
        XCTAssertEqual(try XCTUnwrap(events.compactMap(\.finishSeconds).first), 100, accuracy: 0.001)
        XCTAssertNil(timer.bestRefusal)
    }

    func testAMockedFixOffTheLineStillRefusesTheLap() throws {
        let timer = try straightTimer()
        var events: [CourseTimingEvent] = []
        for (i, fix) in runEast(fromX: -10, seconds: 107).enumerated() {
            events += timer.offer(lat: fix.lat, lng: fix.lng, tMs: fix.tMs)
            if i == 50 { timer.offerOffTrack(tMs: fix.tMs + 500, mocked: true) }
        }
        XCTAssertFalse(events.contains { $0.finishSeconds != nil })
        XCTAssertEqual(timer.bestRefusal, .mockedLocation)
    }

    func testAFootTimeOverTheCeilingIsRefusedAndTheSameRideStands() throws {
        // 400 m at 20 m/s: 20 s line to line.
        let onFoot = try straightTimer(activityType: "run")
        let foot = runEast(fromX: -10, mps: 20, seconds: 22).flatMap { onFoot.offer(lat: $0.lat, lng: $0.lng, tMs: $0.tMs) }
        XCTAssertTrue(foot.contains(.refused(.overSprintCeiling)))
        XCTAssertFalse(foot.contains { $0.finishSeconds != nil })

        let unknown = try straightTimer(activityType: nil)
        _ = runEast(fromX: -10, mps: 20, seconds: 22).flatMap { unknown.offer(lat: $0.lat, lng: $0.lng, tMs: $0.tMs) }
        XCTAssertEqual(unknown.bestRefusal, .overSprintCeiling, "no activity type is held as on foot")

        let ride = try straightTimer(activityType: "cycle")
        let wheels = runEast(fromX: -10, mps: 20, seconds: 22).flatMap { ride.offer(lat: $0.lat, lng: $0.lng, tMs: $0.tMs) }
        XCTAssertEqual(try XCTUnwrap(wheels.compactMap(\.finishSeconds).first), 20, accuracy: 0.001)
        XCTAssertNil(ride.bestRefusal)
    }

    func testAJumpBetweenFixesIsRefused() throws {
        // 4 m/s, then 120 m further along the line in one second at x = 230,
        // then 4 m/s again across the finish: the length still fits the guard,
        // so the box rule times the lap, and the jump is a teleport.
        let timer = try straightTimer()
        let t0 = 1_800_000_000_000.0
        let fixes = (0...80).map { t -> Fix in
            let x = t <= 60 ? -10 + 4 * Double(t) : 350 + 4 * Double(t - 61)
            return Fix(lat: 37.5, lng: east(x), tMs: t0 + Double(t) * 1000)
        }
        let events = fixes.flatMap { timer.offer(lat: $0.lat, lng: $0.lng, tMs: $0.tMs) }
        XCTAssertTrue(events.contains(.refused(.teleport)))
        XCTAssertFalse(events.contains { $0.finishSeconds != nil })
        XCTAssertNotNil(timer.bestSeconds, "the box rule timed it")
    }

    /// The timer keeps only the fixes a lap still to finish can read: a long
    /// wait at the start does not grow it, and a lap longer than the prune
    /// step still finds the mocked fix at its start.
    func testTheStoredFixesStayBoundedAndTheLapKeepsItsOwn() throws {
        let t0 = 1_800_000_000_000.0
        let waiting = try straightTimer()
        for s in 0..<2400 {
            _ = waiting.offer(lat: 37.5, lng: east(-10), tMs: t0 + Double(s) * 1000, mocked: s == 5)
        }
        XCTAssertLessThan(waiting.history.count, 700, "40 minutes at the line is not kept")
        let lap = runEast(fromX: -10, seconds: 107, t0: t0 + 2_400_000)
            .flatMap { waiting.offer(lat: $0.lat, lng: $0.lng, tMs: $0.tMs) }
        XCTAssertEqual(try XCTUnwrap(lap.compactMap(\.finishSeconds).first), 100, accuracy: 0.001)

        // 5 km at 4 m/s, 1250 fixes, with a mocked one just past the start.
        let long = try straightTimer(distanceM: 5000)
        let events = runEast(fromX: -10, seconds: 1257).enumerated()
            .flatMap { i, fix in long.offer(lat: fix.lat, lng: fix.lng, tMs: fix.tMs, mocked: i == 10) }
        XCTAssertTrue(events.contains(.refused(.mockedLocation)))
        XCTAssertEqual(try XCTUnwrap(long.bestSeconds), 1250, accuracy: 0.001)
    }

    func testARefusedLapSaysItWontCountAndBuzzesAWarning() {
        var display = CourseTimingDisplay.next(nil, after: [.started(atMs: 0)])
        XCTAssertEqual(CourseTimingDisplay.haptic(for: [.refused(.teleport)], before: display), .refused)
        display = CourseTimingDisplay.next(display, after: [.refused(.teleport), .started(atMs: 1)])
        XCTAssertEqual(display, .refused(laps: 1), "the next lap's start keeps the line")
        XCTAssertNil(CourseTimingDisplay.haptic(for: [.started(atMs: 2)], before: display), "no start buzz after it")
        XCTAssertEqual(CourseTimingDisplay.next(display, after: [.checkpoint(number: 1, count: 2)]), display)
        XCTAssertEqual(CourseTimingDisplay.reconcile(display, missed: nil), display)
        display = CourseTimingDisplay.next(display, after: [.finished(startMs: 0, endMs: 90_000)])
        XCTAssertEqual(display, .finished(seconds: 90, laps: 2), "a faster lap that stands counts")
        display = CourseTimingDisplay.next(display, after: [.refused(.overSprintCeiling)])
        XCTAssertEqual(display, .refused(laps: 3), "a faster lap the board refuses leaves the run no time")
        XCTAssertEqual(CourseTimingDisplay.refused(laps: 1).glanceLine,
                       String(localized: "This won't count as a course time. Your run is still saved."))
    }

    func testTheRecorderSaysARunWithASimulatedFixWontCount() throws {
        let wm = WorkoutManager()
        var buzzes: [CourseTimingHaptic] = []
        wm.courseHaptic = { buzzes.append($0) }
        wm.armCourseTiming(ParkCourse(id: "c1", name: "Straight", distanceMetres: 400,
                                      startGate: straightStart, endGate: straightFinish,
                                      checkpointLatitudes: [], checkpointLongitudes: []))
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let fixes = (0...107).map { i -> CLLocation in
            CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: 37.5, longitude: east(-10 + 4 * Double(i))),
                altitude: 10, horizontalAccuracy: 5, verticalAccuracy: 5,
                course: -1, courseAccuracy: -1, speed: -1, speedAccuracy: -1,
                timestamp: t0.addingTimeInterval(Double(i)),
                sourceInfo: CLLocationSourceInformation(softwareSimulationState: i == 50,
                                                        andExternalAccessoryState: false)
            )
        }
        wm.locationManager(CLLocationManager(), didUpdateLocations: Array(fixes.prefix(50)))
        XCTAssertEqual(wm.courseTiming, .timing)
        wm.locationManager(CLLocationManager(), didUpdateLocations: Array(fixes.dropFirst(50)))
        XCTAssertEqual(wm.courseTiming, .refused(laps: 1))
        XCTAssertEqual(buzzes, [.started, .refused], "a warning, never the finish buzz")
    }
}
