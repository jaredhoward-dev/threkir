import Foundation
import CoreLocation
import WatchKit

/// The fix that takes the runner off the route they follow, read from the
/// route model (`RouteFollower`): off past 40 m once the route is joined, back
/// on within 20 m, never on the way to it and never after it is complete. The
/// same limits as the phone and Wear OS, because it is the same model.
struct OffRouteLatch {
    private(set) var isOffRoute = false

    /// Feed the model's answer for one fix; true exactly on the fix that
    /// leaves the route.
    mutating func update(_ progress: RouteProgress) -> Bool {
        let off = progress.state == .offRoute
        let left = off && !isOffRoute
        isOffRoute = off
        return left
    }
}

/// Follows the armed route with the shared route model and publishes what the
/// run screen shows of it.
class RouteNavigator: ObservableObject {
    @Published var isOffRoute = false
    /// Distance to the nearest point of the route. Nil with no line to follow
    /// or after a fix that is not a position.
    @Published var deviationMetres: Double?
    /// Route left to the end the runner is heading for. Nil until the route
    /// is joined and again once it is complete: there is no "to go" to show
    /// on the way to the start or after the finish.
    @Published var remainingMetres: Double?

    private let follower: RouteFollower?
    private var latch = OffRouteLatch()
    private var replay: RouteReplay?
    /// The run distance when the follower last heard of the runner: what a
    /// weak fix has added since is what it is credited.
    private var heardAtMetres = 0.0

    /// The model's whole answer after the latest fix.
    var progress: RouteProgress? { follower?.progress }

    /// Auxiliary effect seam: fired once per off-route transition, after
    /// every published value is already set, so nothing it does can
    /// disturb the core update (layered-resilience contract).
    var playOffRouteHaptic: () -> Void = {
        WKInterfaceDevice.current().play(.notification)
    }

    init(routePoints: [CLLocation]) {
        let line = RouteLine.of(routePoints.map {
            LinePoint(lat: $0.coordinate.latitude, lng: $0.coordinate.longitude)
        })
        follower = line.map(RouteFollower.init)
    }

    /// A fix the recording trusts for position, with the run's distance
    /// through it.
    func update(currentLocation: CLLocation, runMetres: Double? = nil) {
        if let runMetres { heardAtMetres = runMetres }
        let fix = LinePoint(
            lat: currentLocation.coordinate.latitude,
            lng: currentLocation.coordinate.longitude
        )
        guard let progress = follower?.update(fix) else {
            // No line, or a non-finite fix: publish honest nils. The
            // latch is left alone so one bad fix can't clear a real
            // off-route state and re-fire the haptic on the next good one.
            deviationMetres = nil
            remainingMetres = nil
            return
        }
        let left = latch.update(progress)
        publish(progress)
        if left { playOffRouteHaptic() }
    }

    /// A fix that counted toward distance but is too weak to place the
    /// runner: the model is credited what the run gained, never the position.
    func creditWeakFix(runMetres: Double) {
        let gained = runMetres - heardAtMetres
        heardAtMetres = runMetres
        guard let progress = follower?.credit(gained) else { return }
        publish(progress)
    }

    /// Start catching up on a continued run from the track it stored.
    /// `storedPoints` may count points that are never offered.
    func beginRestore(storedPoints: Int) {
        guard let follower else { return }
        follower.reset()
        replay = RouteReplay(trackPoints: storedPoints, segments: follower.line.segments)
    }

    func restore(latitude: Double, longitude: Double) {
        guard let follower else { return }
        replay?.offer(LinePoint(lat: latitude, lng: longitude), to: follower)
    }

    /// The run is where its stored track ends, without a buzz: the runner
    /// felt any off-route alert when it happened.
    func finishRestore(runMetres: Double) {
        heardAtMetres = runMetres
        guard let follower else { return }
        replay?.finish(follower)
        replay = nil
        guard let progress = follower.progress else { return }
        _ = latch.update(progress)
        publish(progress)
    }

    private func publish(_ progress: RouteProgress) {
        deviationMetres = progress.offRouteM
        remainingMetres = progress.state == .complete ? nil : progress.remainingM
        isOffRoute = latch.isOffRoute
    }
}

// MARK: - Display shaping

/// Turns the navigator's published values into what the run screen renders.
/// Pure and unit-tested separately from the SwiftUI view.
enum RouteGuidance {
    enum Status: Equatable {
        case onRoute
        case offRoute
        /// No projection is available — a degenerate route, or a fix the
        /// geometry refused. Distinct from `onRoute` on purpose: a runner
        /// shown nothing cannot tell "you are on the line" from "the watch
        /// has lost track of the line".
        case unknown
    }

    /// A latched off-route state outranks a missing deviation, so one bad fix
    /// cannot downgrade a live alert to "unknown" and back.
    static func status(isOffRoute: Bool, deviationMetres: Double?) -> Status {
        if isOffRoute { return .offRoute }
        return deviationMetres == nil ? .unknown : .onRoute
    }

    /// Distance still to run, in the user's preferred unit. Nil when the
    /// navigator has no projection to report.
    static func remainingText(metres: Double?, locale: Locale = .current) -> String? {
        guard let metres, metres.isFinite, metres >= 0 else { return nil }
        return RunFormat.distance(metres: metres, fractionDigits: 2, locale: locale)
    }

    /// How far off the line the runner is, in the unit they read at that
    /// size: whole metres, or whole yards for a runner who uses miles
    /// (`RunFormat.shortDistance`, the phone's and Wear OS's rule).
    static func deviationText(metres: Double?, locale: Locale = .current) -> String? {
        guard let metres, metres.isFinite, metres >= 0 else { return nil }
        return RunFormat.shortDistance(metres: metres, locale: locale)
    }
}
