import XCTest
@testable import WatchApp

/// Replays `fixtures/route_follow_cases.json`, which the web model writes
/// (`pnpm gen:route-follow`), through the Swift port in `RouteFollower.swift`:
/// every fix of every case, every column of `answers` and `more`. A change to
/// the model or to the fixture fails here until the port follows.
final class RouteFollowFixtureTests: XCTestCase {
    private static let mPerDeg = 6_371_000.0 * Double.pi / 180

    private struct Case {
        let key: String
        let line: [LinePoint]
        let fixes: [LinePoint]
        let weakSpans: [Range<Int>]
        let answers: [[Any]]
        let more: [[Any]]
    }

    private func loadCases(file: StaticString = #filePath) throws -> [Case] {
        let url = URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent() // WatchAppTests
            .deletingLastPathComponent() // watch_ios
            .deletingLastPathComponent() // apps
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("fixtures/route_follow_cases.json")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        let fixture = try XCTUnwrap(object as? [String: Any])
        let origin = try XCTUnwrap(fixture["origin"] as? [String: Double])
        let lat0 = try XCTUnwrap(origin["lat"])
        let lng0 = try XCTUnwrap(origin["lng"])
        func points(_ raw: Any?) throws -> [LinePoint] {
            try XCTUnwrap(raw as? [[Double]]).map {
                LinePoint(
                    lat: lat0 + $0[1] / Self.mPerDeg,
                    lng: lng0 + $0[0] / (Self.mPerDeg * cos(lat0 * Double.pi / 180))
                )
            }
        }
        return try XCTUnwrap(fixture["cases"] as? [[String: Any]]).map { c in
            Case(
                key: try XCTUnwrap(c["key"] as? String),
                line: try points(c["line"]),
                fixes: try points(c["fixes"]),
                weakSpans: try XCTUnwrap(c["credit"] as? [[Int]]).map { $0[0]..<$0[1] },
                answers: try XCTUnwrap(c["answers"] as? [[Any]]),
                more: try XCTUnwrap(c["more"] as? [[Any]])
            )
        }
    }

    private func follow(_ c: Case) throws -> [RouteProgress] {
        let follower = RouteFollower(try XCTUnwrap(RouteLine.of(c.line)))
        return try c.fixes.indices.map { i in
            if c.weakSpans.contains(where: { $0.contains(i) }) {
                return try XCTUnwrap(
                    follower.credit(RouteFollow.metresBetween(c.fixes[i - 1], c.fixes[i])))
            }
            return try XCTUnwrap(follower.update(c.fixes[i]))
        }
    }

    private func number(_ raw: Any) -> Double? {
        raw is NSNull ? nil : (raw as? NSNumber)?.doubleValue
    }

    private func metres(_ raw: Any, _ actual: Double?, _ at: String) {
        guard let expected = number(raw) else { return XCTAssertNil(actual, at) }
        XCTAssertEqual(actual ?? .nan, expected, accuracy: 0.2, at)
    }

    private func degrees(_ raw: Any, _ actual: Double?, _ at: String) {
        guard let expected = number(raw) else { return XCTAssertNil(actual, at) }
        guard let actual else { return XCTFail("\(at): nil, expected \(expected)") }
        XCTAssertLessThanOrEqual(abs(RouteFollow.turnBetween(actual, expected)), 0.2, at)
    }

    func testTheFixtureHoldsTheRunsTheModelIsHeldTo() throws {
        let cases = try loadCases()
        XCTAssertGreaterThanOrEqual(cases.count, 22)
        XCTAssertGreaterThanOrEqual(cases.filter { !$0.weakSpans.isEmpty }.count, 2)
        for c in cases {
            XCTAssertGreaterThan(c.fixes.count, 100, "\(c.key) has no run in it")
        }
    }

