import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter_test/flutter_test.dart';

import '../lib/personal_heat.dart';

// "Where you've run" draws the newest tracks, not the tracks among the newest
// runs: an imported history without GPS must not push older tracks out
// (issue #1638, decisions § 3195).

class _Api extends ApiClient {
  _Api({required this.newest, required this.tracked});

  final List<cm.Run> newest;
  final List<cm.Run> tracked;
  int? askedFor;

  @override
  String? get userId => 'u1';

  @override
  Future<List<cm.Run>> getRuns({int limit = 50, DateTime? before}) async =>
      newest.take(limit).toList();

  @override
  Future<List<({String id, String trackUrl})>> getRunsWithTrack(
      {required int limit}) async {
    askedFor = limit;
    return [
      for (final r in tracked.take(limit))
        (id: r.id, trackUrl: r.metadata!['track_url'] as String),
    ];
  }

  @override
  Future<List<cm.Waypoint>> fetchTrackByPath(String path) async => const [
        cm.Waypoint(lat: 20, lng: 0),
        cm.Waypoint(lat: 20.001, lng: 0.001),
      ];
}

cm.Run _run(String id, DateTime at, {cm.RunSource source = cm.RunSource.app, bool track = true}) => cm.Run(
      id: id,
      startedAt: at,
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      track: const [],
      source: source,
      metadata: track ? {'track_url': 'u1/$id.json.gz'} : {'imported_from': 'strava'},
    );

void main() {
  test('tracks older than 250 imports without GPS are still drawn', () async {
    final imports = [
      for (var i = 0; i < personalHeatMaxTracks; i++)
        _run('s$i', DateTime.utc(2026, 6, 1).subtract(Duration(days: i)),
            source: cm.RunSource.strava, track: false),
    ];
    final older = [
      _run('a', DateTime.utc(2025, 1, 2)),
      _run('b', DateTime.utc(2025, 1, 1), source: cm.RunSource.garmin),
    ];
    final api = _Api(newest: imports, tracked: older);

    final heat = await loadPersonalHeat(api);

    expect(heat.runs, 2);
    expect(api.askedFor, personalHeatMaxTracks);
  });

  test('a run on this device is not downloaded a second time', () async {
    final local = cm.Run(
      id: 'a',
      startedAt: DateTime.utc(2025, 1, 2),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      track: const [
        cm.Waypoint(lat: 21, lng: 0),
        cm.Waypoint(lat: 21.001, lng: 0.001),
      ],
      source: cm.RunSource.app,
    );
    final api = _Api(newest: const [], tracked: [
      _run('a', DateTime.utc(2025, 1, 2)),
      _run('b', DateTime.utc(2025, 1, 1)),
    ]);

    final heat = await loadPersonalHeat(api, localRuns: [local]);

    expect(heat.runs, 2);
  });
}
