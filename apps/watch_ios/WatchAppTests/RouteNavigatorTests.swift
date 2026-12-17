import XCTest
import CoreLocation
@testable import WatchApp

/// The run screen's reading of the route model: what `RouteNavigator`
/// publishes, when it buzzes, and how a continued run finds its place again.
/// The model itself is held to the shared fixture by `RouteFollowFixtureTests`.
final class RouteNavigatorTests: XCTestCase {
    private static let metresPerDegree = 6_371_000.0 * Double.pi / 180.0

    private func point(east: Double, north: Double = 0) -> CLLocation {
        CLLocation(
            latitude: north / Self.metresPerDegree,
            longitude: east / Self.metresPerDegree
        )
    }

    /// 300 m due east.
    private var straight: [CLLocation] {
        [point(east: 0), point(east: 100), point(east: 200), point(east: 300)]
    }

    /// On the straight and 50 m along it, direction known.
    private func underWay(haptic: @escaping () -> Void = {}) -> RouteNavigator {
        let navigator = RouteNavigator(routePoints: straight)
        navigator.playOffRouteHaptic = haptic
        for east in stride(from: 0.0, through: 50, by: 10) {
            navigator.update(currentLocation: point(east: east))
        }
        return navigator
    }

    // MARK: - Off route

    func testNavigatorPublishesTheModelAndFiresHapticOncePerTransition() {
        var haptics = 0
        let navigator = underWay { haptics += 1 }
        XCTAssertFalse(navigator.isOffRoute)
        XCTAssertEqual(navigator.deviationMetres ?? -1, 0, accuracy: 0.5)
        XCTAssertEqual(navigator.remainingMetres ?? -1, 250, accuracy: 1)
        XCTAssertEqual(haptics, 0)

        // Exactly 40 m off is still on the route.
        navigator.update(currentLocation: point(east: 60, north: 39.9))
        XCTAssertFalse(navigator.isOffRoute)
        navigator.update(currentLocation: point(east: 70, north: 50))
        XCTAssertTrue(navigator.isOffRoute)
        XCTAssertEqual(navigator.deviationMetres ?? -1, 50, accuracy: 0.5)
        XCTAssertEqual(haptics, 1)

        // Staying out does not re-fire, and between 20 m and 40 m is still out.
        navigator.update(currentLocation: point(east: 80, north: 60))
        navigator.update(currentLocation: point(east: 90, north: 25))
        XCTAssertTrue(navigator.isOffRoute)
        XCTAssertEqual(haptics, 1)

        // Within 20 m clears and re-arms.
        navigator.update(currentLocation: point(east: 100, north: 19))
        XCTAssertFalse(navigator.isOffRoute)
        navigator.update(currentLocation: point(east: 110, north: 30))
        XCTAssertFalse(navigator.isOffRoute, "30 m after a return is inside the limit")
        XCTAssertEqual(haptics, 1)

        navigator.update(currentLocation: point(east: 120, north: 50))
        XCTAssertTrue(navigator.isOffRoute)
        XCTAssertEqual(haptics, 2)
    }

    func testNavigatorNeutralOnDegenerateRoute() {
        let navigator = RouteNavigator(routePoints: [point(east: 0)])
        var haptics = 0
        navigator.playOffRouteHaptic = { haptics += 1 }
        navigator.update(currentLocation: point(east: 500))
        navigator.creditWeakFix(runMetres: 80)
        XCTAssertFalse(navigator.isOffRoute)
        XCTAssertNil(navigator.deviationMetres)
        XCTAssertNil(navigator.remainingMetres)
        XCTAssertNil(navigator.progress)
        XCTAssertEqual(haptics, 0)
    }

    func testNavigatorKeepsLatchAcrossANonFiniteFix() {
        var haptics = 0
        let navigator = underWay { haptics += 1 }
        navigator.update(currentLocation: point(east: 60, north: 50))
        XCTAssertTrue(navigator.isOffRoute)
        XCTAssertEqual(haptics, 1)

        // One bad fix publishes honest nils but neither clears the latch
        // nor re-fires the haptic on the next good off-route fix.
        navigator.update(currentLocation: CLLocation(latitude: .nan, longitude: 0))
        XCTAssertNil(navigator.deviationMetres)
        XCTAssertNil(navigator.remainingMetres)
        XCTAssertTrue(navigator.isOffRoute)

        navigator.update(currentLocation: point(east: 65, north: 55))
        XCTAssertTrue(navigator.isOffRoute)
        XCTAssertEqual(haptics, 1)
    }

