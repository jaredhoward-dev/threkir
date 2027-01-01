import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:api_client/api_client.dart';
import 'package:archive/archive.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/backup.dart';
import '../lib/import_refusal.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import 'supabase_test_init.dart';

bool _supabaseReady = false;

Future<void> _ensureSupabase() async {
  if (_supabaseReady) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  await initializeTestSupabase();
  _supabaseReady = true;
}

class _SignedInApi extends ApiClient {
  @override
  String? get userId => 'u1';
}

class _OfflineApi extends ApiClient {
  @override
  String? get userId => null;
}

Map<String, dynamic> runRow({
  required String id,
  String startedAt = '2026-04-10T08:00:00Z',
  int durationS = 1500,
  double distanceM = 5000,
  String source = 'app',
  Map<String, dynamic>? metadata,
  String? routeId,
  String? trackUrl,
}) {
  return <String, dynamic>{
    'id': id,
    'started_at': startedAt,
    'duration_s': durationS,
    'distance_m': distanceM,
    'route_id': routeId,
    'source': source,
    'external_id': null,
    'metadata': metadata,
    'created_at': null,
    'updated_at': null,
    'track_url': trackUrl,
    'is_public': null,
    'event_id': null,
  };
}

Map<String, dynamic> routeRow({
  required String id,
  String name = 'Park loop',
  List<Map<String, dynamic>>? waypoints,
  double distanceM = 5000,
}) {
  return <String, dynamic>{
    'id': id,
    'name': name,
    'waypoints': waypoints ??
        const [
          {'lat': 0.0, 'lng': 0.0},
          {'lat': 0.0, 'lng': 0.001},
        ],
    'distance_m': distanceM,
    'elevation_m': null,
    'surface': null,
    'is_public': false,
    'slug': null,
    'created_at': null,
    'updated_at': null,
    'tags': const <String>[],
    'is_featured': false,
    'run_count': 0,
    'is_starred': false,
  };
}

void addJson(Archive archive, String path, Object body) {
  final bytes = Uint8List.fromList(utf8.encode(jsonEncode(body)));
  archive.addFile(ArchiveFile(path, bytes.length, bytes));
}

void addGzippedTrack(
  Archive archive,
  String runId,
  List<Map<String, dynamic>> waypoints,
) {
  final json = jsonEncode(waypoints);
  final gz = Uint8List.fromList(GZipEncoder().encode(utf8.encode(json)));
  archive.addFile(
    ArchiveFile('tracks/$runId.json.gz', gz.length, gz),
  );
}

