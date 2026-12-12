// "Where you've run", Explore's personal Heat (issue #1558): the runner's own
// GPS tracks as a heat grid and, close in, the tracks themselves. Read once
// per visit, newest first, at most [personalHeatMaxTracks] so a long history
// stays a bounded download. The grid is the pure run_heatmap.dart. Dart twin
// of apps/web/src/lib/explore/personal_heat.ts, with one source web has not:
// the runs on this device, which carry their tracks inline, need no session
// and save a synced run's download (issue #239).

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import 'run_heatmap.dart';

const int personalHeatMaxTracks = 250;
const int _downloadConcurrency = 6;

class PersonalHeat {
  const PersonalHeat({
    required this.cells,
    required this.lines,
    required this.bounds,
    required this.runs,
  });

  final List<HeatCell> cells;
  final List<List<LatLng>> lines;

  /// `[[west, south], [east, north]]` round every cell, or null with none.
  final List<List<double>>? bounds;

  /// Runs drawn, for the sheet's note.
  final int runs;
}

/// The device's runs that have a line to draw, newest first as the store
/// holds them.
List<List<cm.Waypoint>> localHeatTracks(Iterable<cm.Run> localRuns) => [
      for (final r in localRuns)
        if (cm.trackLine(r.track) case final line when line.length >= 2) line,
    ];

Future<PersonalHeat> loadPersonalHeat(
  ApiClient api, {
  List<cm.Run> localRuns = const [],
  void Function(int done, int total)? onProgress,
}) async {
  final tracks = <List<cm.Waypoint>>[];
  final localIds = <String>{};
  for (final r in localRuns) {
    final line = cm.trackLine(r.track);
    if (line.length < 2) continue;
    tracks.add(line);
    localIds.add(r.id);
    if (tracks.length >= personalHeatMaxTracks) break;
  }
  final local = tracks.length;
  final paths = <String>[];
  if (api.userId != null) {
    for (final r in await api.getRuns(limit: personalHeatMaxTracks)) {
      if (local + paths.length >= personalHeatMaxTracks) break;
      if (localIds.contains(r.id)) continue;
      final url = r.metadata?['track_url'] as String?;
      if (url != null && url.isNotEmpty) paths.add(url);
    }
  }
  var cursor = 0;
  Future<void> worker() async {
    while (cursor < paths.length) {
      final path = paths[cursor++];
      try {
        final t = cm.trackLine(await api.fetchTrackByPath(path));
        if (t.isNotEmpty) tracks.add(t);
      } catch (e) {
        // L4: one missing or corrupt blob must not abort the whole heat.
        debugPrint('personal heat: track download failed: ${safeErrorLabel(e)}');
      }
      onProgress?.call(tracks.length, local + paths.length);
    }
  }

  final n = paths.length < _downloadConcurrency ? paths.length : _downloadConcurrency;
  await Future.wait([for (var w = 0; w < n; w++) worker()]);
  final cells = buildHeatCells([
    for (final t in tracks) [for (final w in t) HeatLatLng(w.lineLat, w.lineLng)],
  ]);
  return PersonalHeat(
    cells: cells,
    lines: [
      for (final t in tracks)
        if (t.length >= 2) [for (final w in t) LatLng(w.lineLat, w.lineLng)],
    ],
    bounds: heatBounds(cells),
    runs: tracks.length,
  );
}
