// "Where you've run", Explore's personal Heat (issue #1558): the signed-in
// runner's own GPS tracks as a heat grid and, close in, the tracks
// themselves. Read once per visit from the runner's own runs (RLS scopes
// them), newest first, at most [personalHeatMaxTracks] so a long history
// stays a bounded download. The grid is the pure run_heatmap.dart. Dart twin
// of apps/web/src/lib/explore/personal_heat.ts.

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

Future<PersonalHeat> loadPersonalHeat(
  ApiClient api, {
  void Function(int done, int total)? onProgress,
}) async {
  final runs = await api.getRuns(limit: personalHeatMaxTracks);
  final paths = <String>[];
  for (final r in runs) {
    final url = r.metadata?['track_url'] as String?;
    if (url != null && url.isNotEmpty) paths.add(url);
    if (paths.length >= personalHeatMaxTracks) break;
  }
  final tracks = <List<cm.Waypoint>>[];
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
      onProgress?.call(tracks.length, paths.length);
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
