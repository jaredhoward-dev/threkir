import 'package:core_models/core_models.dart';

import 'pace_readiness.dart';

/// A point-in-time snapshot emitted during a live recording session.
class RunSnapshot {
  final Duration elapsed;
  final double distanceMetres;

  /// Rolling pace, s/km, over the GPS distance estimator's last ~200 m. Null
  /// until five fixes have landed since the last pause, resume or re-anchored
  /// GPS gap and the window spans [paceIsReady]'s 50 m and 20 s.
  final double? currentPaceSecondsPerKm;

  /// Latest GPS fix, if any. Null during the initial warmup and for indoor
  /// runs where location services were never available — the stopwatch
  /// keeps ticking and the live map falls back to its "Waiting for GPS..."
  /// placeholder until a fix arrives.
  final Waypoint? currentPosition;

  /// Wall-clock time the fix in [currentPosition] was accepted from the
  /// sensor, or null while no fix has arrived. The 1-second timer re-emits
  /// the LAST fix on every tick, so the arrival time of a snapshot is not
  /// the age of its position — anything deciding "is the GPS still alive"
  /// (a lost-signal banner, a spectator ping, a cut-off projection) must
  /// threshold on this and never on `currentPosition != null`.
  final DateTime? positionFixedAt;

  /// Wall-clock time the distance estimator last took a fix, or null before
  /// the first. Under canopy the estimator keeps 20-50 m fixes that never
  /// become [currentPosition], so distance can be advancing while
  /// [positionFixedAt] ages: "has distance stopped" reads the later of the
  /// two, "is the blue dot current" reads [positionFixedAt] alone.
  final DateTime? distanceFixedAt;

  /// False when [currentPosition] is a fix the distance filter REJECTED
  /// (jitter below the movement threshold, or an implausible teleport). It
  /// still drives the blue dot at sensor rate, but it must never advance
  /// route progress — a rejected teleport would otherwise latch every
  /// course-marker cue it skipped over.
  final bool positionTrusted;

  /// Distance to the nearest point of the selected route
  /// ([RouteProgress.offRouteM]). Null when no route is selected.
  final double? offRouteDistanceMetres;

  /// Route left to the end the runner is heading for
  /// ([RouteProgress.remainingM]). Null when no route is selected, and until
  /// the runner has joined it.
  final double? routeRemainingMetres;

  /// Where on the selected route the runner is, in metres from its first
  /// point ([RouteProgress.alongM]): the lap and leg they are actually on, so
  /// consumers placing the runner on the route (turn cues, course markers,
  /// cut-off ETAs) read it rather than re-projecting [currentPosition] onto
  /// the whole line. Null when no route is selected, and until the runner has
  /// joined it.
  final double? routeAlongMetres;

  /// Everything the route model says about where the runner is on the
  /// selected route: what to show (approaching, following, off route,
  /// complete), the direction of travel, the lap, how far "to go" can be
  /// trusted and the way back. The three fields above are read from it. Null
  /// when no route is selected.
  final RouteProgress? routeProgress;

  /// The run's line so far (unmodifiable): the fixes that passed the
  /// recorder's accuracy and movement gates. Everything live reads this — the
  /// map, route progress, elevation, climb — and none of it is ever flagged
  /// [Waypoint.offTrack].
  final List<Waypoint> track;

  /// Every fix stored so far (unmodifiable): [track]'s points plus each fix
  /// the distance estimator took off the line, flagged [Waypoint.offTrack],
  /// in recording order. What [RunRecorder.stop] saves, so the crash
  /// checkpoint persists this and nothing live draws from it.
  final List<Waypoint> storedTrack;

  /// True when the most recent GPS fix was rejected outright (stating worse
  /// than the estimator's 50 m cap, or invalid), so distance is not
  /// advancing even though the stopwatch keeps ticking. A 20-50 m canopy fix
  /// the estimator keeps does not set it: distance still moves. Lets the UI
  /// disclose "distance paused" instead of looking frozen. Cleared as soon
  /// as a fix passes the gate again. Always false before the first dropped
  /// fix and for indoor / no-GPS runs.
  final bool weakGps;

  const RunSnapshot({
    required this.elapsed,
    required this.distanceMetres,
    this.currentPaceSecondsPerKm,
    this.currentPosition,
    this.positionFixedAt,
    this.distanceFixedAt,
    this.positionTrusted = true,
    this.offRouteDistanceMetres,
    this.routeRemainingMetres,
    this.routeAlongMetres,
    this.routeProgress,
    this.track = const [],
    this.storedTrack = const [],
    this.weakGps = false,
  });
}
