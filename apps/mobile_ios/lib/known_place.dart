import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:latlong2/latlong.dart';

import 'local_run_store.dart';
import 'map_view_memory.dart';
import 'quiet_location.dart';
import 'widgets/explore_routes_map.dart' show kExploreRoutesViewKey;

typedef KnownPlace = ({double lat, double lng});

/// Which rung of [bestKnownPlaceWithSource] a place came from.
enum KnownPlaceSource { mapView, fix, runStart }

typedef SourcedPlace = ({KnownPlace place, KnownPlaceSource source});

/// The best place the app knows without asking the runner anything, for a
/// "near me" that must never raise a permission prompt (decisions § 2613):
/// where they last left the Explore map, else a quiet fix if location is
/// already granted, else where their newest run with a track started. Null
/// when it knows nothing; every rung's failure falls through to the next.
Future<KnownPlace?> bestKnownPlace({
  MapViewMemory memory = const MapViewMemory(kExploreRoutesViewKey),
  Stream<Position> Function() quietFix = quietPositionFixes,
  LatLng? Function() runStart = _noRunStart,
}) async =>
    (await bestKnownPlaceWithSource(
            memory: memory, quietFix: quietFix, runStart: runStart))
        ?.place;

/// [bestKnownPlace] with the rung that answered, for a caller that tells the
/// runner where the place came from.
Future<SourcedPlace?> bestKnownPlaceWithSource({
  MapViewMemory memory = const MapViewMemory(kExploreRoutesViewKey),
  Stream<Position> Function() quietFix = quietPositionFixes,
  LatLng? Function() runStart = _noRunStart,
}) async {
  try {
    final view = await memory.load();
    if (view != null) {
      return (
        place: (lat: view.lat, lng: view.lng),
        source: KnownPlaceSource.mapView,
      );
    }
  } catch (e) {
    debugPrint('known place: remembered view unavailable: $e');
  }
  try {
    await for (final fix in quietFix()) {
      return (
        place: (lat: fix.latitude, lng: fix.longitude),
        source: KnownPlaceSource.fix,
      );
    }
  } catch (e) {
    debugPrint('known place: quiet fix unavailable: $e');
  }
  try {
    final start = runStart();
    if (start != null) {
      return (
        place: (lat: start.latitude, lng: start.longitude),
        source: KnownPlaceSource.runStart,
      );
    }
  } catch (e) {
    debugPrint('known place: run start unavailable: $e');
  }
  return null;
}

LatLng? _noRunStart() => null;

/// [bestKnownPlace]'s run-start rung over a store, for callers that have one.
LatLng? Function() runStartFrom(LocalRunStore? store) =>
    () => lastRunStart(store);
