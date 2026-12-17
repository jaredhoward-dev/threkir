/// How much of a saved route a finished run covered, in order: the one measure
/// behind attempts and bests on a route and which route an unlinked run is
/// offered (decisions § 3011). Dart twin of
/// `apps/web/src/lib/routes/route_coverage.ts`; both replay
/// `fixtures/route_coverage_cases.json` (`pnpm gen:route-coverage`).
///
/// The run's line is replayed through [RouteFollower], the model that places a
/// runner on a route while they record (decisions § 3006), so a finished run
/// is judged by the rule it was guided by. A stretch of the route counts when
/// two fixes in a row are on the line (within [kOnRouteM], not held) and the
/// ground between them accounts for the move along it. Stretches run with the
/// line and against it are kept apart, and the larger share is the coverage:
/// a route run backwards is covered, an out-and-back over the same ground is
/// not counted twice.
library;

import 'dart:math';

import 'route_follow.dart';
import 'waypoint.dart';

/// Bump when a change would score a run differently; the release that ships
/// it re-scores the stored runs (`run_route_coverage.measure_version`).
const int kRouteCoverageVersion = 1;

/// The share of the route a run must cover to be an attempt at it. One minus
/// the catalogue matcher's length tolerance (0.25): a catalogue effort must
/// cover at least three quarters of its segment's length, and a route asks
/// the same.
const double kRouteAttemptMinCoverage = 0.75;

/// How far the run's length may differ from the route's, as a share of the
/// run, for an unlinked run to be offered that route. The rule the suggestion
/// has always used: a long run that contains the route is not that route.
const double kRouteLinkMaxLengthRatio = 0.2;

/// How far beyond the ground between two fixes their positions on the line
/// may be apart and still be one stretch: each fix can sit [kOnRouteM] off it.
const double _stepSlackM = 2 * kOnRouteM;

/// Segment projections one replay may spend; a longer run is read every nth
/// fix.
const int _coverageBudget = 10000000;

class RouteCoverage {
  /// The route line's length, metres.
  final double routeM;

  /// Metres of it covered in the direction the run mostly took.
  final double coveredM;

  /// The run covered the line from its end towards its start.
  final bool reversed;

  const RouteCoverage({
    required this.routeM,
    required this.coveredM,
    required this.reversed,
  });

  /// `coveredM / routeM`, 0..1.
  double get fraction => coveredM / routeM;
}

double _unionM(List<(double, double)> spans) {
  spans.sort((a, b) => a.$1.compareTo(b.$1));
  var total = 0.0;
  var end = double.negativeInfinity;
  for (final (lo, hi) in spans) {
    if (hi <= end) continue;
    total += hi - max(lo, end);
    end = hi;
  }
  return total;
}

/// How much of the route the run covered. Null when there is nothing to
/// judge: a route with no line to follow, or a run with under two positions.
RouteCoverage? routeCoverage(List<Waypoint> routePoints, List<Waypoint> track) {
  final line = RouteLine.of(routePoints);
  if (line == null) return null;
  final fixes = <LinePoint>[
    for (final w in trackLine(track))
      if (w.lineLat.isFinite && w.lineLng.isFinite)
        (lat: w.lineLat, lng: w.lineLng),
  ];
  if (fixes.length < 2) return null;

  final forward = <(double, double)>[];
  final backward = <(double, double)>[];
  final follower = RouteFollower(line);
  final stride =
      max(1, (fixes.length * line.segments / _coverageBudget).ceil());
  var hasPrev = false;
  var prevM = 0.0;
  var prevFix = fixes.first;
  void visit(int i) {
    final fix = fixes[i];
    final progress = follower.update(fix);
    if (progress == null) return;
    final alongM = progress.alongM;
    if (!progress.joined || progress.held || alongM == null) {
      hasPrev = false;
      return;
    }
    if (hasPrev) {
      final groundM = metresBetween(prevFix, fix);
      if ((alongM - prevM).abs() <= groundM + _stepSlackM) {
        if (alongM > prevM) {
          forward.add((prevM, alongM));
        } else if (alongM < prevM) {
          backward.add((alongM, prevM));
        }
      }
    }
    hasPrev = true;
    prevM = alongM;
    prevFix = fix;
  }

  for (var i = 0; i < fixes.length; i += stride) {
    visit(i);
  }
  if ((fixes.length - 1) % stride != 0) visit(fixes.length - 1);

  final forwardM = _unionM(forward);
  final backwardM = _unionM(backward);
  final reversed = backwardM > forwardM;
  return RouteCoverage(
    routeM: line.totalM,
    coveredM: min(line.totalM, reversed ? backwardM : forwardM),
    reversed: reversed,
  );
}

/// Whether a run with this coverage is an attempt at the route.
bool coversRoute(RouteCoverage? coverage) =>
    coverage != null && coverage.fraction >= kRouteAttemptMinCoverage;

/// The candidates an unlinked run can be filed under: each one the run covers
/// as an attempt and is about as long as, most covered first, then nearest in
/// length. None is no suggestion, one is the suggestion, and with two or more
/// the runner is asked which.
List<T> routesTheRunFits<T>(
  List<T> candidates,
  List<Waypoint> track,
  double runDistanceM, {
  required List<Waypoint> Function(T candidate) waypointsOf,
}) {
  if (!(runDistanceM > 0)) return const [];
  final fits = <({T candidate, double fraction, double lengthRatio, int order})>[];
  for (var order = 0; order < candidates.length; order++) {
    final candidate = candidates[order];
    final coverage = routeCoverage(waypointsOf(candidate), track);
    if (coverage == null || !coversRoute(coverage)) continue;
    final lengthRatio = (coverage.routeM - runDistanceM).abs() / runDistanceM;
    if (lengthRatio >= kRouteLinkMaxLengthRatio) continue;
    fits.add((
      candidate: candidate,
      fraction: coverage.fraction,
      lengthRatio: lengthRatio,
      order: order,
    ));
  }
  fits.sort((a, b) {
    final byFraction = b.fraction.compareTo(a.fraction);
    if (byFraction != 0) return byFraction;
    final byLength = a.lengthRatio.compareTo(b.lengthRatio);
    return byLength != 0 ? byLength : a.order.compareTo(b.order);
  });
  return [for (final f in fits) f.candidate];
}