    // MARK: - Before the route and after it

    func testARunnerOnTheWayToTheRouteIsShownNoProgressAndIsNotOffIt() {
        let navigator = RouteNavigator(routePoints: straight)
        var haptics = 0
        navigator.playOffRouteHaptic = { haptics += 1 }
        for north in [300.0, 200, 100, 60] {
            navigator.update(currentLocation: point(east: 150, north: north))
            XCTAssertEqual(navigator.progress?.state, .approaching)
            XCTAssertNil(navigator.remainingMetres, "no \"to go\" before the route is joined")
            XCTAssertFalse(navigator.isOffRoute)
            XCTAssertEqual(navigator.deviationMetres ?? -1, north, accuracy: 0.5)
        }
        XCTAssertEqual(haptics, 0)
        XCTAssertEqual(
            RouteGuidance.status(isOffRoute: navigator.isOffRoute, deviationMetres: navigator.deviationMetres),
            .onRoute, "nothing is drawn: neither off route nor position unknown")
    }

    func testOnceTheRouteIsCompleteToGoAndOffRouteRetire() {
        var haptics = 0
        let navigator = underWay { haptics += 1 }
        for east in stride(from: 60.0, through: 300, by: 10) {
            navigator.update(currentLocation: point(east: east))
        }
        XCTAssertEqual(navigator.progress?.state, .complete)
        XCTAssertNil(navigator.remainingMetres)
        // Running on home, far from the line.
        navigator.update(currentLocation: point(east: 300, north: 150))
        XCTAssertEqual(navigator.progress?.state, .complete)
        XCTAssertFalse(navigator.isOffRoute)
        XCTAssertNil(navigator.remainingMetres)
        XCTAssertEqual(haptics, 0)
    }

    // MARK: - Weak GPS

    func testAWeakFixIsCreditedAsDistanceNotMatchedAsAPosition() {
        let navigator = underWay()
        navigator.update(currentLocation: point(east: 60), runMetres: 60)
        XCTAssertEqual(navigator.remainingMetres ?? -1, 240, accuracy: 1)
        // Under 20 m credited is the ordinary lag between two fixes.
        navigator.creditWeakFix(runMetres: 75)
        XCTAssertEqual(navigator.remainingMetres ?? -1, 240, accuracy: 1)
        XCTAssertEqual(navigator.progress?.basis, .matched)
        navigator.creditWeakFix(runMetres: 100)
        XCTAssertEqual(navigator.remainingMetres ?? -1, 200, accuracy: 1)
        XCTAssertEqual(navigator.progress?.basis, .estimated)
        XCTAssertEqual(navigator.deviationMetres ?? -1, 0, accuracy: 0.5,
                       "the weak fix's own position is never read")
        navigator.update(currentLocation: point(east: 110), runMetres: 110)
        XCTAssertEqual(navigator.remainingMetres ?? -1, 190, accuracy: 1)
        XCTAssertEqual(navigator.progress?.basis, .matched)
    }

    // MARK: - Following a route that passes the same place twice

    /// 500 m square, start == finish, run anticlockwise: east, north, west,
    /// south. The closing leg runs down x = 0 into the start.
    private var squareLoop: [CLLocation] {
        [
            point(east: 0), point(east: 500), point(east: 500, north: 500),
            point(east: 0, north: 500), point(east: 0),
        ]
    }

    func testNavigatorLoopRunnerAtStartHasTheWholeLoopToGo() {
        let navigator = RouteNavigator(routePoints: squareLoop)
        navigator.playOffRouteHaptic = {}
        // 1 m east and 3 m north of the start: nearer the CLOSING leg (1 m)
        // than the opening one (3 m).
        navigator.update(currentLocation: point(east: 1, north: 3))
        XCTAssertEqual(navigator.remainingMetres ?? -1, 2000, accuracy: 5)
        XCTAssertEqual(navigator.deviationMetres ?? -1, 1, accuracy: 0.5)
        for step in 1...20 {
            navigator.update(currentLocation: point(east: 1 + Double(step) * 10, north: 3))
        }
        XCTAssertEqual(navigator.remainingMetres ?? -1, 1799, accuracy: 5)
        XCTAssertEqual(navigator.deviationMetres ?? -1, 3, accuracy: 0.5)
        XCTAssertFalse(navigator.isOffRoute)
    }

    private var outAndBack: [CLLocation] {
        [point(east: 0), point(east: 1000), point(east: 0)]
    }

