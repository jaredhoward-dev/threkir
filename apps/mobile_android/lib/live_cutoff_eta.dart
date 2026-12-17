/// Live cutoff ETA — the SPECTATOR-side projection. From a runner's current
/// distance-along-route + recent pace, find the next cutoff ahead and project
/// whether they'll make it (`on` / `tight` / `behind`).
///
/// Sibling of `checkpoint_projection.dart`: that one grades a race-director's
/// runner from logged aid-station CROSSINGS; this one is the family-at-home view
/// driven by a single live position fix + recent pace. They share the tight
/// threshold ([cutoffTightS], re-exported here) so "tight" means the same span
/// on both surfaces.
///
/// The honesty rule that justifies the extra status: when the live fix is
/// **stale**, return [LiveCutoffStatus.unknown] with a null ETA rather than
/// fabricate an arrival off an 18h-old position — a lost-signal runner must not
/// read as "on pace". An unknown/zero recent pace is treated the same way.
///
/// The projection is deliberately FLAT pace (no grade adjustment) — the same
/// honest simplification `checkpoint_projection.dart` makes; a future refinement
/// can fold in `gradeFactor`.
///
/// [LiveCutoffEta.requiredPaceSecPerKm] is the flip side of the projection: the
/// flat pace the runner must average over the remaining distance to arrive
/// exactly at the limit. Unlike the ETA it does NOT depend on recent pace, so
/// it is still computed when the fix is stale or pace is unknown — a runner
/// with no recent pace still deserves "you need 6:30s to make it". It is null
/// when there is no checkpoint, when the cutoff is < 50 m away (too close for
/// a meaningful pace), or when the limit has already passed (no pace can make
/// it).
///
/// A null [distAlongRouteM] means the runner has not been located on the course
/// at all (no fix yet, or a fix that would not project onto the line). There is
/// then no way to know which cutoff is *next*, so the whole result collapses to
/// the no-checkpoint shape. A caller that substituted 0 would instead name the
/// FIRST cutoff and state a distance-to-go measured from the start line — a
/// spectator whose runner is at km 80 would read "Aid 1, 12 km to go".
///
/// A runner who has left the course is the third thing the projection cannot
/// speak for. [coursePlaceAfter] holds the place they left the line at and says
/// how far off they are; `offRoute` then keeps the checkpoint's name and
/// withholds the arrival, the margin and the required pace, because the ground
/// between the runner and the checkpoint is no longer the course's.
/// Twin of `apps/web/src/lib/runs/live_cutoff_eta.ts` — keep logic, edge cases,
/// and test count in lockstep.
import 'package:core_models/core_models.dart'
    show LinePoint, RouteLine, kOnRouteM, positionAtDistance;

import 'roadbook.dart' show RoadbookLeg, cutoffTightS;

export 'roadbook.dart' show cutoffTightS;

enum LiveCutoffStatus { on, tight, behind, unknown }

class LiveCutoffCheckpoint {
  final String kind;
  final String label;
  const LiveCutoffCheckpoint({required this.kind, required this.label});
}

class LiveCutoffEta {
  /// The next cutoff checkpoint ahead, or null when none remain (hide the card).
  final LiveCutoffCheckpoint? checkpoint;

  /// Distance from the runner to that cutoff, metres (0 when no checkpoint).
  final double distanceToM;

  /// Projected arrival as elapsed seconds from start; null when unknown.
  final double? projectedArrivalElapsedS;

  /// limitElapsedS - projectedArrival; null when unknown.
  final double? marginS;

  /// Flat pace (s/km) needed over the remaining distance to hit the limit
  /// exactly; independent of recent pace, so present even when status is
  /// unknown. Null when no checkpoint, < 50 m out, or the limit has passed.
  final double? requiredPaceSecPerKm;

  /// The cutoff's limit is already in the past — no pace can make it. The
  /// explicit flag exists because requiredPaceSecPerKm is null for TWO
  /// reasons (limit passed / too close to project a meaningful pace) and a
  /// "you cannot make it" surface must never fire from the second.
  final bool limitPassed;

  /// The runner is off the course, so nothing is projected.
  final bool offRoute;
  final LiveCutoffStatus status;

  const LiveCutoffEta({
    required this.checkpoint,
    required this.distanceToM,
    required this.projectedArrivalElapsedS,
    required this.marginS,
    required this.requiredPaceSecPerKm,
    this.limitPassed = false,
    this.offRoute = false,
    required this.status,
  });
}

/// Where a spectator's runner is on the course they follow.
class CoursePlace {
  /// Distance along the line, held where the runner left it while off route.
  /// Null until located.
  final double? alongM;

