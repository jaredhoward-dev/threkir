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
    show Route, RouteLine, RouteMarkerRow, Waypoint, metresBetween;

import 'route_marker_rows.dart' show sortMarkerRows;
import 'route_markers.dart';
import 'run_stats.dart' show haversineMetres;

/// Ends this close are one place, as in the route follower's closed gap.
const double _closedGapM = 50;

/// Two passes this close in distance from a marker are equally its place.
const double _samePlaceM = 5;

/// The line from its far end.
List<T> reverseLine<T>(List<T> line) => line.reversed.toList();

/// The climb of the route run backwards: the descent of the route as saved.
///
/// Stated from the stored climb and the line's two ends, because the points
/// are thinner than the data the climb was measured on. A line that ends where
/// it began climbs the same both ways. Null when neither says.
///
/// [whole] is whether the line is the route's own from end to end. A viewer
/// who is not the owner may be shown one with a private stretch left out,
/// whose ends are not the route's: their heights then say nothing about its
/// climb.
double? reverseClimbM(
  double? climbM,
  List<Waypoint> line, {
  required bool whole,
}) {
  if (climbM == null || !climbM.isFinite || line.length < 2) return null;
  final first = line.first;
  final last = line.last;
  final from = first.elevationMetres;
  final to = last.elevationMetres;
  if (whole && from != null && to != null && from.isFinite && to.isFinite) {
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

/// How far along [line] a marker is. The server's `position_m` while it fits
/// the line being shown; otherwise the nearest point of that line, and where
/// the line passes the marker twice, the pass nearer the server's figure. `position_m` is measured on the whole
/// route, so on a line with a private stretch left out it is off by however
/// much is hidden, and showing it would say how much that is.
double? _alongM(RouteMarkerRow marker, RouteLine line) {
  final stored = marker.positionM;
  if (stored == null) return null;
  final at = (lat: marker.lat, lng: marker.lng);
  var found = line.nearest(at);
  // The server measures on the spheroid, which is up to 0.5% longer.
  final slackM = _samePlaceM + stored * 0.005;
  if (metresBetween(line.pointAt(stored), at) <= found.offM + slackM) {
    return math.min(stored, line.totalM);
  }
  final asNearM = found.offM + _samePlaceM;
  for (final pass in line.passes(at)) {
    if (pass.offM <= asNearM &&
        (pass.alongM - stored).abs() < (found.alongM - stored).abs()) {
      found = pass;
    }
  }
  return found.alongM;
}

/// The markers in the order they are met on [shownLine], each measured from
/// its start. [reversed] says the line is the route run the other way, which
/// also leaves out the times that only hold in the route's own direction. A
/// marker with no position keeps none, and on a line too short to measure none
/// has one.
List<RouteMarkerRow> markersOnLine(
  List<RouteMarkerRow> markers,
  List<Waypoint> shownLine, {
  required bool reversed,
}) {
  final line = RouteLine.of(reversed ? reverseLine(shownLine) : shownLine);
  RouteMarkerRow placed(RouteMarkerRow m) {
    final at = line == null ? null : _alongM(m, line);
    return RouteMarkerRow(
      id: m.id,
      routeId: m.routeId,
      userId: m.userId,
      kind: m.kind,
      label: m.label,
      lat: m.lat,
      lng: m.lng,
      positionM: at == null || line == null
          ? null
          : reversed
              ? line.totalM - at
              : at,
      meta: reversed ? reverseMarkerMeta(m.meta) : m.meta,
      createdAt: m.createdAt,
      updatedAt: m.updatedAt,
    );
  }

  return sortMarkerRows([for (final m in markers) placed(m)]);
}

/// Whether reversing leaves any marker's time out, so the page can say so.
bool reverseDropsTimes(List<RouteMarkerRow> markers) => markers.any((m) =>
    parseCutoff(m.meta)?.elapsedS != null || parseTarget(m.meta) != null);

/// Whether a route can be shown and run the other way. A park course is timed
/// from its start line to its finish line, so it has one direction; until that
/// is known of an official route ([parkCourse] null), it may be one.
bool canReverseRoute({
  required int points,
  required bool official,
  required bool? parkCourse,
}) =>
    points >= 2 && (!official || parkCourse == false);

/// [route]'s markers as they are met on the line it carries, in the direction
/// it is run. Every reader that puts a marker on a route's line goes through
/// this.
List<RouteMarkerRow> markersForDirection(
  Route route,
  List<RouteMarkerRow> markers,
) =>
    markersOnLine(markers, route.waypoints, reversed: route.reversed);