    func testNavigatorOutAndBackRunnerPastTheTurnaroundIsOnTheReturnLeg() {
        let navigator = RouteNavigator(routePoints: outAndBack)
        navigator.playOffRouteHaptic = {}
        for metres in stride(from: 0.0, through: 1000, by: 10) {
            navigator.update(currentLocation: point(east: metres))
        }
        for metres in stride(from: 990.0, through: 900, by: -10) {
            navigator.update(currentLocation: point(east: metres))
        }
        XCTAssertEqual(navigator.remainingMetres ?? -1, 900, accuracy: 1)
        XCTAssertEqual(navigator.deviationMetres ?? -1, 0, accuracy: 0.5)
    }

    func testNavigatorStillFlagsARunnerWhoLeavesTheLoop() {
        let navigator = RouteNavigator(routePoints: squareLoop)
        var haptics = 0
        navigator.playOffRouteHaptic = { haptics += 1 }
        for step in 0...10 {
            navigator.update(currentLocation: point(east: Double(step) * 10))
        }
        for step in 1...12 {
            navigator.update(currentLocation: point(east: 100, north: Double(step) * 10))
        }
        // 120 m north of the opening leg is 100 m east of the closing one.
        XCTAssertEqual(navigator.deviationMetres ?? -1, 100, accuracy: 1)
        XCTAssertTrue(navigator.isOffRoute)
        XCTAssertEqual(haptics, 1)
        XCTAssertEqual(navigator.remainingMetres ?? -1, 1900, accuracy: 15,
                       "held where the runner left the line")
        XCTAssertEqual(navigator.progress?.held, true)
    }

    // MARK: - A continued run finds its place again (issue #1636)

    private func restore(_ navigator: RouteNavigator, track: [CLLocation], runMetres: Double) {
        navigator.beginRestore(storedPoints: track.count)
        for fix in track {
            navigator.restore(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude)
        }
        navigator.finishRestore(runMetres: runMetres)
    }

    func testNavigatorRestoredFromItsTrackIsOnTheReturnLeg() {
        // 500 m from the start is on both legs. With no memory the first fix
        // is read as the outbound one.
        let fresh = RouteNavigator(routePoints: outAndBack)
        fresh.playOffRouteHaptic = {}
        fresh.update(currentLocation: point(east: 500))
        XCTAssertEqual(fresh.remainingMetres ?? -1, 1500, accuracy: 3)

        let track = stride(from: 0.0, through: 1000, by: 10).map { point(east: $0) }
            + stride(from: 990.0, through: 520, by: -10).map { point(east: $0) }
        let resumed = RouteNavigator(routePoints: outAndBack)
        var haptics = 0
        resumed.playOffRouteHaptic = { haptics += 1 }
        restore(resumed, track: track, runMetres: 1480)
        XCTAssertEqual(resumed.remainingMetres ?? -1, 520, accuracy: 3,
                       "the place is published before the next fix arrives")
        XCTAssertEqual(resumed.progress?.direction, .forward)
        resumed.update(currentLocation: point(east: 500), runMetres: 1500)
        XCTAssertEqual(resumed.remainingMetres ?? -1, 500, accuracy: 3)
        XCTAssertEqual(haptics, 0)
    }

    func testARestoreNeverBuzzesAndComesBackOffRouteWhenTheRunWas() {
        let track = stride(from: 0.0, through: 100, by: 10).map { point(east: $0) }
            + stride(from: 10.0, through: 80, by: 10).map { point(east: 100, north: $0) }
        let navigator = RouteNavigator(routePoints: straight)
        var haptics = 0
        navigator.playOffRouteHaptic = { haptics += 1 }
        restore(navigator, track: track, runMetres: 180)
        XCTAssertTrue(navigator.isOffRoute)
        XCTAssertEqual(navigator.deviationMetres ?? -1, 80, accuracy: 0.5)
        XCTAssertEqual(haptics, 0, "the runner felt it when it happened")
        navigator.update(currentLocation: point(east: 100, north: 90))
        XCTAssertEqual(haptics, 0, "still the same departure")
    }

    func testARestoreWithNoTrackStartsFresh() {
        let navigator = RouteNavigator(routePoints: straight)
        navigator.playOffRouteHaptic = {}
        restore(navigator, track: [], runMetres: 0)
        XCTAssertNil(navigator.progress)
        XCTAssertNil(navigator.remainingMetres)
        XCTAssertFalse(navigator.isOffRoute)
    }
}
