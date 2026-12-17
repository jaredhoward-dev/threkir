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
/// not counted twice. A run is an attempt at the route when it covered enough
/// of it and reached both of its ends, or on a loop came round to where it
/// joined, because an attempt is ranked on the run's whole time against runs
/// that ran it all.
library;

import 'dart:math';

import 'route_follow.dart';
import 'waypoint.dart';

/// Bump when a change would score a run differently; the release that ships
/// it re-scores the stored runs (`run_route_coverage.measure_version`).
const int kRouteCoverageVersion = 1;

/// The share of the route a run must cover, between reaching its two ends, to
/// be an attempt at it. The catalogue matcher's rule for a segment without
/// lines: both ends reached, and the ground between them within its length
/// tolerance (0.25) of the segment's length.
const double kRouteAttemptMinCoverage = 0.75;

/// How far the run's length may differ from the route's, as a share of the
/// run, for an unlinked run to be offered that route. The rule the suggestion
/// has always used: a long run that contains the route is not that route.
const double kRouteLinkMaxLengthRatio = 0.2;

/// How far beyond the ground between two fixes their positions on the line
/// may be apart and still be one stretch: each fix can sit [kOnRouteM] off it.
const double _stepSlackM = 2 * kOnRouteM;

/// Segment projections one replay may spend; a longer run is read every nth
/// fix. A fifth of the follower's own replay budget, because the phone scores
/// up to five candidate routes on its main thread when a recording is saved.
const int _coverageBudget = 10000000;

class RouteCoverage {
  /// The route line's length, metres.
  final double routeM;

  /// Metres of it covered in the direction the run mostly took.
  final double coveredM;

  /// The run covered the line from its end towards its start.
  final bool reversed;

  /// The covered stretches come within [kOnRouteM] of both ends of the line;
  /// on a closed line, the run came round to where it joined.
  final bool endsReached;

  const RouteCoverage({
    required this.routeM,
    required this.coveredM,
    required this.reversed,
    required this.endsReached,
  });

  /// `coveredM / routeM`, 0..1.
  double get fraction => coveredM / routeM;
}

/// The spans merged, in order along the line.
List<(double, double)> _merged(List<(double, double)> spans) {
  spans.sort((a, b) => a.$1.compareTo(b.$1));
  final out = <(double, double)>[];
  for (final (lo, hi) in spans) {
    if (out.isNotEmpty && lo <= out.last.$2) {
      out[out.length - 1] = (out.last.$1, max(out.last.$2, hi));
    } else {
      out.add((lo, hi));
    }
  }
  return out;
}

double _length(List<(double, double)> spans) =>
    spans.fold(0.0, (sum, s) => sum + (s.$2 - s.$1));

/// Whether a run on a closed line came round: it went on past every stretch it
/// missed. A closed line has one end, so a run along its last 300 m to the
/// start, then most of a lap, has been at both sides of that end and still
/// stopped short; what tells it from a detour is that nothing after the
/// stretch it missed was run after it. [steps] are the covered direction's, in
/// order.
bool _cameRound(
  List<({double fromM, double toM})> steps,
  List<(double, double)> covered,
  double totalM,
  bool reversed,
) {
  bool near(double a, double b) {
    final d = (a - b).abs() % totalM;
    return min(d, totalM - d) <= kOnRouteM;
  }

  for (var i = 0; i < covered.length; i++) {
    final from = covered[i].$2;
    final to =
        i + 1 < covered.length ? covered[i + 1].$1 : covered[0].$1 + totalM;
    if (to - from <= kOnRouteM) continue;
    final (before, beyond) = reversed ? (to, from) : (from, to);
    final reachedAt = steps.indexWhere((s) => near(s.toM, before));
    if (reachedAt < 0) return false;
    if (!steps.skip(reachedAt + 1).any((s) => near(s.fromM, beyond))) {
      return false;
    }
  }
  return true;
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

  final totalM = line.totalM;
  final forward = <(double, double)>[];
  final backward = <(double, double)>[];
  final steps = <({double fromM, double toM})>[];
  final follower = RouteFollower(line);
  final stride =
      max(1, (fixes.length * line.segments / _coverageBudget).ceil());
  var hasPrev = false;
  var prevM = 0.0;
  // Ground run since the last fix read, over every fix between: the fixes a
  // long run skips still say how far the runner went.
  var groundM = 0.0;
  var read = 0;
  void visit(int i) {
    for (; read < i; read++) {
      groundM += metresBetween(fixes[read], fixes[read + 1]);
    }
    final progress = follower.update(fixes[i]);
    if (progress == null) return;
    final alongM = progress.alongM;
    if (!progress.joined || progress.held || alongM == null) {
      hasPrev = false;
      groundM = 0;
      return;
    }
    if (hasPrev) {
      var moved = alongM - prevM;
      if (line.closed) {
        if (moved < -totalM / 2) {
          moved += totalM;
        } else if (moved > totalM / 2) {
          moved -= totalM;
        }
      }
      if (moved != 0 && moved.abs() <= groundM + _stepSlackM) {
        steps.add((fromM: prevM, toM: prevM + moved));
        final spans = moved > 0 ? forward : backward;
        final lo = min(prevM, prevM + moved);
        final hi = max(prevM, prevM + moved);
        // A step past the place a closed line starts and ends lies on both
        // sides of it.
        if (hi > totalM) {
          spans
            ..add((lo, totalM))
            ..add((0, hi - totalM));
        } else if (lo < 0) {
          spans
            ..add((lo + totalM, totalM))
            ..add((0, hi));
        } else {
          spans.add((lo, hi));
        }
      }
    }
    hasPrev = true;
    prevM = alongM;
    groundM = 0;
  }

  for (var i = 0; i < fixes.length; i += stride) {
    visit(i);
  }
  if ((fixes.length - 1) % stride != 0) visit(fixes.length - 1);

  final ahead = _merged(forward);
  final back = _merged(backward);
  final reversed = _length(back) > _length(ahead);
  final covered = reversed ? back : ahead;
  return RouteCoverage(
    routeM: totalM,
    coveredM: min(totalM, _length(covered)),
    reversed: reversed,
    endsReached: covered.isNotEmpty &&
        (line.closed
            ? _cameRound(
                [
                  for (final s in steps)
                    if (reversed ? s.toM < s.fromM : s.toM > s.fromM) s,
                ],
                covered,
                totalM,
                reversed,
              )
            : covered.first.$1 <= kOnRouteM &&
                covered.last.$2 >= totalM - kOnRouteM),
  );
}

/// Whether a run with this coverage is an attempt at the route: it reached
/// both ends, or came round a loop, and covered enough of the line between. A recording begun
/// part of the way along, or stopped short, is not, however much it covered.
bool coversRoute(RouteCoverage? coverage) =>
    coverage != null &&
    coverage.endsReached &&
    coverage.fraction >= kRouteAttemptMinCoverage;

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
