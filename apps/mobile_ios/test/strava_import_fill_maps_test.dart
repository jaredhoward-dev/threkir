import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/imported_run_id.dart';
import '../lib/local_run_store.dart';
import '../lib/strava_import_service.dart';
import 'strava_archive_helper.dart';

/// Choosing a Strava archive again gives the runs already here without a map
/// the one the archive has, as web's `fillGaps` does (decisions § 3373).

class _Server extends ApiClient {
  /// Every run the account holds, and whether it has a map.
  final Map<String, bool> hasMap = {};
  final Map<String, Run> given = {};
  bool uploadsFail = false;
  bool tracklessUnread = false;

  static String idOf(String externalId) => 'server-$externalId';

  @override
  String? get userId => 'user-1';

  @override
  Future<bool> fetchHealthDataConsented() async => true;

  @override
  Future<List<OwnedRunIdentity>> fetchOwnedRunIdentities() async => [
        for (final ext in hasMap.keys)
          (
            id: idOf(ext),
            startedAt: DateTime.utc(2000),
            distanceMetres: 1,
            externalId: ext,
          ),
      ];

  @override
  Future<Map<String, String>> fetchRunIdsWithoutTrack(String prefix) async {
    if (tracklessUnread) throw const SocketException('offline');
    return {
      for (final e in hasMap.entries)
        if (!e.value && e.key.startsWith(prefix)) e.key: idOf(e.key),
    };
  }

  @override
  Future<TrackAttach> attachImportedTrack({
    required String runId,
    required Run from,
  }) async {
    if (uploadsFail) throw const SocketException('offline');
    given[runId] = from;
    hasMap[from.externalId!] = true;
    return TrackAttach.stored;
  }

  @override
  Future<List<Run>> getRunsByIds(Iterable<String> ids) async => [
        for (final id in ids)
          Run(
            id: id,
            startedAt: DateTime.utc(2024, 3, 1),
            duration: const Duration(minutes: 30),
            distanceMetres: 5000,
            track: const [],
            source: RunSource.strava,
            externalId: given[id]!.externalId,
            metadata: {'title': 'My own title', 'track_url': 'user-1/$id'},
          ),
      ];

  @override
  Future<RunPushOutcome> saveImportedRuns(
    List<Run> runs, {
    void Function(int saved)? onProgress,
  }) async =>
      const RunPushOutcome();
}

FullStravaRow _row(int n, {String file = ''}) => FullStravaRow(
      id: '$n',
      date: 'Mar $n, 2024, 6:30:00 AM',
      name: 'Run $n',
      file: file,
      metres: 5000,
    );

void main() {
  late Directory dir;
  late LocalRunStore store;
  late _Server server;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('strava_fill_maps_');
    store = LocalRunStore();
    await store.init(overrideDirectory: Directory('${dir.path}/runs'));
    server = _Server();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<StravaImportService> import(
      List<FullStravaRow> rows, Map<String, List<int>> files) async {
    final zip = writeStravaZip('${dir.path}/export.zip', {
      'activities.csv': utf8.encode(fullStravaCsv(rows)),
      ...files,
    });
    StravaImportService.debugUseStateFile(
        store, File('${dir.path}/strava_import.json'));
    final service = StravaImportService.of(store)..start(zip.path, api: server);
    await service.debugRunning;
    expect(service.progress.phase, StravaImportPhase.done);
    return service;
  }

  test('a run here without a map gets it, and one that has a map keeps its own',
      () async {
    server.hasMap.addAll({'strava:1': false, 'strava:2': true});
    final rows = [
      _row(1, file: 'activities/1.fit'),
      _row(2, file: 'activities/2.fit'),
    ];
    final files = {
      'activities/1.fit': gpsFit(),
      'activities/2.fit': gpsFit(),
    };
    final service = await import(rows, files);
    expect(server.given.keys, ['server-strava:1']);
    expect(server.given.values.single.track, hasLength(5));
    expect(service.progress.filledMaps, 1);
    expect(service.progress.alreadyHere, 2);
    expect(service.progress.added, 0);
    final here = await store.runById('server-strava:1');
    expect(here!.metadata!['title'], 'My own title');
    expect(here.metadata!['track_url'], isNotNull);

    final again = await import(rows, files);
    expect(again.progress.filledMaps, 0);
    expect(server.given, hasLength(1));
  });

  test('a map that did not land is counted apart, and the next pass gives it',
      () async {
    server
      ..hasMap['strava:1'] = false
      ..uploadsFail = true;
    final rows = [_row(1, file: 'activities/1.fit')];
    final files = {'activities/1.fit': gpsFit()};
    final service = await import(rows, files);
    expect(service.progress.filledMaps, 0);
    expect(service.missingMaps.items.single.name, 'Run 1');
    expect(service.unreadableMaps.isEmpty, isTrue);
    expect(service.failures.isEmpty, isTrue);

    // The count is still there when the app is opened again.
    StravaImportService.debugUseStateFile(
        store, File('${dir.path}/strava_import.json'));
    final reopened = StravaImportService.of(store);
    await reopened.resume();
    expect(reopened.missingMaps.total, 1);

    server.uploadsFail = false;
    final again = await import(rows, files);
    expect(again.progress.filledMaps, 1);
    expect(again.missingMaps.isEmpty, isTrue);
  });

  test('a second pass names again the maps the archive cannot give', () async {
    server.hasMap.addAll({
      'strava:1': false,
      'strava:2': false,
      'strava:3': false,
      'strava:4': false,
    });
    final service = await import([
      _row(1, file: 'activities/1.fit.gz'),
      _row(2, file: 'activities/gone.fit'),
      _row(3, file: 'activities/3.fit'),
      _row(4),
    ], {
      'activities/1.fit.gz': utf8.encode('this is not gzip'),
      'activities/3.fit': utf8.encode('this is not a FIT'),
    });
    expect(service.unreadableMaps.items.map((f) => f.name),
        ['Run 1', 'Run 2', 'Run 3']);
    expect(service.failures.isEmpty, isTrue);
    expect(service.missingMaps.isEmpty, isTrue);
    expect(service.progress.alreadyHere, 4);
    expect(server.given, isEmpty);
  });

  test('a run whose copy on this phone holds a track is left alone', () async {
    final id = _Server.idOf('strava:1');
    await store.save(Run(
      id: id,
      startedAt: DateTime.utc(2024, 3, 1, 6, 30),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      track: const [Waypoint(lat: 1, lng: 1), Waypoint(lat: 1.01, lng: 1)],
      source: RunSource.strava,
      externalId: 'strava:1',
    ));
    server.hasMap['strava:1'] = false;
    final service = await import([_row(1, file: 'activities/1.fit')],
        {'activities/1.fit': gpsFit()});
    expect(server.given, isEmpty);
    expect(service.progress.filledMaps, 0);
    expect((await store.runById(id))!.track, hasLength(2));
  });

  test('with the runs without a map unread, the import goes on without them',
      () async {
    server
      ..hasMap['strava:1'] = false
      ..tracklessUnread = true;
    final service = await import(
        [_row(1, file: 'activities/1.fit'), _row(2)],
        {'activities/1.fit': gpsFit()});
    expect(service.progress.added, 1);
    expect(service.progress.alreadyHere, 1);
    expect(server.given, isEmpty);
    expect(store.hasRun(stableRunIdFromExternalId('strava:2')), isTrue);
  });
}