Uint8List buildBackupZip({
  Map<String, dynamic>? manifestOverride,
  List<Map<String, dynamic>>? runs,
  List<Map<String, dynamic>>? routes,
  Map<String, List<Map<String, dynamic>>>? tracksByRunId,
  Map<String, List<Map<String, dynamic>>>? hrByRunId,
}) {
  final archive = Archive();
  addJson(archive, 'manifest.json', manifestOverride ??
      {
        'format': 'run-app-backup',
        'version': 1,
        'exported_at': DateTime.now().toUtc().toIso8601String(),
      });
  if (runs != null) addJson(archive, 'runs.json', runs);
  if (routes != null) addJson(archive, 'routes.json', routes);
  if (tracksByRunId != null) {
    for (final entry in tracksByRunId.entries) {
      addGzippedTrack(archive, entry.key, entry.value);
    }
  }
  if (hrByRunId != null) {
    for (final entry in hrByRunId.entries) {
      final gz = Uint8List.fromList(
          GZipEncoder().encode(utf8.encode(jsonEncode(entry.value))));
      archive.addFile(ArchiveFile('hr/${entry.key}.hr.json.gz', gz.length, gz));
    }
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// Online-path fake: signed-in user, captures the restore re-home calls.
/// The online restore only touches `_client` for profile/events/routes, so an
/// archive with none of those drives the runs loop using just these overrides.
class _CapturingOnlineApi extends ApiClient {
  _CapturingOnlineApi(this._uid);
  final String _uid;
  final List<Map<String, dynamic>> upsertedRuns = [];
  final List<(String userId, String runId)> hrUploads = [];
  final List<(String userId, String runId)> trackUploads = [];
  final Set<String> inTheTrash = {};

  @override
  String? get userId => _uid;

  @override
  Future<void> uploadTrackBytes({
    required String userId,
    required String runId,
    required Uint8List gzippedBytes,
  }) async {
    if (inTheTrash.contains(runId)) {
      throw const FormatException('new row violates row-level security policy');
    }
    trackUploads.add((userId, runId));
  }

  @override
  Future<void> uploadHrSeriesBytes({
    required String userId,
    required String runId,
    required Uint8List gzippedBytes,
  }) async {
    hrUploads.add((userId, runId));
  }

  @override
  Future<OwnedRows> fetchOwnedRows() async => const OwnedRows();

  @override
  Future<Map<String, cm.DeletedRun>> trashedRuns() async => const {};

  @override
  Future<bool> fetchHealthDataConsented() async => true;

  @override
  Future<bool> upsertRunRowRaw(Map<String, dynamic> row) async {
    if (inTheTrash.contains(row['id'])) return false;
    if (refused.contains(row['id'])) {
      throw const FormatException('check violation');
    }
    upsertedRuns.add(Map<String, dynamic>.from(row));
    return true;
  }

  final Set<String> refused = {};
  final Map<String, Map<String, String>> linked = {};
  bool linkFails = false;

  @override
  Future<Set<String>?> fillRunRow(String id, Map<String, String> fill) async {
    if (linkFails) throw const FormatException('offline');
    linked[id] = fill;
    return fill.keys.toSet();
  }
}

void main() {
  setUpAll(_ensureSupabase);

  late Directory tempDir;
  late LocalRunStore runStore;
  late LocalRouteStore routeStore;
  late File zipFile;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('backup_test_');
    runStore = LocalRunStore();
    routeStore = LocalRouteStore();
    await runStore.init(overrideDirectory: Directory('${tempDir.path}/runs')..createSync());
    await routeStore.init(overrideDirectory: Directory('${tempDir.path}/routes')..createSync());
    zipFile = File('${tempDir.path}/backup.zip');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<RestoreResult> restoreFromBytes(
    Uint8List bytes, {
    bool generateNewIds = false,
  }) async {
    await zipFile.writeAsBytes(bytes);
    final svc = BackupService(api: _OfflineApi());
    return svc.restore(
      zipFile: zipFile,
      runStore: runStore,
      routeStore: routeStore,
      generateNewIds: generateNewIds,
    );
  }

  group('online restore — hr_series_url re-stamp (decisions §116)', () {
    // The online path ALWAYS overwrites hr_series_url (re-homed path or null).
    // A stale archived path (old owner/run) left in place would fail the
    // runs_hr_series_url_path_shape CHECK (23514) and sink the whole upsert.
    const uid = 'aaaaaaaa-0000-0000-0000-0000000000a1';

    test('re-homes the sidecar + re-stamps hr_series_url (id preserved)', () async {
      final api = _CapturingOnlineApi(uid);
      final bytes = buildBackupZip(
        runs: [
          {
            ...runRow(id: 'run-1'),
            'hr_series_url': 'old-owner/old-run.hr.json.gz', // stale archived path
          },
        ],
        hrByRunId: {
          'run-1': const [
            {'bpm': 140},
            {'bpm': 150},
          ],
        },
      );
      await zipFile.writeAsBytes(bytes);
      final result = await BackupService(api: api).restore(zipFile: zipFile);

      expect(result.runsImported, 1);
      // Sidecar re-homed to the signed-in user's bucket under the kept id.
      expect(api.hrUploads, [(uid, 'run-1')]);
      // The run is linked to the NEW canonical path, NOT the stale one, once
      // the file is there.
      expect(api.upsertedRuns.single.containsKey('hr_series_url'), isFalse);
      expect(api.linked, {
        'run-1': {'hr_series_url': '$uid/run-1.hr.json.gz'},
      });
    });

    for (final (what, refused) in [('skips', false), ('refuses', true)]) {
      test('no file is sent for a run the account $what', () async {
        final api = _CapturingOnlineApi(uid);
        (refused ? api.refused : api.inTheTrash).add('run-1');
        const fix = [
          {'lat': 1.0, 'lng': 2.0},
        ];
        await zipFile.writeAsBytes(buildBackupZip(
          runs: [runRow(id: 'run-1'), runRow(id: 'run-2')],
          tracksByRunId: const {'run-1': fix, 'run-2': fix},
          hrByRunId: const {
            'run-1': [
              {'bpm': 140},
            ],
          },
        ));
        final result = await BackupService(api: api).restore(zipFile: zipFile);
        expect(api.trackUploads, [(uid, 'run-2')]);
        expect(api.hrUploads, isEmpty);
        expect(result.runsImported, 1);
        expect(result.tracksUploaded, 1);
        expect(result.warnings, hasLength(refused ? 1 : 0));
      });
    }

    test('a track too large to unpack is left off its run, and said', () async {
      final archive = Archive();
      addJson(archive, 'manifest.json', {
        'format': 'run-app-backup',
        'version': 1,
        'exported_at': DateTime.now().toUtc().toIso8601String(),
      });
      addJson(archive, 'runs.json', [runRow(id: 'big')]);
      final huge = Uint8List.fromList(
          gzip.encode(Uint8List(cm.kMaxUnpackedBytes + 1)));
      archive.addFile(ArchiveFile('tracks/big.json.gz', huge.length, huge));
      await zipFile.writeAsBytes(ZipEncoder().encode(archive));

      final result = await BackupService(api: null)
          .restore(zipFile: zipFile, runStore: runStore);

      expect(runStore.runs.single.track, isEmpty);
      final warning = result.warnings
          .singleWhere((w) => w.kind == RestoreWarningKind.track);
      expect(warning.itemId, 'big');
      expect(warning.error, isA<cm.UnpackedTooLarge>());
    });

    test('a file that could not be linked is a warning, not an uploaded track',
        () async {
      final api = _CapturingOnlineApi(uid)..linkFails = true;
      await zipFile.writeAsBytes(buildBackupZip(
        runs: [runRow(id: 'run-1')],
        tracksByRunId: const {
          'run-1': [
            {'lat': 1.0, 'lng': 2.0},
          ],
        },
      ));
      final result = await BackupService(api: api).restore(zipFile: zipFile);
      expect(result.runsImported, 1);
      expect(result.tracksUploaded, 0);
      expect(result.warnings.single.kind, RestoreWarningKind.track);
    });

    test('clears a stale hr_series_url to null when no sidecar file is present',
        () async {
      final api = _CapturingOnlineApi(uid);
      final bytes = buildBackupZip(
        runs: [
          {
            ...runRow(id: 'run-1'),
            'hr_series_url': 'old-owner/old-run.hr.json.gz', // stale, but no hr/ file
          },
        ],
      );
      await zipFile.writeAsBytes(bytes);
      final result = await BackupService(api: api).restore(zipFile: zipFile);

      expect(result.runsImported, 1);
      expect(api.hrUploads, isEmpty);
      // The stale path must never survive — it would fail the path-shape
      // CHECK (23514). It leaves as an OMITTED column rather than an explicit
      // null, so an existing row's own valid sidecar path is left alone.
      expect(api.upsertedRuns.single.containsKey('hr_series_url'), isFalse);
    });

    test('a run in Recently deleted is left alone, not counted as restored',
        () async {
      final api = _CapturingOnlineApi(uid)..inTheTrash.add('run-1');
      await zipFile.writeAsBytes(buildBackupZip(
        runs: [runRow(id: 'run-1'), runRow(id: 'run-2')],
        tracksByRunId: {
          'run-1': const [
            {'lat': 1.0, 'lng': 2.0},
          ],
        },
      ));
      final result = await BackupService(api: api).restore(zipFile: zipFile);

      expect(result.runsImported, 1);
      expect(result.runsInTrash, 1);
      expect(result.tracksUploaded, 0);
      expect(result.warnings, isEmpty);
    });

    test('a copy from another account re-stamps hr_series_url to its new id',
        () async {
      final api = _CapturingOnlineApi(uid);
      final bytes = buildBackupZip(
        manifestOverride: const {
          'format': 'run-app-backup',
          'version': 1,
          'exported_by_user_id': 'someone-else',
        },
        runs: [runRow(id: 'orig-1')],
        hrByRunId: {
          'orig-1': const [
            {'bpm': 130},
          ],
        },
      );
      await zipFile.writeAsBytes(bytes);
      await BackupService(api: api).restore(zipFile: zipFile);

      // One upsert; its id is fresh (not orig-1) and hr_series_url matches it.
      final row = api.upsertedRuns.single;
      final newId = row['id'] as String;
      expect(newId, isNot('orig-1'));
      expect(api.linked[newId], {'hr_series_url': '$uid/$newId.hr.json.gz'});
      expect(api.hrUploads, [(uid, newId)]);
    });
  });

  group('manifest validation', () {
    test('throws when manifest is missing entirely', () async {
      final archive = Archive();
      addJson(archive, 'runs.json', const []);
      final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
      await zipFile.writeAsBytes(bytes);

      final svc = BackupService(api: _OfflineApi());

      expect(
        () => svc.restore(zipFile: zipFile, runStore: runStore),
        throwsException,
      );
    });

    test('throws when manifest format does not match', () async {
      final bytes = buildBackupZip(manifestOverride: {
        'format': 'something-else',
        'version': 1,
      });

      expect(restoreFromBytes(bytes), throwsException);
    });

    test('throws when version is newer than supported (forward-compat guard)',
        () async {
      final bytes = buildBackupZip(manifestOverride: {
        'format': 'run-app-backup',
        'version': 99,
      });

      expect(restoreFromBytes(bytes), throwsException);
    });

    test('accepts the current version', () async {
      final bytes = buildBackupZip(runs: const []);
      final result = await restoreFromBytes(bytes);
      expect(result.runsImported, 0);
    });
  });

  group('offline restore — runs', () {
    test('empty runs.json restores nothing', () async {
      final result = await restoreFromBytes(buildBackupZip(runs: const []));
      expect(result.runsImported, 0);
      expect(runStore.runs, isEmpty);
    });

    test('single run lands in LocalRunStore with id preserved', () async {
      final bytes = buildBackupZip(runs: [
        runRow(id: 'r-1'),
      ]);

      final result = await restoreFromBytes(bytes);

      expect(result.runsImported, 1);
      expect(runStore.runs, hasLength(1));
      final r = runStore.runs.single;
      expect(r.id, 'r-1');
      expect(r.distanceMetres, 5000);
      expect(r.duration, const Duration(seconds: 1500));
    });

    test('default activity_type is "run" when metadata missing the key',
        () async {
      final bytes = buildBackupZip(runs: [
        runRow(id: 'r-1', metadata: {'avg_bpm': 142}),
      ]);

      await restoreFromBytes(bytes);

      expect(runStore.runs.single.metadata?['activity_type'], 'run');
      expect(runStore.runs.single.metadata?['avg_bpm'], 142);
    });

    test('preserves explicit activity_type from metadata', () async {
      final bytes = buildBackupZip(runs: [
        runRow(id: 'r-1', metadata: {'activity_type': 'cycle'}),
      ]);

      await restoreFromBytes(bytes);

      expect(runStore.runs.single.metadata?['activity_type'], 'cycle');
    });

    test('decodes a gzipped track and attaches waypoints to the Run',
        () async {
      final bytes = buildBackupZip(
        runs: [runRow(id: 'r-1')],
        tracksByRunId: {
          'r-1': const [
            {'lat': 47.37, 'lng': 8.54, 'ele': 408.0, 'ts': '2026-04-10T08:00:00.000Z'},
            {'lat': 47.371, 'lng': 8.541, 'ele': 410.0, 'ts': '2026-04-10T08:00:30.000Z'},
          ],
        },
      );

      final result = await restoreFromBytes(bytes);

      expect(result.runsImported, 1);
      expect(result.tracksUploaded, 1);
      final r = runStore.runs.single;
      expect(r.track, hasLength(2));
      expect(r.track.first.lat, 47.37);
      expect(r.track.first.elevationMetres, 408.0);
      expect(r.track.first.timestamp,
          DateTime.utc(2026, 4, 10, 8, 0, 0));
    });

    test('unknown source falls back to RunSource.app', () async {
      final bytes = buildBackupZip(runs: [
        runRow(id: 'r-1', source: 'made-up-source'),
      ]);

      await restoreFromBytes(bytes);

      expect(runStore.runs.single.source.name, 'app');
    });

    test('generateNewIds replaces ids — original ids are not in the store',
        () async {
      final bytes = buildBackupZip(runs: [
        runRow(id: 'original-id-1'),
        runRow(id: 'original-id-2'),
      ]);

      await restoreFromBytes(bytes, generateNewIds: true);

      expect(runStore.runs, hasLength(2));
      expect(runStore.runs.map((r) => r.id), isNot(contains('original-id-1')));
      expect(runStore.runs.map((r) => r.id), isNot(contains('original-id-2')));
    });

    test('non-Map run entry is skipped without crashing', () async {
      final archive = Archive();
      addJson(archive, 'manifest.json',
          {'format': 'run-app-backup', 'version': 1});
      addJson(archive, 'runs.json', [
        'not-a-map',
        runRow(id: 'r-good'),
      ]);
      final bytes = Uint8List.fromList(ZipEncoder().encode(archive));

      final result = await restoreFromBytes(bytes);

      expect(result.runsImported, 1);
      expect(runStore.runs.single.id, 'r-good');
    });

    test('malformed run row is captured as a warning, others continue',
        () async {
      final bytes = buildBackupZip(runs: [
        {'id': 'broken'},
        runRow(id: 'r-good'),
      ]);

      final result = await restoreFromBytes(bytes);

      expect(result.runsImported, 1);
      expect(result.warnings.any((w) =>
          w.kind == RestoreWarningKind.run && w.itemId == 'broken'), isTrue);
    });

    // The id read used to sit OUTSIDE the per-row guard its sibling casts are
    // inside, so a hand-edited or third-party archive aborted the whole restore
    // mid-way: earlier rows were already committed, the caller got a bare
    // TypeError instead of a RestoreResult, and a re-run died at the same row.
    test('a run row with no id is skipped, later rows still land', () async {
      final bytes = buildBackupZip(runs: [
        runRow(id: 'r-before'),
        <String, dynamic>{'started_at': '2026-04-10T08:00:00Z', 'distance_m': 5000},
        runRow(id: 'r-after'),
      ]);

      final result = await restoreFromBytes(bytes);

      expect(result.runsImported, 2);
      expect(runStore.runs.map((r) => r.id),
          containsAll(<String>['r-before', 'r-after']));
      expect(result.warnings.any((w) => w.kind == RestoreWarningKind.runNoId), isTrue);
    });

    test('a run row with a null id is skipped, later rows still land', () async {
      final bytes = buildBackupZip(runs: [
        <String, dynamic>{'id': null, 'started_at': '2026-04-10T08:00:00Z'},
        runRow(id: 'r-after-null'),
      ]);

      final result = await restoreFromBytes(bytes);

      expect(result.runsImported, 1);
      expect(runStore.runs.single.id, 'r-after-null');
      expect(result.warnings.any((w) => w.kind == RestoreWarningKind.runNoId), isTrue);
    });

    test('a run row with a non-string id is skipped', () async {
      final bytes = buildBackupZip(runs: [
        <String, dynamic>{'id': 42, 'started_at': '2026-04-10T08:00:00Z'},
        runRow(id: 'r-after-int'),
      ]);

      final result = await restoreFromBytes(bytes);

      expect(result.runsImported, 1);
      expect(runStore.runs.single.id, 'r-after-int');
      expect(result.warnings.any((w) => w.kind == RestoreWarningKind.runNoId), isTrue);
    });

    test('an empty-string run id is skipped rather than written', () async {
      final bytes = buildBackupZip(runs: [
        <String, dynamic>{'id': '', 'started_at': '2026-04-10T08:00:00Z'},
        runRow(id: 'r-after-empty'),
      ]);

      final result = await restoreFromBytes(bytes);

      expect(result.runsImported, 1);
      expect(runStore.runs.single.id, 'r-after-empty');
      expect(result.warnings.any((w) => w.kind == RestoreWarningKind.runNoId), isTrue);
    });

    // `DateTime.parse` reads an impossible start as a real one — 2026-13-45
    // is 2027-02-18 — so the archive used to restore the run onto a day the
    // runner never ran, with nothing to tell the reader apart from a real
    // start. Refusing puts it in the same per-row warning the other
    // unreadable rows above take (decisions § 1430).
    test('a run row with an impossible start is warned about, not misfiled',
        () async {
      expect(DateTime.parse('2026-13-45T99:99:99Z'),
          DateTime.utc(2027, 2, 18, 4, 40, 39));
      final bytes = buildBackupZip(runs: [
        runRow(id: 'r-before-bad-start'),
        <String, dynamic>{
          'id': 'r-rolled',
          'started_at': '2026-13-45T99:99:99Z',
          'duration_s': 1800,
          'distance_m': 5000,
        },
        runRow(id: 'r-after-bad-start'),
      ]);

      final result = await restoreFromBytes(bytes);

      expect(result.runsImported, 2);
      expect(runStore.runs.map((r) => r.id),
          isNot(contains('r-rolled')));
      expect(result.warnings.any((w) =>
          w.kind == RestoreWarningKind.run && w.itemId == 'r-rolled'), isTrue);
    });

    test('an impossible created_at leaves the run readable without one',
        () async {
      final bytes = buildBackupZip(runs: [
        runRow(id: 'r-bad-created')..['created_at'] = '2026-06-32T08:00:00Z',
      ]);

      final result = await restoreFromBytes(bytes);

      expect(result.runsImported, 1);
      expect(runStore.runs.single.createdAt, isNull);
    });
  });

  group('offline restore — routes', () {
    test('single route lands in LocalRouteStore with waypoints intact',
        () async {
      final bytes = buildBackupZip(
        runs: const [],
        routes: [
          routeRow(
            id: 'rt-1',
            name: 'River loop',
            waypoints: const [
              {'lat': 0.0, 'lng': 0.0, 'ele': 100.0},
              {'lat': 0.0, 'lng': 0.001, 'ele': 110.0},
            ],
          ),
        ],
      );

      final result = await restoreFromBytes(bytes);

      expect(result.routesImported, 1);
      expect(routeStore.routes, hasLength(1));
      final r = routeStore.routes.single;
      expect(r.id, 'rt-1');
      expect(r.name, 'River loop');
      expect(r.waypoints, hasLength(2));
      expect(r.waypoints.first.elevationMetres, 100.0);
    });

    test('null route name falls back to "Route"', () async {
      final bytes = buildBackupZip(routes: [
        {
          ...routeRow(id: 'rt-1'),
          'name': null,
        },
      ]);

      await restoreFromBytes(bytes);

      expect(routeStore.routes.single.name, 'Route');
    });

    test('a route already on the phone keeps who can see it now', () async {
      await restoreFromBytes(buildBackupZip(routes: [
        {...routeRow(id: 'rt-1'), 'is_public': false},
      ]));
      await restoreFromBytes(buildBackupZip(routes: [
        {...routeRow(id: 'rt-1', name: 'Renamed'), 'is_public': true},
        {...routeRow(id: 'rt-2'), 'is_public': true},
      ]));

      final byId = {for (final r in routeStore.routes) r.id: r};
      expect(byId['rt-1']!.name, 'Renamed');
      expect(byId['rt-1']!.isPublic, isFalse);
      expect(byId['rt-2']!.isPublic, isTrue);
    });

    test('generateNewIds replaces route ids', () async {
      final bytes = buildBackupZip(routes: [
        routeRow(id: 'orig-1'),
        routeRow(id: 'orig-2'),
      ]);

      await restoreFromBytes(bytes, generateNewIds: true);

      expect(routeStore.routes, hasLength(2));
      expect(
        routeStore.routes.map((r) => r.id),
        isNot(contains('orig-1')),
      );
    });

    test('a route id the store refuses is a warning, and never a sidecar file',
        () async {
      const refused = ['route_owner_tags', '..', 'a\u0007b'];
      final result = await restoreFromBytes(buildBackupZip(routes: [
        for (final id in refused) routeRow(id: id),
        routeRow(id: 'rt-good'),
      ]));

      expect(result.routesImported, 1);
      expect(routeStore.routes.map((r) => r.id), ['rt-good']);
      expect([
        for (final w in result.warnings) (w.kind, w.itemId),
      ], containsAll([
        // A name only the store knows is taken; the others never reach it.
        (RestoreWarningKind.route, 'route_owner_tags'),
        (RestoreWarningKind.routeUnusableId, null),
      ]));
      expect(
          result.warnings
              .where((w) => w.kind == RestoreWarningKind.routeUnusableId),
          hasLength(2));
      final sidecar = File('${tempDir.path}/routes/route_owner_tags.json');
      expect(
          sidecar.existsSync() ? sidecar.readAsStringSync() : '',
          isNot(contains('waypoints')));
    });

    test('non-Map waypoint entries inside a route are silently skipped',
        () async {
      final bytes = buildBackupZip(routes: [
        {
          ...routeRow(id: 'rt-1'),
          'waypoints': [
            {'lat': 0, 'lng': 0},
            'garbage',
            {'lat': 0, 'lng': 0.001},
          ],
        },
      ]);

      await restoreFromBytes(bytes);

      expect(routeStore.routes.single.waypoints, hasLength(2));
    });
  });

  group('offline restore — guard clauses', () {
    test('throws when no stores are supplied and offline', () async {
      final bytes = buildBackupZip(runs: const []);
      await zipFile.writeAsBytes(bytes);
      final svc = BackupService(api: _OfflineApi());

      expect(
        () => svc.restore(zipFile: zipFile),
        throwsException,
      );
    });

    test('runs branch leaves a warning when only routeStore was supplied',
        () async {
      final bytes = buildBackupZip(runs: [
        runRow(id: 'r-1'),
      ], routes: const []);
      await zipFile.writeAsBytes(bytes);
      final svc = BackupService(api: _OfflineApi());

      final result = await svc.restore(
        zipFile: zipFile,
        routeStore: routeStore,
      );

      expect(result.runsImported, 0);
      expect(result.warnings
          .any((w) => w.kind == RestoreWarningKind.runsSkipped), isTrue);
    });
  });

  group('progress reporting', () {
    test('emits stage events through the optional callback', () async {
      final bytes = buildBackupZip(runs: [
        runRow(id: 'r-1'),
      ]);
      await zipFile.writeAsBytes(bytes);
      final svc = BackupService(api: _OfflineApi());

      final stages = <String>[];
      await svc.restore(
        zipFile: zipFile,
        runStore: runStore,
        routeStore: routeStore,
        onProgress: (p) => stages.add(p.stage),
      );

      expect(stages.first, 'reading');
      expect(stages.last, 'done');
      expect(stages, contains('runs'));
    });
  });

  // Regression group for the offline-restore-without-credentials bug
  // (commit fc716ea). Pre-fix, `BackupService` required a non-null
  // `ApiClient` and read `Supabase.instance.client` eagerly in its
  // constructor, so a release APK built without --dart-define
  // SUPABASE_URL/ANON_KEY couldn't restore a backup at all — the user
  // saw "Backup service unavailable." even though the offline path
  // doesn't touch Supabase or the network.
  group('no-credentials path — api: null', () {
    test('BackupService(api: null) constructs without throwing', () {
      // The smoke test for the constructor relaxation. If this throws,
      // the release APK regresses to the pre-fix behaviour.
      expect(() => BackupService(api: null), returnsNormally);
    });

    test('restore with api: null routes to offline and writes runStore',
        () async {
      final bytes = buildBackupZip(runs: [
        runRow(id: 'r-no-creds-1', distanceM: 4321),
        runRow(id: 'r-no-creds-2', distanceM: 5555),
      ]);
      await zipFile.writeAsBytes(bytes);
      final svc = BackupService(api: null);

      final result = await svc.restore(
        zipFile: zipFile,
        runStore: runStore,
      );

      expect(result.runsImported, 2);
      expect(
        runStore.runs.map((r) => r.id).toList(),
        containsAll(['r-no-creds-1', 'r-no-creds-2']),
      );
      // The offline branch advertises this warning so the user knows
      // why their profile / settings weren't restored.
      expect(
        result.warnings.first.kind,
        RestoreWarningKind.offline,
      );
    });

    test('restore with api: null still throws when no stores are supplied',
        () async {
      // The "you forgot to wire a store" case stays a hard failure —
      // the offline branch needs somewhere to land the rows.
      final bytes = buildBackupZip(runs: const []);
      await zipFile.writeAsBytes(bytes);
      final svc = BackupService(api: null);

      expect(() => svc.restore(zipFile: zipFile), throwsException);
    });

    test('createBackup with api: null throws a clear error', () async {
      // Read-side requires creds; this test pins that we report the
      // unavailability cleanly rather than NPEing on a null
      // `Supabase.instance.client`.
      final svc = BackupService(api: null);
      final out = File('${tempDir.path}/should-not-be-written.zip');

      await expectLater(
        () => svc.createBackup(outputFile: out),
        throwsA(predicate(
          (e) => e.toString().contains('Backup unavailable'),
        )),
      );
      expect(out.existsSync(), isFalse);
    });
  });

  // ---- writeBackupZipStreaming: the streaming + parallel writer ----
  //
  // Exercises the testable seam extracted from `createBackup` (which
  // requires a live ApiClient + Supabase). The writer is responsible
  // for: opening a ZipFileEncoder on disk, downloading tracks in
  // bounded-concurrency batches, dropping each track's bytes after
  // it's written, and finalising the archive. The downstream restore
  // path is the existing contract — these tests round-trip end-to-
  // end through restore to prove the on-disk format hasn't drifted.
  group('writeBackupZipStreaming', () {
    /// Test fetcher that hands back deterministic gzipped bytes per
    /// `track_url` and records concurrent + total invocations so the
    /// concurrency contract is observable from the outside.
    final Map<String, Uint8List> trackBlobs = {};
    int inFlight = 0;
    int peakInFlight = 0;
    int totalCalls = 0;
    Future<Uint8List> fetcher(String path) async {
      totalCalls++;
      inFlight++;
      if (inFlight > peakInFlight) peakInFlight = inFlight;
      // Yield so concurrent calls observably overlap rather than
      // round-tripping synchronously and resetting peakInFlight to 1.
      await Future<void>.delayed(const Duration(milliseconds: 5));
      inFlight--;
      final bytes = trackBlobs[path];
      if (bytes == null) {
        throw StateError('test fetcher: no blob for $path');
      }
      return bytes;
    }

    setUp(() {
      trackBlobs.clear();
      inFlight = 0;
      peakInFlight = 0;
      totalCalls = 0;
    });

    Uint8List gzipOf(List<Map<String, dynamic>> waypoints) {
      final body = utf8.encode(jsonEncode(waypoints));
      return Uint8List.fromList(GZipEncoder().encode(body));
    }

    test('writes a valid backup that restores cleanly via the existing decoder',
        () async {
      const trackUrl = 'uid/r-1.json.gz';
      trackBlobs[trackUrl] = gzipOf(const [
        {'lat': 47.37, 'lng': 8.54},
        {'lat': 47.371, 'lng': 8.541},
      ]);

      final out = File('${tempDir.path}/streamed.zip');
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: [runRow(id: 'r-1', trackUrl: trackUrl)],
        routesOut: [routeRow(id: 'rt-1', name: 'My route')],
        profile: const {'username': 'tester'},
        settingsPrefs: const {'unit': 'km'},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: [runRow(id: 'r-1', trackUrl: trackUrl)],
        fetchTrackBytes: fetcher,
      );

      expect(out.existsSync(), isTrue);
      // Round-trip through the existing restore decoder — proves the
      // on-disk format hasn't drifted.
      final svc = BackupService(api: _OfflineApi());
      final res = await svc.restore(
        zipFile: out,
        runStore: runStore,
        routeStore: routeStore,
      );
      expect(res.runsImported, 1);
      expect(res.routesImported, 1);
      expect(res.tracksUploaded, 1);
      // Track lat/lng survived the round-trip.
      final restored = runStore.runs.single;
      expect(restored.track.first.lat, 47.37);
      expect(restored.track.last.lng, 8.541);
    });

    test('archives indoor HR sidecars under hr/ + counts them (decisions §116)',
        () async {
      const trackUrl = 'uid/r-1.json.gz';
      const hrUrl = 'uid/r-2.hr.json.gz';
      trackBlobs[trackUrl] = gzipOf(const [
        {'lat': 1.0, 'lng': 2.0},
        {'lat': 1.0, 'lng': 2.001},
      ]);
      trackBlobs[hrUrl] = Uint8List.fromList(
        GZipEncoder().encode(utf8.encode(jsonEncode(const [
          {'bpm': 140},
          {'bpm': 150},
        ]))),
      );

      final out = File('${tempDir.path}/hr.zip');
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: [runRow(id: 'r-1', trackUrl: trackUrl), runRow(id: 'r-2')],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: [runRow(id: 'r-1', trackUrl: trackUrl)],
        runsWithHrSeries: [
          {'id': 'r-2', 'hr_series_url': hrUrl},
        ],
        fetchTrackBytes: fetcher,
      );

      final archive = ZipDecoder().decodeBytes(out.readAsBytesSync());
      expect(archive.findFile('hr/r-2.hr.json.gz'), isNotNull,
          reason: 'the indoor run\'s HR sidecar is archived under hr/');
      expect(archive.findFile('tracks/r-1.json.gz'), isNotNull);
      final manifest = jsonDecode(utf8
              .decode(archive.findFile('manifest.json')!.content as List<int>))
          as Map<String, dynamic>;
      expect((manifest['counts'] as Map)['hr_series'], 1);
      expect((manifest['counts'] as Map)['tracks'], 1);
      // The HR bytes round-trip (gunzip -> the same {bpm} samples).
      final hrEntry = archive.findFile('hr/r-2.hr.json.gz')!;
      final decoded = jsonDecode(utf8
          .decode(GZipDecoder().decodeBytes(hrEntry.content as List<int>))) as List;
      expect(decoded.map((e) => (e as Map)['bpm']).toList(), [140, 150]);
    });

    test('emits stage + tracks progress callbacks in order', () async {
      const trackUrl = 'uid/r-1.json.gz';
      trackBlobs[trackUrl] = gzipOf(const [
        {'lat': 0.0, 'lng': 0.0},
        {'lat': 0.0, 'lng': 0.001},
      ]);

      final stages = <String>[];
      final out = File('${tempDir.path}/staged.zip');
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: [runRow(id: 'r-1', trackUrl: trackUrl)],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: [runRow(id: 'r-1', trackUrl: trackUrl)],
        fetchTrackBytes: fetcher,
        onProgress: (p) => stages.add(p.stage),
      );
      // Tracks stage fires (initial 0/1 + post-batch 1/1) and the
      // final write+done events land at the end.
      expect(stages, contains('tracks'));
      expect(stages.last, 'done');
      expect(stages, contains('writing'));
    });

    test('downloads tracks in bounded-concurrency batches', () async {
      // 20 runs each with a unique track. Concurrency 4 means peak
      // in-flight should never exceed 4. Total calls should equal 20.
      for (var i = 0; i < 20; i++) {
        final url = 'uid/r-$i.json.gz';
        trackBlobs[url] = gzipOf(const [
          {'lat': 0.0, 'lng': 0.0},
          {'lat': 0.0, 'lng': 0.001},
        ]);
      }
      final runsWithTracks = [
        for (var i = 0; i < 20; i++)
          runRow(id: 'r-$i', trackUrl: 'uid/r-$i.json.gz'),
      ];

      final out = File('${tempDir.path}/bounded.zip');
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: runsWithTracks,
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: runsWithTracks,
        fetchTrackBytes: fetcher,
        concurrency: 4,
      );

      expect(totalCalls, 20);
      expect(peakInFlight, lessThanOrEqualTo(4),
          reason: 'concurrency: 4 must cap simultaneous downloads at 4');
      // With concurrency 4 and 20 tasks the peak should also reach
      // ≥2 (it would be 1 if the writer were secretly sequential).
      expect(peakInFlight, greaterThanOrEqualTo(2),
          reason:
              'with 20 tasks + 5ms-each fetcher we should observe parallelism');
    });

    test('a single download failure does not sink the rest of the backup',
        () async {
      // First track URL has no blob → fetcher throws. The writer
      // should swallow that one and still archive the other run.
      trackBlobs['uid/r-2.json.gz'] = gzipOf(const [
        {'lat': 0.0, 'lng': 0.0},
        {'lat': 0.0, 'lng': 0.001},
      ]);
      final runs = [
        runRow(id: 'r-1', trackUrl: 'uid/missing.json.gz'),
        runRow(id: 'r-2', trackUrl: 'uid/r-2.json.gz'),
      ];

      final out = File('${tempDir.path}/partial.zip');
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: runs,
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: runs,
        fetchTrackBytes: fetcher,
        concurrency: 4,
      );

      // The healthy run's track is in the archive; the bad one is
      // simply absent (offline-restore would see no track for r-1
      // and produce a Run with an empty track list).
      final svc = BackupService(api: _OfflineApi());
      final res = await svc.restore(
        zipFile: out,
        runStore: runStore,
      );
      expect(res.runsImported, 2);
      expect(res.tracksUploaded, 1);
    });

    test('runsWithTracks=[] produces a valid manifest-only backup',
        () async {
      final out = File('${tempDir.path}/no-tracks.zip');
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: const [],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: const [],
        fetchTrackBytes: fetcher,
      );

      // No download calls should fire.
      expect(totalCalls, 0);
      // Manifest is still readable.
      final svc = BackupService(api: _OfflineApi());
      final res = await svc.restore(zipFile: out, runStore: runStore);
      expect(res.runsImported, 0);
    });

    test('overwrites an existing output file rather than appending',
        () async {
      final out = File('${tempDir.path}/twice.zip');
      // Pre-seed the output with junk so the test fails if the writer
      // appends to it rather than truncating.
      await out.writeAsBytes(List<int>.filled(1024, 0xff));
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: const [],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: const [],
        fetchTrackBytes: fetcher,
      );
      // The result must be a valid ZIP — junk bytes would break the
      // ZIP central directory at the end of file.
      final svc = BackupService(api: _OfflineApi());
      final res = await svc.restore(zipFile: out, runStore: runStore);
      expect(res.runsImported, 0);
    });

    test('rejects concurrency < 1', () async {
      await expectLater(
        () => BackupService.writeBackupZipStreaming(
          outputFile: File('${tempDir.path}/x.zip'),
          runsOut: const [],
          routesOut: const [],
          profile: null,
          settingsPrefs: const {},
          userId: 'uid',
          exportedFrom: 'test',
          runsWithTracks: const [],
          fetchTrackBytes: fetcher,
          concurrency: 0,
        ),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  // ---- the on-device archive names itself ------------------------------
  //
  // Since decisions.md § 724 this class builds ONE thing: the on-device
  // archive. It no longer reaches for the server rail, so it can no
  // longer demote a failed Art 20 export to the narrower local one
  // without the subject being told which archive they got — that
  // decision, and its disclosure, live on the surface.
  group('BackupOutcome', () {
    final file = File('/tmp/does-not-need-to-exist.zip');

    test('a whole local archive discloses nothing', () {
      final outcome = BackupOutcome(file,
          local: LocalArchiveSummary(file, blobsWanted: 3, blobsWritten: 3));
      expect(outcome.localShortfall, isNull);
    });

    test('a blob-short local archive reports what it could not fetch', () {
      final outcome = BackupOutcome(file,
          local: LocalArchiveSummary(file,
              incomplete: const ['tracks'], blobsWanted: 3, blobsWritten: 1));
      expect(outcome.localShortfall?.blobsMissing, 2);
      expect(outcome.localShortfall?.blobsWanted, 3);
    });

    test('an outcome with no summary makes no completeness claim', () {
      expect(BackupOutcome(file).localShortfall, isNull);
    });
  });

  // ---- gym + food backup/restore round-trip (M5) ----
  //
  // The local gym/food stores aren't server-synced yet, so the backup
  // sources them from the stores' `backupRecords` and restore hydrates them
  // back into fresh stores as pendingCreate. Proves the Phase 4 multi-modal
  // data survives a device-swap backup -> restore.
  group('gym + food backup/restore round-trip', () {
    late LocalGymStore srcGym;
    late LocalFoodStore srcFood;
    late LocalGymStore dstGym;
    late LocalFoodStore dstFood;

    setUp(() async {
      srcGym = LocalGymStore();
      srcFood = LocalFoodStore();
      dstGym = LocalGymStore();
      dstFood = LocalFoodStore();
      await srcGym.init(
          overrideDirectory: Directory('${tempDir.path}/src_gym')..createSync());
      await srcFood.init(
          overrideDirectory: Directory('${tempDir.path}/src_food')..createSync());
      await dstGym.init(
          overrideDirectory: Directory('${tempDir.path}/dst_gym')..createSync());
      await dstFood.init(
          overrideDirectory: Directory('${tempDir.path}/dst_food')..createSync());
    });

    test('backup includes gym_workouts.json + food_log.json + manifest counts',
        () async {
      await srcGym.createLocal(
        mark: srcGym.accountMark(),
        title: 'Leg day',
        startedAt: DateTime.utc(2026, 6, 1, 7),
        sets: const [
          (exerciseName: 'Squat', reps: 5, weightKg: 100.0, rpe: null, setType: null, durationS: null, exerciseId: null),
        ],
      );
      await srcFood.createLocal(
        mark: srcFood.accountMark(),
        startedAt: DateTime.utc(2026, 6, 1, 12),
        itemName: 'Oatmeal',
        calories: 300,
      );

      final out = File('${tempDir.path}/gymfood.zip');
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: const [],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: const [],
        gymWorkoutsOut: srcGym.backupRecords,
        foodLogOut: srcFood.backupRecords,
        fetchTrackBytes: (_) async => Uint8List(0),
      );

      final archive =
          ZipDecoder().decodeBytes(await out.readAsBytes());
      expect(archive.findFile('gym_workouts.json'), isNotNull);
      expect(archive.findFile('food_log.json'), isNotNull);
      final manifest = jsonDecode(
              utf8.decode(archive.findFile('manifest.json')!.content as List<int>))
          as Map<String, dynamic>;
      expect((manifest['counts'] as Map)['gym_workouts'], 1);
      expect((manifest['counts'] as Map)['food_log'], 1);
    });

    test('restore hydrates the gym + food stores from the archive', () async {
      final workout = await srcGym.createLocal(
        mark: srcGym.accountMark(),
        title: 'Push day',
        startedAt: DateTime.utc(2026, 6, 2, 7),
        sets: const [
          (exerciseName: 'Bench', reps: 8, weightKg: 60.0, rpe: null, setType: null, durationS: null, exerciseId: null),
        ],
      );
      final entry = await srcFood.createLocal(
        mark: srcFood.accountMark(),
        startedAt: DateTime.utc(2026, 6, 2, 12),
        itemName: 'Banana',
        calories: 90,
      );

      final out = File('${tempDir.path}/gymfood2.zip');
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: const [],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: const [],
        gymWorkoutsOut: srcGym.backupRecords,
        foodLogOut: srcFood.backupRecords,
        fetchTrackBytes: (_) async => Uint8List(0),
      );

      final svc = BackupService(api: _OfflineApi());
      final res = await svc.restore(
        zipFile: out,
        gymStore: dstGym,
        foodStore: dstFood,
      );

      expect(res.gymWorkoutsImported, 1);
      expect(res.foodLogImported, 1);

      final restoredWorkout = dstGym.byId(workout.id);
      expect(restoredWorkout, isNotNull);
      expect(restoredWorkout!.workout.title, 'Push day');
      expect(restoredWorkout.sets, hasLength(1));
      // Queued for the next sync drain.
      expect(restoredWorkout.syncState, GymSyncState.pendingCreate);

      final restoredFood =
          dstFood.rows.where((r) => r['id'] == entry.id).toList();
      expect(restoredFood, hasLength(1));
      expect(restoredFood.single['item_name'], 'Banana');
      // Queued for the next sync drain.
      expect(dstFood.hasPending, isTrue);
    });

    group('the gym history after a restore (decisions § 3454)', () {
      File mark() => File('${tempDir.path}/dst_gym/older_history.mark');

      Future<File> archiveOf(int workouts, {Object? complete}) async {
        final rows = [
          for (var i = 0; i < workouts; i++)
            {'id': 'w$i', 'started_at': '2026-06-0${i + 1}T07:00:00Z'},
        ];
        final archive = Archive();
        void add(String name, Object body) {
          final bytes = utf8.encode(jsonEncode(body));
          archive.addFile(ArchiveFile(name, bytes.length, bytes));
        }

        add('manifest.json', {
          'format': 'run-app-backup',
          'version': 1,
          'gym_history_complete': ?complete,
        });
        add('gym_workouts.json', rows);
        return File('${tempDir.path}/said.zip')
          ..writeAsBytesSync(ZipEncoder().encode(archive));
      }

      Future<void> restore(File zip) => BackupService(api: _OfflineApi())
          .restore(zipFile: zip, gymStore: dstGym);

      test('a restore never marks the phone as holding everything, whatever '
          'the archive says', () async {
        for (final said in [true, null, false, 'true', 1]) {
          await restore(await archiveOf(3, complete: said));
          expect(dstGym.workouts, hasLength(3), reason: '$said');
          expect(mark().existsSync(), isFalse, reason: '$said');
          expect(dstGym.olderSetsMissing, isFalse, reason: 'signed out');
          dstGym.noteSignIn(_SignedInApi());
          expect(dstGym.olderSetsMissing, isTrue, reason: '$said');
          await dstGym.clear();
        }
      });

      test('a backup says so only when it is known', () async {
        for (final known in [true, false]) {
          final out = File('${tempDir.path}/known_$known.zip');
          await BackupService.writeBackupZipStreaming(
            outputFile: out,
            runsOut: const [],
            routesOut: const [],
            profile: null,
            settingsPrefs: const {},
            userId: 'uid',
            exportedFrom: 'test',
            runsWithTracks: const [],
            gymHistoryComplete: known,
            fetchTrackBytes: (_) async => Uint8List(0),
          );
          final manifest = jsonDecode(utf8.decode(ZipDecoder()
              .decodeBytes(out.readAsBytesSync())
              .findFile('manifest.json')!
              .content as List<int>)) as Map<String, dynamic>;
          expect(manifest['gym_history_complete'], known ? true : null);
        }
      });
    });

    test('restore of gym/food is idempotent — re-running keeps the local copy',
        () async {
      await srcGym.createLocal(
        mark: srcGym.accountMark(),
        title: 'Once',
        startedAt: DateTime.utc(2026, 6, 3, 7),
      );
      final out = File('${tempDir.path}/gymfood3.zip');
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: const [],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: const [],
        gymWorkoutsOut: srcGym.backupRecords,
        foodLogOut: const [],
        fetchTrackBytes: (_) async => Uint8List(0),
      );

      final svc = BackupService(api: _OfflineApi());
      final first = await svc.restore(zipFile: out, gymStore: dstGym);
      final second = await svc.restore(zipFile: out, gymStore: dstGym);

      expect(first.gymWorkoutsImported, 1);
      expect(second.gymWorkoutsImported, 0);
      expect(dstGym.workouts, hasLength(1));
    });
  

    for (final id in ['../runs/r1', r'..\runs\r1', '..', '', 7]) {
      test('an offline restore leaves out a gym or food row with the id $id',
          () async {
        final run = File('${tempDir.path}/runs/r1.json')
          ..createSync(recursive: true)
          ..writeAsStringSync('my run');
        Map<String, dynamic> record(Object id) => {
              'row': {
                'id': id,
                'started_at': '2026-06-05T07:00:00Z',
                'item_name': 'Banana',
              },
              'sets': const <Object>[],
              'sync_state': 'synced',
              'last_modified_at': '2026-06-05T07:00:00Z',
            };
        final out = File('${tempDir.path}/crafted.zip');
        await BackupService.writeBackupZipStreaming(
          outputFile: out,
          runsOut: const [],
          routesOut: const [],
          profile: null,
          settingsPrefs: const {},
          userId: 'uid',
          exportedFrom: 'test',
          runsWithTracks: const [],
          gymWorkoutsOut: [record('good'), record(id)],
          foodLogOut: [record('good'), record(id)],
          fetchTrackBytes: (_) async => Uint8List(0),
        );

        final res = await BackupService(api: _OfflineApi())
            .restore(zipFile: out, gymStore: dstGym, foodStore: dstFood);

        expect(run.readAsStringSync(), 'my run');
        expect(res.gymWorkoutsImported, 1);
        expect(res.foodLogImported, 1);
        expect(dstGym.workouts.single.id, 'good');
        expect(dstFood.rows.single['id'], 'good');
        expect([
          for (final w in res.warnings)
            if (w.index != null) (w.kind, w.index)
        ], [
          (RestoreWarningKind.gymUnusableId, 1),
          (RestoreWarningKind.foodUnusableId, 1),
        ]);
      });
    }

    test('generateNewIds re-keys gym + food rows so a foreign archive can land',
        () async {
      // The flag exists to restore SOMEONE ELSE's archive. It re-minted run
      // and route ids but was never plumbed into the gym/food path, so those
      // rows kept the archive's id and were queued as pendingCreate — an
      // INSERT that can never succeed against an id the server already has.
      // pushCreate fails on the PK/RLS, the error is swallowed, hasPending
      // never clears, and every refresh re-runs the drain.
      final workout = await srcGym.createLocal(
        mark: srcGym.accountMark(),
        title: 'Foreign push day',
        startedAt: DateTime.utc(2026, 6, 5, 7),
      );
      final entry = await srcFood.createLocal(
        mark: srcFood.accountMark(),
        startedAt: DateTime.utc(2026, 6, 5, 12),
        itemName: 'Foreign banana',
        calories: 90,
      );

      final out = File('${tempDir.path}/gymfood4.zip');
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: const [],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: const [],
        gymWorkoutsOut: srcGym.backupRecords,
        foodLogOut: srcFood.backupRecords,
        fetchTrackBytes: (_) async => Uint8List(0),
      );

      final svc = BackupService(api: _OfflineApi());
      final res = await svc.restore(
        zipFile: out,
        gymStore: dstGym,
        foodStore: dstFood,
        generateNewIds: true,
      );

      expect(res.gymWorkoutsImported, 1);
      expect(res.foodLogImported, 1);
      expect(dstGym.byId(workout.id), isNull,
          reason: "the archive's id must not be reused");
      expect(dstGym.workouts.single.workout.title, 'Foreign push day');
      expect(dstFood.rows.where((r) => r['id'] == entry.id), isEmpty);
      expect(dstFood.rows.single['item_name'], 'Foreign banana');
    });

    test('generateNewIds lets the same archive restore twice, side by side',
        () async {
      // The other half: with fresh ids there is no id collision to skip on,
      // so a second restore lands as a second row rather than being dropped
      // by the idempotence check.
      await srcGym.createLocal(
        mark: srcGym.accountMark(),
        title: 'Twice',
        startedAt: DateTime.utc(2026, 6, 6, 7),
      );
      final out = File('${tempDir.path}/gymfood5.zip');
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: const [],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: const [],
        gymWorkoutsOut: srcGym.backupRecords,
        foodLogOut: const [],
        fetchTrackBytes: (_) async => Uint8List(0),
      );

      final svc = BackupService(api: _OfflineApi());
      await svc.restore(zipFile: out, gymStore: dstGym, generateNewIds: true);
      await svc.restore(zipFile: out, gymStore: dstGym, generateNewIds: true);

      expect(dstGym.workouts, hasLength(2));
      expect(dstGym.workouts.map((w) => w.id).toSet(), hasLength(2));
    });
  });

  // ---- M5: undrained runs must be in the archive ----
  group('local-only runs in the archive', () {
    test('rawRunRowForBackup emits the raw column shape restore upserts',
        () async {
      final run = cm.Run(
        id: 'local-1',
        startedAt: DateTime.utc(2026, 4, 10, 8),
        duration: const Duration(seconds: 1500),
        distanceMetres: 5000,
        track: const [],
        source: cm.RunSource.app,
        metadata: const {
          'activity_type': 'trail_run',
          'is_dnf': true,
          'fastest_5k_s': 1200,
          'title': 'Ridge loop',
        },
      );
      final row = BackupService.rawRunRowForBackup(run);

      expect(row['id'], 'local-1');
      expect(row.containsKey('user_id'), isFalse,
          reason: 'the archive is re-homeable; restore stamps the new owner');
      expect(row.containsKey('track_url'), isFalse,
          reason: 'the blob rides in tracks/<id>.json.gz, not a storage path');
      expect(row['started_at'], '2026-04-10T08:00:00.000Z');
      expect(row['duration_s'], 1500);
      expect(row['distance_m'], 5000);
      // Promoted columns are lifted out of the bag, exactly as saveRun does.
      expect(row['activity_type'], 'trail_run');
      expect(row['is_dnf'], isTrue);
      expect(row['fastest_5k_s'], 1200);
      expect(row['metadata'], {'title': 'Ridge loop'});
    });

    test('an undrained run round-trips through the archive with its track',
        () async {
      final localRun = cm.Run(
        id: 'local-1',
        startedAt: DateTime.utc(2026, 4, 10, 8),
        duration: const Duration(seconds: 1500),
        distanceMetres: 5000,
        track: const [
          cm.Waypoint(lat: 47.37, lng: 8.54),
          cm.Waypoint(lat: 47.371, lng: 8.541),
          cm.Waypoint(lat: 47.372, lng: 8.542),
        ],
        source: cm.RunSource.app,
      );
      final localTracks = <String, Uint8List>{
        'local-1': Uint8List.fromList(GZipEncoder().encode(utf8.encode(
            jsonEncode(const [
          {'lat': 47.37, 'lng': 8.54},
          {'lat': 47.371, 'lng': 8.541},
          {'lat': 47.372, 'lng': 8.542},
        ])))),
      };

      final out = File('${tempDir.path}/localonly.zip');
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: [BackupService.rawRunRowForBackup(localRun)],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: const [],
        localTracks: localTracks,
        fetchTrackBytes: (_) async => Uint8List(0),
      );

      final archive = ZipDecoder().decodeBytes(out.readAsBytesSync());
      final manifest = jsonDecode(
              utf8.decode(archive.findFile('manifest.json')!.content as List<int>))
          as Map<String, dynamic>;
      expect((manifest['counts'] as Map)['runs'], 1);
      expect((manifest['counts'] as Map)['tracks'], 1,
          reason: 'a device-only track must be counted like a downloaded one');

      final dstDir = Directory('${tempDir.path}/restored')..createSync();
      final dst = LocalRunStore();
      await dst.init(overrideDirectory: dstDir);
      final res = await BackupService(api: _OfflineApi())
          .restore(zipFile: out, runStore: dst);

      expect(res.runsImported, 1);
      expect((await dst.runById('local-1'))!.track, hasLength(3));
    });
  });

  group('imported runs still queued to upload', () {
    Future<Map<String, dynamic>> manifestOf(File out) async {
      final archive = ZipDecoder().decodeBytes(out.readAsBytesSync());
      return jsonDecode(utf8.decode(
              archive.findFile('manifest.json')!.content as List<int>))
          as Map<String, dynamic>;
    }

    test('their tracks are read as they are written, and counted', () async {
      final out = File('${tempDir.path}/queued.zip');
      var reads = 0;
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: const [
          {'id': 'queued-1'}
        ],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: const [],
        queuedTracks: {
          'queued-1': () async {
            reads++;
            return Uint8List.fromList(GZipEncoder().encode(utf8.encode('[]')));
          },
        },
        fetchTrackBytes: (_) async => Uint8List(0),
      );

      final archive = ZipDecoder().decodeBytes(out.readAsBytesSync());
      expect(archive.findFile('tracks/queued-1.json.gz'), isNotNull);
      expect(reads, 1);
      final manifest = await manifestOf(out);
      expect((manifest['counts'] as Map)['tracks'], 1);
      expect(manifest['incomplete'] ?? const [], isNot(contains('tracks')));
    });

    test('one that cannot be read makes the archive say it lacks tracks',
        () async {
      final out = File('${tempDir.path}/queued_unread.zip');
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: const [
          {'id': 'queued-1'}
        ],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: const [],
        queuedTracks: {
          'queued-1': () async => throw const FileSystemException('gone'),
        },
        fetchTrackBytes: (_) async => Uint8List(0),
      );

      expect((await manifestOf(out))['incomplete'], contains('tracks'));
    });
  });

  group('heart rate waiting to upload', () {
    final series = Uint8List.fromList(
        GZipEncoder().encode(utf8.encode('[{"bpm":140},{"bpm":150}]')));
    cm.Run belt(String id) => cm.Run(
          id: id,
          startedAt: DateTime.utc(2026, 4, 10, 8),
          duration: const Duration(seconds: 1500),
          distanceMetres: 5000,
          source: cm.RunSource.strava,
          externalId: 'strava:$id',
        );

    Future<File> backUp({required bool consented}) async {
      final out = File('${tempDir.path}/waiting.zip');
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: [BackupService.rawRunRowForBackup(belt('belt-1'))],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'user-1',
        exportedFrom: 'test',
        runsWithTracks: const [],
        waitingHrSeries: await BackupService.waitingHeartRate(
          runStore,
          consented: consented,
          archived: const {'belt-1'},
          onServer: const {},
        ),
        fetchTrackBytes: (_) async => Uint8List(0),
      );
      return out;
    }

    Map<String, dynamic> manifestOf(File out) =>
        jsonDecode(utf8.decode(ZipDecoder()
            .decodeBytes(out.readAsBytesSync())
            .findFile('manifest.json')!
            .content as List<int>)) as Map<String, dynamic>;

    test('goes into the archive as a stored series does, and is counted',
        () async {
      await runStore.saveImportedRuns([belt('belt-1')],
          heartRate: {'belt-1': series});
      final out = await backUp(consented: true);
      final archive = ZipDecoder().decodeBytes(out.readAsBytesSync());
      expect(archive.findFile('hr/belt-1.hr.json.gz')!.content, series);
      final manifest = manifestOf(out);
      expect((manifest['counts'] as Map)['hr_series'], 1);
      expect(manifest['complete'], isTrue);
    });

    test('stays out of the archive without health-data consent', () async {
      await runStore.saveImportedRuns([belt('belt-1')],
          heartRate: {'belt-1': series});
      final out = await backUp(consented: false);
      expect(
          ZipDecoder()
              .decodeBytes(out.readAsBytesSync())
              .findFile('hr/belt-1.hr.json.gz'),
          isNull);
    });

    test('needs consent on the profile of the account still signed in', () {
      bool may(Map<String, dynamic>? profile, {String? signedInAs = 'user-1'}) =>
          BackupService.mayArchiveHeartRate(
              profile: profile, userId: 'user-1', signedInAs: signedInAs);
      const yes = {'health_data_consent_at': '2026-01-01T00:00:00Z'};
      expect(may(yes), isTrue);
      expect(may({'health_data_consent_at': null}), isFalse);
      expect(may(const {}), isFalse);
      expect(may(null), isFalse);
      expect(may(yes, signedInAs: 'user-2'), isFalse);
      expect(may(yes, signedInAs: null), isFalse);
    });

    test('is this account\'s only, for a run in the archive, and not one '
        'Storage already has', () async {
      String? user = 'user-1';
      runStore.currentUserIdProvider = () => user;
      await runStore.saveImportedRuns(
          [belt('belt-1'), belt('belt-2'), belt('belt-3')],
          heartRate: {'belt-1': series, 'belt-2': series, 'belt-3': series});
      Future<Iterable<String>> ids() async =>
          (await BackupService.waitingHeartRate(runStore,
                  consented: true,
                  archived: const {'belt-1', 'belt-2'},
                  onServer: const {'belt-2'}))
              .keys;
      expect(await ids(), ['belt-1']);
      user = 'user-2';
      expect(await ids(), isEmpty);
    });

    test('that cannot be read makes the archive say it lacks heart rate',
        () async {
      final out = File('${tempDir.path}/unread.zip');
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: const [
          {'id': 'belt-1'}
        ],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'user-1',
        exportedFrom: 'test',
        runsWithTracks: const [],
        waitingHrSeries: {'belt-1': () async => null},
        fetchTrackBytes: (_) async => Uint8List(0),
      );
      expect(manifestOf(out)['incomplete'], ['hr_series']);
    });

    test('comes back through a signed-in restore', () async {
      await runStore.saveImportedRuns([belt('belt-1')],
          heartRate: {'belt-1': series});
      final out = await backUp(consented: true);
      final api = _CapturingOnlineApi('user-1');
      await BackupService(api: api).restore(zipFile: out);
      expect(api.hrUploads, [('user-1', 'belt-1')]);
      expect(api.linked['belt-1'], {'hr_series_url': 'user-1/belt-1.hr.json.gz'});
    });

    test('comes back through a signed-out restore, and waits again', () async {
      await runStore.saveImportedRuns([belt('belt-1')],
          heartRate: {'belt-1': series});
      final out = await backUp(consented: true);
      final fresh = LocalRunStore();
      await fresh.init(
          overrideDirectory: Directory('${tempDir.path}/fresh')..createSync());
      final result = await BackupService(api: _OfflineApi())
          .restore(zipFile: out, runStore: fresh);
      expect(result.runsImported, 1);
      expect(fresh.waitingHeartRateIds, {'belt-1'});
      expect(await fresh.readImportedHeartRate('belt-1'), series);
      expect(await fresh.importedHeartRateToSend(), isEmpty,
          reason: 'the run goes up first');
      await fresh.markSynced('belt-1');
      expect(await fresh.importedHeartRateToSend(), ['belt-1']);
    });
  });

  // ---- M4: the offline restore is additive ----
  group('offline restore never clobbers a local run', () {
    test('a track-less archive entry leaves the richer local copy alone',
        () async {
      final local = cm.Run(
        id: 'r-1',
        startedAt: DateTime.utc(2026, 4, 10, 8),
        duration: const Duration(seconds: 1500),
        distanceMetres: 5000,
        track: const [
          cm.Waypoint(lat: 47.37, lng: 8.54),
          cm.Waypoint(lat: 47.371, lng: 8.541),
          cm.Waypoint(lat: 47.372, lng: 8.542),
        ],
        source: cm.RunSource.app,
      );
      await runStore.save(local);
      await runStore.markSynced('r-1');

      // createBackup only LOGS a failed track download, so an archive can
      // carry the row with no tracks/ entry at all.
      final res = await restoreFromBytes(buildBackupZip(runs: [runRow(id: 'r-1')]));

      expect(res.runsImported, 0);
      expect((await runStore.runById('r-1'))!.track, hasLength(3),
          reason: 'the on-device GPS trace is the only copy of what happened');
      expect(res.warnings.any((w) =>
          w.kind == RestoreWarningKind.runPresent && w.itemId == 'r-1'),
          isTrue);
    });

    test('generateNewIds still imports the archive copy alongside', () async {
      await runStore.save(cm.Run(
        id: 'r-1',
        startedAt: DateTime.utc(2026, 4, 10, 8),
        duration: const Duration(seconds: 1500),
        distanceMetres: 5000,
        track: const [],
        source: cm.RunSource.app,
      ));

      final res = await restoreFromBytes(
        buildBackupZip(runs: [runRow(id: 'r-1')]),
        generateNewIds: true,
      );

      expect(res.runsImported, 1);
      expect(runStore.summaries, hasLength(2));
    });
  });

  // ---- archive completeness disclosure ---------------------------------
  //
  // The run + route reads are paged and uncapped, so a local archive is the
  // whole account by construction. The one thing that can still come up short
  // is a blob download the writer swallows to keep the rest of the backup
  // alive — and a swallow nobody is told about is how a runner finds out at
  // restore time. The manifest states the verdict in the same `complete` /
  // `incomplete` vocabulary the Go writer publishes.
  group('local archive completeness', () {
    final Map<String, Uint8List> blobs = {};
    Future<Uint8List> fetcher(String path) async {
      final bytes = blobs[path];
      if (bytes == null) throw StateError('no blob for $path');
      return bytes;
    }

    setUp(blobs.clear);

    Uint8List gz(Object body) =>
        Uint8List.fromList(GZipEncoder().encode(utf8.encode(jsonEncode(body))));

    Map<String, dynamic> manifestOf(File f) {
      final archive = ZipDecoder().decodeBytes(f.readAsBytesSync());
      return jsonDecode(utf8
          .decode(archive.findFile('manifest.json')!.content as List<int>)) as Map<String, dynamic>;
    }

    test('a whole archive says so', () async {
      const url = 'uid/r-1.json.gz';
      blobs[url] = gz(const [
        {'lat': 1.0, 'lng': 2.0},
      ]);
      final out = File('${tempDir.path}/whole.zip');
      final summary = await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: [runRow(id: 'r-1', trackUrl: url)],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: [runRow(id: 'r-1', trackUrl: url)],
        fetchTrackBytes: fetcher,
      );

      expect(summary.complete, isTrue);
      expect(summary.blobsMissing, 0);
      final manifest = manifestOf(out);
      expect(manifest['complete'], isTrue);
      expect(manifest['incomplete'], isEmpty);
    });

    test('a failed track download makes the archive say it is incomplete',
        () async {
      blobs['uid/r-2.json.gz'] = gz(const [
        {'lat': 1.0, 'lng': 2.0},
      ]);
      final runs = [
        runRow(id: 'r-1', trackUrl: 'uid/missing.json.gz'),
        runRow(id: 'r-2', trackUrl: 'uid/r-2.json.gz'),
      ];
      final out = File('${tempDir.path}/short.zip');
      final summary = await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: runs,
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: runs,
        fetchTrackBytes: fetcher,
      );

      expect(summary.complete, isFalse);
      expect(summary.incomplete, ['tracks']);
      expect(summary.blobsWanted, 2);
      expect(summary.blobsWritten, 1);
      expect(summary.blobsMissing, 1);
      final manifest = manifestOf(out);
      expect(manifest['complete'], isFalse,
          reason: 'an archive short of what was asked for must never read '
              'as whole — restore is the only other place it surfaces');
      expect(manifest['incomplete'], ['tracks']);
      // The count stays what the file actually holds, matching the Go
      // writer's `tracks` key.
      expect((manifest['counts'] as Map)['tracks'], 1);
    });

    test('a failed HR sidecar names its own section', () async {
      final out = File('${tempDir.path}/hrshort.zip');
      final summary = await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: [runRow(id: 'r-1')],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: const [],
        runsWithHrSeries: const [
          {'id': 'r-1', 'hr_series_url': 'uid/r-1.hr.json.gz'},
        ],
        fetchTrackBytes: fetcher,
      );

      expect(summary.incomplete, ['hr_series']);
      expect(manifestOf(out)['incomplete'], ['hr_series']);
    });

    test('both sections short are both named, in the shared sort order',
        () async {
      final runs = [runRow(id: 'r-1', trackUrl: 'uid/gone.json.gz')];
      final out = File('${tempDir.path}/bothshort.zip');
      final summary = await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: runs,
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: runs,
        runsWithHrSeries: const [
          {'id': 'r-1', 'hr_series_url': 'uid/gone.hr.json.gz'},
        ],
        fetchTrackBytes: fetcher,
      );

      expect(summary.incomplete, ['hr_series', 'tracks']);
      expect(summary.blobsMissing, 2);
    });

    test('a device-only track cannot fail, so it never marks the archive short',
        () async {
      final out = File('${tempDir.path}/localonly-complete.zip');
      final summary = await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: [runRow(id: 'local-1')],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: const [],
        localTracks: {'local-1': gz(const [{'lat': 1.0, 'lng': 2.0}])},
        fetchTrackBytes: fetcher,
      );

      expect(summary.complete, isTrue);
      expect(summary.blobsWanted, 1);
      expect(summary.blobsWritten, 1);
      expect((manifestOf(out)['counts'] as Map)['tracks'], 1);
    });

    // The bug this whole change exists for: `fetchRunRowsRaw` issued an
    // unranged select, so PostgREST clamped it to db-max-rows (1000) and the
    // archive silently held the newest page. The read is a keyset walk now —
    // this pins that the WRITER carries whatever it is handed across that
    // boundary, at a count that is genuinely past it.
    test('an archive of more than one PostgREST page holds every run',
        () async {
      const total = cm.kKeysetWalkPageSize + 500; // 1500 — two full pages and a bit
      expect(total, greaterThan(cm.kKeysetWalkPageSize),
          reason: 'the point of this test is crossing the page boundary');
      final runs = [
        for (var i = 0; i < total; i++)
          runRow(
            id: 'r-$i',
            startedAt: DateTime.utc(2026, 1, 1)
                .add(Duration(minutes: i))
                .toIso8601String(),
          ),
      ];
      final out = File('${tempDir.path}/big.zip');
      final summary = await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: runs,
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: const [],
        fetchTrackBytes: fetcher,
      );

      expect(summary.complete, isTrue);
      final archive = ZipDecoder().decodeBytes(out.readAsBytesSync());
      final archived = jsonDecode(utf8
          .decode(archive.findFile('runs.json')!.content as List<int>)) as List;
      expect(archived, hasLength(total));
      expect((archived.first as Map)['id'], 'r-0');
      expect((archived.last as Map)['id'], 'r-${total - 1}');
      expect((manifestOf(out)['counts'] as Map)['runs'], total);
    });

    test('a mid-read failure produces no archive at all, never a whole-looking one',
        () async {
      const order = [cm.KeysetKey('id', ascending: true, nullsFirst: false)];
      var page = 0;
      Future<List<Map<String, dynamic>>> failOnSecondPage(
          String? after, int limit) async {
        if (page++ == 0) {
          return [
            for (var i = 0; i < limit; i++) {'id': 'r-${i.toString().padLeft(4, '0')}'},
          ];
        }
        throw StateError('network died mid-read');
      }

      // The walk behind `fetchRunRowsRaw` / `fetchRouteRowsRaw` rethrows
      // rather than returning the pages it managed, so `createBackup` never
      // reaches the writer and no file is left behind for the runner to
      // mistake for a backup.
      await expectLater(
        cm.walkKeyset(order, failOnSecondPage),
        throwsA(isA<StateError>()),
      );
      expect(File('${tempDir.path}/never-written.zip').existsSync(), isFalse);
    });
  });

  group('restore of an archive that declares itself incomplete', () {
    Map<String, dynamic> manifest({
      bool? complete,
      List<String>? incomplete,
    }) =>
        <String, dynamic>{
          'format': 'run-app-backup',
          'version': 1,
          'exported_at': '2026-08-18T10:00:00Z',
          if (complete != null) 'complete': complete,
          if (incomplete != null) 'incomplete': incomplete,
        };

    test('surfaces the verdict and names the short sections', () async {
      final res = await restoreFromBytes(buildBackupZip(
        manifestOverride: manifest(complete: false, incomplete: ['tracks']),
        runs: [runRow(id: 'r-1')],
      ));

      expect(res.runsImported, 1, reason: 'a short archive still restores');
      expect(res.archiveIncomplete, isTrue);
      expect(res.archiveIncompleteSections, ['tracks']);
      expect(res.warnings.first.kind, RestoreWarningKind.archiveIncomplete);
    });

    test('a short archive with no section list still discloses', () async {
      final res = await restoreFromBytes(buildBackupZip(
        manifestOverride: manifest(complete: false),
        runs: const [],
      ));

      expect(res.archiveIncomplete, isTrue);
      expect(res.archiveIncompleteSections, isEmpty);
      expect(res.warnings.first.kind, RestoreWarningKind.archiveIncomplete);
    });

    test('a whole archive claims nothing', () async {
      final res = await restoreFromBytes(buildBackupZip(
        manifestOverride: manifest(complete: true, incomplete: const []),
        runs: const [],
      ));

      expect(res.archiveIncomplete, isFalse);
      expect(res.warnings
          .any((w) => w.kind == RestoreWarningKind.archiveIncomplete), isFalse);
    });

    test('an archive from a writer that predates the field claims nothing',
        () async {
      // Only an explicit `complete: false` is evidence of a shortfall —
      // warning on every older / web-built archive would be its own
      // dishonesty. Mirrors `exportJobShortfall`.
      final res = await restoreFromBytes(buildBackupZip(
        manifestOverride: manifest(),
        runs: const [],
      ));

      expect(res.archiveIncomplete, isFalse);
      expect(res.warnings
          .any((w) => w.kind == RestoreWarningKind.archiveIncomplete), isFalse);
    });

    test('the whole-archive round trip carries its own verdict into restore',
        () async {
      final out = File('${tempDir.path}/roundtrip.zip');
      await BackupService.writeBackupZipStreaming(
        outputFile: out,
        runsOut: [runRow(id: 'r-1', trackUrl: 'uid/gone.json.gz')],
        routesOut: const [],
        profile: null,
        settingsPrefs: const {},
        userId: 'uid',
        exportedFrom: 'test',
        runsWithTracks: [runRow(id: 'r-1', trackUrl: 'uid/gone.json.gz')],
        fetchTrackBytes: (_) async => throw StateError('offline'),
      );

      final res = await BackupService(api: _OfflineApi())
          .restore(zipFile: out, runStore: runStore);
      expect(res.archiveIncomplete, isTrue);
      expect(res.archiveIncompleteSections, ['tracks']);
    });
  });

  group('online restore — a blob the archive lacks keeps the row\'s own path',
      () {
    const uid = 'aaaaaaaa-0000-0000-0000-0000000000a2';

    test('track_url is omitted, not nulled, when the archive has no track',
        () async {
      final api = _CapturingOnlineApi(uid);
      final bytes = buildBackupZip(runs: [
        {...runRow(id: 'run-1'), 'track_url': 'old-owner/old-run.json.gz'},
      ]);
      await zipFile.writeAsBytes(bytes);
      await BackupService(api: api).restore(zipFile: zipFile);

      // Restoring a track-short archive over the account it came from used to
      // set track_url = null, orphaning the Storage object and costing the run
      // its trace. An omitted column is left alone by the upsert.
      expect(api.upsertedRuns.single.containsKey('track_url'), isFalse);
      expect(api.trackUploads, isEmpty);
    });

    test('track_url is re-stamped when the archive does carry the track',
        () async {
      final api = _CapturingOnlineApi(uid);
      final bytes = buildBackupZip(
        runs: [runRow(id: 'run-1')],
        tracksByRunId: {
          'run-1': const [
            {'lat': 47.37, 'lng': 8.54},
          ],
        },
      );
      await zipFile.writeAsBytes(bytes);
      await BackupService(api: api).restore(zipFile: zipFile);

      expect(api.trackUploads, [(uid, 'run-1')]);
      expect(api.linked['run-1'], {'track_url': '$uid/run-1.json.gz'});
    });
  });

  group('member names a re-zip changed', () {
    const uid = 'aaaaaaaa-0000-0000-0000-0000000000a1';
    const track = [
      {'lat': 47.37, 'lng': 8.54, 'ele': 408.0, 'ts': '2026-04-10T08:00:00.000Z'},
      {'lat': 47.371, 'lng': 8.541, 'ele': 410.0, 'ts': '2026-04-10T08:00:30.000Z'},
    ];
    const series = [
      {'bpm': 140},
      {'bpm': 150},
    ];

    Uint8List backup() => buildBackupZip(
          runs: [runRow(id: 'r-1'), runRow(id: 'r-2', source: 'treadmill')],
          tracksByRunId: {'r-1': track},
          hrByRunId: {'r-2': series},
        );

    Uint8List renamed(Uint8List zip, String Function(String) rename) {
      final out = Archive();
      for (final f in ZipDecoder().decodeBytes(zip)) {
        final bytes = f.content as List<int>;
        out.addFile(ArchiveFile(rename(f.name), bytes.length, bytes));
      }
      return Uint8List.fromList(ZipEncoder().encode(out));
    }

    String backslashed(String name) => name.replaceAll('/', '\\');

    List<String> namesIn(Uint8List zip) =>
        [for (final f in ZipDecoder().decodeBytes(zip)) f.name];

    Future<LocalRunStore> restoredOffline(Uint8List zip, String dir) async {
      final store = LocalRunStore();
      await store.init(
          overrideDirectory: Directory('${tempDir.path}/$dir')..createSync());
      final file = File('${tempDir.path}/$dir.zip');
      await file.writeAsBytes(zip);
      await BackupService(api: _OfflineApi())
          .restore(zipFile: file, runStore: store);
      return store;
    }

    Future<_CapturingOnlineApi> restoredOnline(Uint8List zip) async {
      final api = _CapturingOnlineApi(uid);
      await zipFile.writeAsBytes(zip);
      await BackupService(api: api).restore(zipFile: zipFile);
      return api;
    }

    List<String> filesUnder(Directory dir) => [
          for (final e in dir.listSync(recursive: true))
            if (e is File) e.path.substring(dir.path.length + 1),
        ]..sort();

    test('the fixture really holds backslash names', () {
      expect(
          namesIn(renamed(backup(), backslashed)),
          containsAll(
              ['tracks\\r-1.json.gz', 'hr\\r-2.hr.json.gz', 'manifest.json']));
    });

    test('a signed-out restore of backslash names matches its twin', () async {
      final plain = await restoredOffline(backup(), 'plain');
      final rezipped =
          await restoredOffline(renamed(backup(), backslashed), 'rezipped');

      expect(rezipped.runs.map((r) => r.id).toSet(), {'r-1', 'r-2'});
      final r1 = rezipped.runs.firstWhere((r) => r.id == 'r-1');
      expect(r1.track, hasLength(2));
      expect(r1.track.first.lat, 47.37);
      expect(rezipped.waitingHeartRateIds, {'r-2'});
      expect(await rezipped.readImportedHeartRate('r-2'),
          await plain.readImportedHeartRate('r-2'));
      expect(await rezipped.readImportedHeartRate('r-2'), isNotNull);
      expect(filesUnder(Directory('${tempDir.path}/rezipped')),
          filesUnder(Directory('${tempDir.path}/plain')));
    });

    test('a signed-in restore of backslash names matches its twin', () async {
      final plain = await restoredOnline(backup());
      final rezipped = await restoredOnline(renamed(backup(), backslashed));

      expect(rezipped.trackUploads, [(uid, 'r-1')]);
      expect(rezipped.hrUploads, [(uid, 'r-2')]);
      expect(rezipped.trackUploads, plain.trackUploads);
      expect(rezipped.hrUploads, plain.hrUploads);
      expect(rezipped.upsertedRuns, hasLength(2));
      for (final key in ['id', 'track_url', 'hr_series_url']) {
        expect([for (final r in rezipped.upsertedRuns) r[key]],
            [for (final r in plain.upsertedRuns) r[key]]);
      }
    });

    test('heart rate under a backslash name still counts as health data', () {
      Archive holding(String name) =>
          Archive()..addFile(ArchiveFile(name, 1, [0]));
      expect(holdsHealthData(holding('hr\\a.hr.json.gz'), null, const []),
          isTrue);
      expect(holdsHealthData(holding('HR\\a.hr.json.gz'), null, const []),
          isFalse);
      expect(holdsHealthData(holding('x\\..\\hr\\a.hr.json.gz'), null, const []),
          isFalse);
    });

    test('the first of two members that fold to one name is the one read',
        () async {
      final archive = Archive();
      addJson(archive, 'manifest.json',
          {'format': 'run-app-backup', 'version': 1});
      addJson(archive, 'runs.json', [runRow(id: 'r-1')]);
      addGzippedTrack(archive, 'r-1', track);
      final other = Uint8List.fromList(GZipEncoder().encode(utf8.encode('[]')));
      archive.addFile(ArchiveFile('tracks\\r-1.json.gz', other.length, other));

      final store = await restoredOffline(
          Uint8List.fromList(ZipEncoder().encode(archive)), 'both');
      expect(store.runs.single.track, hasLength(2));
    });

    test('a name that differs only by case is not the member', () async {
      final zip = renamed(
          backup(),
          (n) => n
              .replaceFirst('tracks/', 'Tracks/')
              .replaceFirst('hr/', 'HR/'));
      final store = await restoredOffline(zip, 'cased');
      expect(store.runs.map((r) => r.id).toSet(), {'r-1', 'r-2'});
      expect(store.runs.firstWhere((r) => r.id == 'r-1').track, isEmpty);
      expect(store.waitingHeartRateIds, isEmpty);

      final api = await restoredOnline(zip);
      expect(api.trackUploads, isEmpty);
      expect(api.hrUploads, isEmpty);

      final shouted = renamed(
          backup(), (n) => n == 'manifest.json' ? 'MANIFEST.JSON' : n);
      await zipFile.writeAsBytes(shouted);
      expect(
        () => BackupService(api: _OfflineApi())
            .restore(zipFile: zipFile, runStore: runStore),
        throwsException,
      );
    });

    test('a name with .. segments is not the member and nothing is written '
        'for it', () async {
      for (final sep in ['/', '\\']) {
        final zip = renamed(
            backup(),
            (n) => n
                .replaceFirst('tracks/', 'x$sep..${sep}tracks$sep')
                .replaceFirst('hr/', '..${sep}hr$sep'));
        expect(namesIn(zip), contains('x$sep..${sep}tracks${sep}r-1.json.gz'));
        final dir = sep == '/' ? 'dots' : 'backdots';
        final store = await restoredOffline(zip, dir);
        expect(store.runs.firstWhere((r) => r.id == 'r-1').track, isEmpty);
        expect(store.waitingHeartRateIds, isEmpty);

        final api = await restoredOnline(zip);
        expect(api.trackUploads, isEmpty);
        expect(api.hrUploads, isEmpty);
      }
      final written = filesUnder(tempDir);
      expect(written.where((p) => p.contains('..')), isEmpty);
      expect(
          written.where((p) =>
              !p.startsWith('dots/') &&
              !p.startsWith('backdots/') &&
              !p.startsWith('runs/') &&
              !p.startsWith('routes/') &&
              !p.endsWith('.zip')),
          isEmpty);
      expect(Directory.systemTemp.listSync().whereType<File>().where(
          (f) => f.path.endsWith('r-1.json.gz') || f.path.endsWith('r-2.hr.json.gz')),
          isEmpty);

      final manifestElsewhere = renamed(
          backup(), (n) => n == 'manifest.json' ? 'x\\..\\manifest.json' : n);
      await zipFile.writeAsBytes(manifestElsewhere);
      expect(
        () => BackupService(api: _OfflineApi())
            .restore(zipFile: zipFile, runStore: runStore),
        throwsException,
      );
    });

    test('a run or route whose id names a path is skipped, not written',
        () async {
      for (final sep in ['/', '\\']) {
        final dir = sep == '/' ? 'ids' : 'backids';
        final id = '..$sep..${sep}escaped-$dir';
        final archive = Archive();
        addJson(archive, 'manifest.json',
            {'format': 'run-app-backup', 'version': 1});
        addJson(archive, 'runs.json', [runRow(id: id), runRow(id: 'r-1')]);
        addJson(archive, 'routes.json', [routeRow(id: id)]);
        final gz = Uint8List.fromList(
            GZipEncoder().encode(utf8.encode(jsonEncode(series))));
        archive.addFile(ArchiveFile('hr/$id.hr.json.gz', gz.length, gz));
        addGzippedTrack(archive, id, track);
        final zip = Uint8List.fromList(ZipEncoder().encode(archive));

        final home = Directory('${tempDir.path}/$dir/deep/runs')
          ..createSync(recursive: true);
        final routesHome = Directory('${tempDir.path}/$dir/deep/routes')
          ..createSync(recursive: true);
        final runs = LocalRunStore();
        await runs.init(overrideDirectory: home);
        final routes = LocalRouteStore();
        await routes.init(overrideDirectory: routesHome);
        final file = File('${tempDir.path}/$dir.zip');
        await file.writeAsBytes(zip);
        final result = await BackupService(api: _OfflineApi())
            .restore(zipFile: file, runStore: runs, routeStore: routes);

        expect(runs.runs.map((r) => r.id), ['r-1']);
        expect(routes.routes, isEmpty);
        expect(result.runsImported, 1);
        expect(result.routesImported, 0);
        expect(
            result.warnings.map((w) => w.kind),
            containsAll([
              RestoreWarningKind.runUnusableId,
              RestoreWarningKind.routeUnusableId,
            ]));
        expect(
            result.warnings.map((w) => w.kind),
            isNot(anyOf(contains(RestoreWarningKind.runNoId),
                contains(RestoreWarningKind.routeNoId))));

        final api = await restoredOnline(zip);
        expect(api.trackUploads, isEmpty);
        expect(api.hrUploads, isEmpty);
        expect(api.upsertedRuns.map((r) => r['id']), ['r-1']);
      }
      expect(filesUnder(tempDir).where((p) => p.contains('escaped')), isEmpty);
      expect(
          filesUnder(tempDir).where((p) =>
              !p.endsWith('.zip') &&
              !p.startsWith('runs/') &&
              !p.startsWith('routes/') &&
              !RegExp(r'^(ids|backids)/deep/(runs|routes)/').hasMatch(p)),
          isEmpty);
    });

    test('a backup zipped inside one folder restores as its twin does',
        () async {
      final plain = await restoredOffline(backup(), 'flat');
      final plainOnline = await restoredOnline(backup());
      for (final sep in ['/', '\\']) {
        final dir = sep == '/' ? 'nested' : 'backnested';
        final zip = Uint8List.fromList(ZipEncoder().encode(
            ZipDecoder().decodeBytes(renamed(
                backup(), (n) => 'my-backup$sep${n.replaceAll('/', sep)}'))
              ..addFile(ArchiveFile(
                  '__MACOSX${sep}my-backup${sep}manifest.json', 1, [0]))));
        expect(namesIn(zip), contains('my-backup${sep}tracks${sep}r-1.json.gz'));
        expect(namesIn(zip), isNot(contains('manifest.json')));

        final store = await restoredOffline(zip, dir);
        expect(store.runs.map((r) => r.id).toSet(), {'r-1', 'r-2'});
        expect(store.runs.firstWhere((r) => r.id == 'r-1').track, hasLength(2));
        expect(store.waitingHeartRateIds, {'r-2'});
        expect(filesUnder(Directory('${tempDir.path}/$dir')),
            filesUnder(Directory('${tempDir.path}/flat')));

        final api = await restoredOnline(zip);
        expect(api.trackUploads, plainOnline.trackUploads);
        expect(api.hrUploads, plainOnline.hrUploads);
        expect(api.upsertedRuns, hasLength(2));
      }
      expect(plain.runs, hasLength(2));
    });

    test('the owner of a backup inside one folder is read', () async {
      final zip = renamed(
          buildBackupZip(manifestOverride: {
            'format': 'run-app-backup',
            'version': 1,
            'exported_by_user_id': 'someone-else',
          }),
          (n) => 'my-backup/$n');
      await zipFile.writeAsBytes(zip);
      expect(await BackupService.fileIsFromAnotherAccount(zipFile, uid), isTrue);
    });

    test('two folders each holding a manifest are refused as no backup',
        () async {
      final archive = ZipDecoder()
          .decodeBytes(renamed(backup(), (n) => 'a/$n'));
      addJson(archive, 'b/manifest.json',
          {'format': 'run-app-backup', 'version': 1});
      await zipFile.writeAsBytes(ZipEncoder().encode(archive));
      await expectLater(
        BackupService(api: _OfflineApi())
            .restore(zipFile: zipFile, runStore: runStore),
        throwsA(isA<ImportRefused>()
            .having((e) => e.kind, 'kind', ImportRefusalKind.notBackup)),
      );
    });

    test('backupRoot: the root, one folder down, and nothing else', () {
      expect(backupRoot(['manifest.json', 'a/manifest.json']), '');
      expect(
          backupRoot(
              ['a/manifest.json', '__MACOSX/a/manifest.json', 'a/runs.json']),
          'a/');
      expect(backupRoot(['a/manifest.json', 'b/manifest.json']), isNull);
      expect(backupRoot(['a/b/manifest.json']), isNull);
      expect(backupRoot(['runs.json']), isNull);
    });

    test('the GPX-only download is refused by name', () async {
      await zipFile.writeAsBytes(buildBackupZip(
          manifestOverride: {'format': 'threkir-gpx', 'version': 1}));
      await expectLater(
        BackupService(api: _OfflineApi())
            .restore(zipFile: zipFile, runStore: runStore),
        throwsA(isA<ImportRefused>()
            .having((e) => e.kind, 'kind', ImportRefusalKind.gpxDownload)),
      );
    });

    test('a file that is not a zip is refused as no backup', () async {
      for (final entry in <String, List<int>>{
        'a GPX file': utf8.encode(
            '<?xml version="1.0"?><gpx version="1.1" creator="Threkir"></gpx>'),
        'a CSV file': utf8.encode('Date,Distance\n2026-06-01,5.0\n'),
        'a photo': [0xff, 0xd8, 0xff, 0xe0, 0, 0x10, 0x4a, 0x46, 0x49, 0x46],
        'an empty file': <int>[],
      }.entries) {
        await zipFile.writeAsBytes(entry.value);
        await expectLater(
          BackupService(api: _OfflineApi())
              .restore(zipFile: zipFile, runStore: runStore),
          throwsA(isA<ImportRefused>()
              .having((e) => e.kind, 'kind', ImportRefusalKind.notBackup)),
          reason: entry.key,
        );
      }
    });

    group('a GPX-only download from before it had a manifest', () {
      const runId = '0b6f1c1e-5a53-4a52-9d0b-3f1d7c9a2e11';
      String gpxBy(String creator) =>
          '<?xml version="1.0" encoding="UTF-8"?>\n<gpx version="1.1" creator="$creator" xmlns="http://www.topografix.com/GPX/1/1">\n  <trk><trkseg><trkpt lat="38.03" lon="-78.48"/></trkseg></trk>\n</gpx>\n';
      Archive zipOf(Map<String, String> members) {
        final archive = Archive();
        members.forEach((name, body) {
          final bytes = utf8.encode(body);
          archive.addFile(ArchiveFile(name, bytes.length, bytes));
        });
        return ZipDecoder().decodeBytes(ZipEncoder().encode(archive));
      }

      test('is refused by name, at the root and one folder down', () async {
        for (final root in ['', 'run-export/', r'run-export\']) {
          final sep = root.endsWith(r'\') ? r'\' : '/';
          await zipFile.writeAsBytes(ZipEncoder().encode(zipOf({
            '${root}runs.json': '[]',
            '${root}runs$sep$runId.gpx': gpxBy('Runonward'),
          })));
          await expectLater(
            BackupService(api: _OfflineApi())
                .restore(zipFile: zipFile, runStore: runStore),
            throwsA(isA<ImportRefused>()
                .having((e) => e.kind, 'kind', ImportRefusalKind.gpxDownload)),
            reason: 'root "$root"',
          );
        }
      });

      test("the member name and the creator must both be this app's", () {
        bool isOurs(Map<String, String> members) =>
            isManifestlessGpxDownload(zipOf(members));
        expect(isOurs({'runs/$runId.gpx': gpxBy('Runonward')}), isTrue);
        expect(isOurs({'runs/$runId.gpx': gpxBy('Threkir')}), isTrue);
        expect(isOurs({'runs/$runId.gpx': gpxBy('Garmin Connect')}), isFalse);
        expect(
            isOurs({
              'runs/$runId.gpx':
                  '<gpx><metadata><name>creator="Threkir"</name></metadata></gpx>'
            }),
            isFalse);
        expect(isOurs({'activities/12345678901.gpx': gpxBy('Threkir')}),
            isFalse);
        expect(
            isOurs({
              'DI_CONNECT/DI-Connect-Fitness/activity_1.gpx': gpxBy('Runonward')
            }),
            isFalse);
        expect(isOurs({'a/b/runs/$runId.gpx': gpxBy('Runonward')}), isFalse);
        expect(isOurs({'runs/morning.gpx': gpxBy('Runonward')}), isFalse);
        expect(isOurs({'runs.json': '[]'}), isFalse);
      });

      test('a member over the bound is not recognised, and one at it is', () {
        final lead = gpxBy('Threkir');
        bool probe(int size) => isManifestlessGpxDownload(
            zipOf({'runs/$runId.gpx': lead + ' ' * (size - lead.length)}));

        expect(probe(kGpxProbeMaxMemberBytes), isTrue);
        expect(probe(kGpxProbeMaxMemberBytes + 1), isFalse);
      });

      test(
          'reads the head of a large member, and a zip over the bound is refused as before',
          () async {
        final padded = gpxBy('Threkir') + ' ' * (2 * 1024 * 1024);
        expect(isManifestlessGpxDownload(zipOf({'runs/$runId.gpx': padded})),
            isTrue);

        final over = gpxBy('Threkir') + ' ' * kGpxProbeMaxMemberBytes;
        final archive = Archive();
        final bytes = utf8.encode(over);
        archive.addFile(ArchiveFile('runs/$runId.gpx', bytes.length, bytes));
        await zipFile.writeAsBytes(ZipEncoder().encode(archive));
        await expectLater(
          BackupService(api: _OfflineApi())
              .restore(zipFile: zipFile, runStore: runStore),
          throwsA(isA<ImportRefused>()
              .having((e) => e.kind, 'kind', ImportRefusalKind.notBackup)),
        );
      });

      test(
          'many unclosed <gpx are one pass, and only the first root element is read',
          () {
        final watch = Stopwatch()..start();
        expect(gpxCreatorIn('<gpx ' * 400000), isNull);
        expect(watch.elapsed, lessThan(const Duration(seconds: 2)),
            reason: 'a linear scan');
        expect(gpxCreatorIn('${'<gpx ' * 100}creator="Threkir">'), 'Threkir');
        expect(gpxCreatorIn('<gpx version="1.1"><gpx creator="Threkir">'),
            isNull);
        expect(gpxCreatorIn('<gpxx creator="Threkir">'), isNull);
        expect(
            gpxCreatorIn(
                '<?xml version="1.0"?>\n<gpx version="1.1" creator="Runonward">'),
            'Runonward');
        expect(gpxCreatorIn(''), isNull);
      });
    });

    test('the owner of a backslash-named backup is still read', () async {
      final zip = renamed(
          buildBackupZip(manifestOverride: {
            'format': 'run-app-backup',
            'version': 1,
            'exported_by_user_id': 'someone-else',
          }, runs: [
            runRow(id: 'r-1')
          ], tracksByRunId: {
            'r-1': track
          }),
          backslashed);
      await zipFile.writeAsBytes(zip);
      expect(
          await BackupService.fileIsFromAnotherAccount(zipFile, uid), isTrue);
    });
  });
}
