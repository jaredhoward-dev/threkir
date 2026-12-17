import 'package:core_models/core_models.dart' show RouteMarkerRow, Waypoint;

import 'roadbook.dart';
import 'route_geometry.dart' show polylineLengthMetres;

/// A followed route's line and course markers, kept once fetched so its
/// cut-offs can be measured again from another start with no network.
///
/// A cut-off is authored as a time of day, and becomes a limit on the run
/// only against the moment the run started. The markers are read while the
/// runner is staging, when "the start" is a guess; at Start they are often
/// out of signal, so the legs are rebuilt from what is already held.
class CutoffPlan {
  final String routeId;
  final List<Waypoint> waypoints;
  final List<RouteMarkerRow> markers;

  const CutoffPlan({
    required this.routeId,
    required this.waypoints,
    required this.markers,
  });

  /// The roadbook legs with every cut-off measured from [start], or empty
  /// when the route has none.
  List<RoadbookLeg> legsFrom(DateTime start) {
    final legs = buildRoadbook(
      [
        for (final w in waypoints)
          RoadbookWaypoint(lat: w.lat, lng: w.lng, ele: w.elevationMetres),
      ],
      [
        for (final m in markers)
          RoadbookMarker(
            positionM: m.positionM,
            kind: m.kind,
            label: m.label,
            meta: m.meta,
          ),
      ],
      startClockMin: (start.hour * 60 + start.minute).toDouble(),
      // The nominal goal does not reach the card (the live projection comes
      // from the runner's own pace), but it does pick which day a cut-off
      // clock lands on for a race that runs past midnight.
      goalSeconds: polylineLengthMetres(waypoints),
      model: PacingModel.even,
    ).legs;
    return legs.any((l) => l.cutoff != null) ? legs : const <RoadbookLeg>[];
  }
}