    func testEveryCaseGivesTheModelsAnswerAtEveryFix() throws {
        for c in try loadCases() {
            let answers = try follow(c)
            XCTAssertEqual(answers.count, c.answers.count, c.key)
            XCTAssertEqual(answers.count, c.more.count, c.key)
            guard answers.count == c.answers.count, answers.count == c.more.count else { continue }
            for (i, p) in answers.enumerated() {
                let a = c.answers[i]
                let at = "\(c.key) fix \(i)"
                XCTAssertEqual(p.joined, number(a[0]) == 1, "\(at): joined")
                metres(a[1], p.alongM, "\(at): along")
                metres(a[2], p.remainingM, "\(at): to go")
                metres(a[3], p.offRouteM, "\(at): off")
                let direction: RouteDirection
                switch a[4] as? String {
                case "f": direction = .forward
                case "r": direction = .reverse
                default: direction = .unknown
                }
                XCTAssertEqual(p.direction, direction, "\(at): direction")
                XCTAssertEqual(Double(p.lap), number(a[5]), "\(at): lap")
                XCTAssertEqual(p.complete, number(a[6]) == 1, "\(at): complete")
                XCTAssertEqual(p.held, number(a[7]) == 1, "\(at): held")
                let m = c.more[i]
                let state: RouteState
                switch m[0] as? String {
                case "a": state = .approaching
                case "f": state = .following
                case "o": state = .offRoute
                default: state = .complete
                }
                XCTAssertEqual(p.state, state, "\(at): state")
                let basis: ProgressBasis
                switch m[1] as? String {
                case "m": basis = .matched
                case "e": basis = .estimated
                default: basis = .held
                }
                XCTAssertEqual(p.basis, basis, "\(at): basis")
                XCTAssertEqual(Double(p.lapsDone), number(m[2]), "\(at): laps done")
                degrees(m[3], p.headingDeg, "\(at): heading")
                metres(m[4], p.back?.alongM, "\(at): back along")
                metres(m[5], p.back?.remainingM, "\(at): back to go")
                degrees(m[6], p.back?.bearingDeg, "\(at): back bearing")
                degrees(m[7], p.back?.turnDeg, "\(at): back turn")
            }
        }
    }

    func testAReplayedRunEndsWhereTheRunItReplaysEnded() throws {
        for c in try loadCases() where c.weakSpans.isEmpty {
            let line = try XCTUnwrap(RouteLine.of(c.line))
            let live = RouteFollower(line)
            c.fixes.forEach { live.update($0) }
            let restored = RouteFollower(line)
            restored.replay(c.fixes)
            XCTAssertEqual(restored.progress, live.progress, c.key)
        }
    }

    func testAReplayFedInStridesStillEndsOnTheRunsLastPoint() throws {
        let c = try XCTUnwrap(try loadCases().first { $0.key == "out_and_back" })
        let line = try XCTUnwrap(RouteLine.of(c.line))
        let live = RouteFollower(line)
        c.fixes.forEach { live.update($0) }
        // 501 fixes on two segments, priced as if the budget allowed one in three.
        var replay = RouteReplay(
            trackPoints: Int(RouteFollow.replayBudget), segments: 3)
        XCTAssertEqual(replay.stride, 3)
        let restored = RouteFollower(line)
        c.fixes.forEach { replay.offer($0, to: restored) }
        replay.finish(restored)
        let ended = try XCTUnwrap(restored.progress)
        let was = try XCTUnwrap(live.progress)
        XCTAssertEqual(ended.remainingM ?? -1, was.remainingM ?? -2, accuracy: 0.5)
        XCTAssertEqual(ended.direction, was.direction)
        XCTAssertEqual(ended.state, was.state)
        XCTAssertEqual(RouteReplay(trackPoints: 5_000, segments: 511).stride, 1)
        XCTAssertEqual(RouteReplay(trackPoints: 360_000, segments: 511).stride, 4)
    }

    func testALineWithNothingToFollowIsRefusedAndABadFixChangesNothing() throws {
        let a = LinePoint(lat: 10, lng: 20)
        XCTAssertNil(RouteLine.of([]))
        XCTAssertNil(RouteLine.of([a]))
        XCTAssertNil(RouteLine.of([a, a]))
        XCTAssertNil(RouteLine.of([a, LinePoint(lat: .nan, lng: 20)]))
        let follower = RouteFollower(try XCTUnwrap(RouteLine.of([a, LinePoint(lat: 10.01, lng: 20)])))
        XCTAssertNil(follower.credit(25))
        let first = follower.update(a)
        XCTAssertNil(follower.update(LinePoint(lat: .nan, lng: 20)))
        XCTAssertEqual(follower.progress, first)
    }
}
