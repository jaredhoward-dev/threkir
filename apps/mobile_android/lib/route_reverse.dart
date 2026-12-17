/// A saved route run the other way: its line, its climb, its markers and
/// their times, flipped together so no surface can flip one and not another.
///
/// A view, never a save. The route row keeps its own direction and its id, and
/// a run on the reversed line links to that id: route coverage already counts
/// a run in either direction (decisions § 3011).
///
/// What does not mirror is dropped rather than guessed (decisions § 3015). A
/// cut-off or a target counted from the start belongs to the route's own
/// direction: the far aid station's "5 h" says nothing about reaching it
/// first. A cut-off given as a time of day is when that place shuts, whichever
/// way it is reached, so it stays with its place.
///
/// Twin of `apps/web/src/lib/routes/route_reverse.ts`, held to
/// `fixtures/route_reverse_cases.json`. [markersForDirection] is the phone's
/// own, over the route's [Route.reversed].
library;

import 'dart:math' as math;

import 'package:core_models/core_models.dart'
    show Route, RouteMarkerRow, Waypoint;

import 'route_geometry.dart' show polylineLengthMetres;
import 'route_marker_rows.dart' show sortMarkerRows;
import 'route_markers.dart';
import 'run_stats.dart' show haversineMetres;

/// Ends this close are one place, as in the route follower's closed gap.
const double _closedGapM = 50;

/// The line from its far end.
List<T> reverseLine<T>(List<T> line) => line.reversed.toList();

/// The climb of the route run backwards: the descent of the route as saved.
///
/// Stated from the stored climb and the line's two ends, because the points
/// are thinner than the data the climb was measured on. A line that ends where
/// it began climbs the same both ways. Null when neither says.
double? reverseClimbM(double? climbM, List<Waypoint> line) {
  if (climbM == null || !climbM.isFinite || line.length < 2) return null;
  final first = line.first;
  final last = line.last;
  final from = first.elevationMetres;
  final to = last.elevationMetres;
  if (from != null && to != null && from.isFinite && to.isFinite) {
    final climb = climbM - (to - from);
    return climb >= 0 ? climb : null;
  }
  return haversineMetres(first.lat, first.lng, last.lat, last.lng) <=
          _closedGapM
      ? climbM
      : null;
}

/// A marker's extras without the times that only hold in the route's own
/// direction.
Map<String, dynamic> reverseMarkerMeta(Object? meta) {
  if (meta is! Map) return {};
  return {
    for (final e in meta.entries)
      if (e.key is String &&
          e.key != 'cutoff_elapsed_s' &&
          e.key != 'target_elapsed_s' &&
          e.key != 'target_clock')
        e.key as String: e.value,
  };
}

/// The markers in the order they are met running the other way, each measured
/// from the new start. [lineLengthM] is the length of the line being shown. A
/// marker with no position keeps none.
List<RouteMarkerRow> reverseMarkers(
  List<RouteMarkerRow> markers,
  double lineLengthM,
) =>
    sortMarkerRows([
      for (final m in markers)
        m.copyWith(
          positionM: m.positionM == null
              ? null
              : math.max(0, lineLengthM - m.positionM!),
          meta: reverseMarkerMeta(m.meta),
        ),
    ]);

/// Whether reversing leaves any marker's time out, so the page can say so.
bool reverseDropsTimes(List<RouteMarkerRow> markers) => markers.any((m) =>
    parseCutoff(m.meta)?.elapsedS != null || parseTarget(m.meta) != null);

/// [route]'s markers as they are met on it: as the server sent them, or
/// turned with a route that is being run the other way. Every reader that puts
/// a marker on a route's line goes through this.
List<RouteMarkerRow> markersForDirection(
  Route route,
  List<RouteMarkerRow> markers,
) =>
    route.reversed
        ? reverseMarkers(markers, polylineLengthMetres(route.waypoints))
        : markers;
