import 'package:core_models/core_models.dart' show RouteMarkerRow, Waypoint;

import 'l10n/gen/app_localizations.dart';
import 'local_route_store.dart' show PendingRouteMarker;
import 'route_markers.dart';
import 'route_snap.dart';

/// Adapts a `RouteMarkerRow` to the twin helper's [MarkerLike] interface.
/// `route_markers.dart` stays free of a `core_models` dependency, and Dart
/// has no structural typing, so the row can't satisfy it directly.
class _SortableMarker implements MarkerLike {
  final RouteMarkerRow row;
  const _SortableMarker(this.row);

  @override
  double? get positionM => row.positionM;

  @override
  DateTime get createdAt => row.createdAt;
}

/// Course-schedule order for a fetched page of rows, delegating to the
/// `route_markers` twin's [sortMarkers] rather than repeating its comparator
/// — a change to the shared ordering rule has to reach this list too.
/// Returns a fresh growable list: `fetchRouteMarkers` hands back an
/// unmodifiable `const []` on its empty / error paths.
List<RouteMarkerRow> sortMarkerRows(List<RouteMarkerRow> rows) => [
      for (final s in sortMarkers([for (final r in rows) _SortableMarker(r)]))
        s.row,
    ];

/// An imported file's markers as rows on [line], for a route page to show
/// before the server has them. The server works out the position it keeps; this
/// one is read off the line the same way, so the list is in course order.
List<RouteMarkerRow> pendingMarkerRows(
  List<PendingRouteMarker> markers, {
  required String routeId,
  required List<Waypoint> line,
}) {
  if (markers.isEmpty) return const [];
  final coords = [for (final w in line) [w.lng, w.lat]];
  final epoch = DateTime.utc(2000);
  return [
    for (final (i, m) in markers.indexed)
      RouteMarkerRow(
        id: m.id,
        routeId: routeId,
        userId: '',
        kind: m.kind,
        label: m.label,
        lat: m.lat,
        lng: m.lng,
        positionM: snapToPolyline((lng: m.lng, lat: m.lat), coords)?.alongM,
        meta: m.meta,
        // File order, for two markers at one spot.
        createdAt: epoch.add(Duration(seconds: i)),
        updatedAt: epoch,
      ),
  ];
}

/// A marker kind's name.
String routeMarkerKindLabel(AppLocalizations l10n, String kind) {
  switch (kind) {
    case 'aid_station':
      return l10n.routeMarkerKindAidStation;
    case 'cutoff':
      return l10n.routeMarkerKindCutoff;
    case 'crew_access':
      return l10n.routeMarkerKindCrewAccess;
    case 'hazard':
      return l10n.routeMarkerKindHazard;
    case 'note':
      return l10n.routeMarkerKindNote;
    case 'climb':
      return l10n.routeMarkerKindClimb;
    default:
      return l10n.routeMarkerKindCustom;
  }
}