  /// How far off the line the runner is, or null while on it.
  final double? offRouteM;

  const CoursePlace({this.alongM, this.offRouteM});

  static const none = CoursePlace();
}

class CourseFix {
  final double lat;
  final double lng;

  /// The runner's own recorded distance, which says which lap or leg they
  /// are on.
  final double ranM;

  /// A coarsened or weak-GPS fix: too loose to say on or off the line.
  final bool approximate;

  const CourseFix({
    required this.lat,
    required this.lng,
    required this.ranM,
    required this.approximate,
  });
}

/// The runner's place on the course after one more fix. A viewer sees no
/// track, so the place is read from the position and the distance run; a fix
/// off the line keeps the last place on it and reports the distance off, and
/// a fix too loose to judge changes nothing.
CoursePlace coursePlaceAfter(
  CoursePlace prev,
  RouteLine? line,
  CourseFix? fix,
) {
  if (line == null || fix == null) return CoursePlace.none;
  if (fix.approximate) return prev;
  final LinePoint p = (lat: fix.lat, lng: fix.lng);
  final alongM = positionAtDistance(line, p, fix.ranM);
  if (alongM != null) return CoursePlace(alongM: alongM);
  if (!fix.lat.isFinite || !fix.lng.isFinite) return prev;
  final offM = line.nearest(p).offM;
  if (!offM.isFinite || offM <= kOnRouteM) {
    return CoursePlace(alongM: prev.alongM);
  }
  return CoursePlace(alongM: prev.alongM, offRouteM: offM);
}

LiveCutoffEta nextCutoffEta({
  /// Null when the runner has not been located on the course yet — never
  /// substitute 0.
  required double? distAlongRouteM,
  required double elapsedS,
  required double? recentPaceSecPerKm,
  required List<RoadbookLeg> legs,
  required bool stale,

  /// The runner is off the course: [distAlongRouteM] is where they left it.
  bool offRoute = false,
}) {
  final along = distAlongRouteM;
  final ahead = along == null || !along.isFinite
      ? const <RoadbookLeg>[]
      : (legs.where((l) => l.cutoff != null && l.cumDistM > along).toList()
        ..sort((a, b) => a.cumDistM.compareTo(b.cumDistM)));

  if (ahead.isEmpty) {
    return const LiveCutoffEta(
      checkpoint: null,
      distanceToM: 0,
      projectedArrivalElapsedS: null,
      marginS: null,
      requiredPaceSecPerKm: null,
      status: LiveCutoffStatus.unknown,
    );
  }

  final leg = ahead.first;
  final checkpoint = leg.kind != null
      ? LiveCutoffCheckpoint(kind: leg.kind!, label: leg.label)
      : const LiveCutoffCheckpoint(kind: 'cutoff', label: '');
  final distanceToM = leg.cumDistM - along!;
  final remainingS = leg.cutoff!.limitElapsedS - elapsedS;
  final limitPassed = remainingS <= 0;
  if (offRoute) {
    return LiveCutoffEta(
      checkpoint: checkpoint,
      distanceToM: distanceToM,
      projectedArrivalElapsedS: null,
      marginS: null,
      requiredPaceSecPerKm: null,
      limitPassed: limitPassed,
      offRoute: true,
      status: LiveCutoffStatus.unknown,
    );
  }
  final requiredPaceSecPerKm = distanceToM >= 50 && remainingS > 0
      ? remainingS / (distanceToM / 1000)
      : null;

  if (stale ||
      recentPaceSecPerKm == null ||
      !recentPaceSecPerKm.isFinite ||
      recentPaceSecPerKm <= 0) {
    return LiveCutoffEta(
      checkpoint: checkpoint,
      distanceToM: distanceToM,
      projectedArrivalElapsedS: null,
      marginS: null,
      requiredPaceSecPerKm: requiredPaceSecPerKm,
      limitPassed: limitPassed,
      status: LiveCutoffStatus.unknown,
    );
  }

  final projectedArrivalElapsedS =
      elapsedS + (distanceToM / 1000) * recentPaceSecPerKm;
  final marginS = leg.cutoff!.limitElapsedS - projectedArrivalElapsedS;
  final status = marginS < 0
      ? LiveCutoffStatus.behind
      : marginS < cutoffTightS
          ? LiveCutoffStatus.tight
          : LiveCutoffStatus.on;

  return LiveCutoffEta(
    checkpoint: checkpoint,
    distanceToM: distanceToM,
    projectedArrivalElapsedS: projectedArrivalElapsedS,
    marginS: marginS,
    requiredPaceSecPerKm: requiredPaceSecPerKm,
    limitPassed: limitPassed,
    status: status,
  );
}
