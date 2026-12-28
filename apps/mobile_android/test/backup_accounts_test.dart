import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:api_client/api_client.dart';
import 'package:archive/archive.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/backup.dart';
import '../lib/csv_run_importer.dart';
import '../lib/imported_run_id.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/restore_warning.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_run_store.dart';
import 'supabase_test_init.dart';

/// A whole backup through the real writer and restore, into a stand-in
/// database that keeps the rules the real one does: a row id belongs to one
/// account, a run's route has to exist, and an `external_id` is used once per
/// account. Web twin: `apps/web/src/lib/backup/restore_accounts.test.ts`.
const _alice = '00000000-0000-4000-8000-00000000000a';
const _ben = '00000000-0000-4000-8000-00000000000b';
const _route = '33333333-3333-4333-8333-000000000001';
const _workout = '44444444-4444-4444-8444-000000000001';
const _food = '66666666-6666-4666-8666-000000000001';
String _run(int n) => '22222222-2222-4222-8222-00000000000$n';

typedef _Row = Map<String, dynamic>;

class _Database {
  final trash = <String>{};
  final trashedExternalIds = <String>{};
  bool trashUnread = false;

  /// The start and distance of those in [trash] the list gives one for.
  final deleted = <String, cm.DeletedRun>{};
  final goneOnStrava = <String>{};
  bool goneUnread = false;
  final runs = <String, _Row>{};
  final routes = <String, _Row>{};
  final gym = <String, _Row>{};
  final sets = <String, _Row>{};
  final food = <String, _Row>{};
  final files = <String>{};

  void put(Map<String, _Row> table, _Row row, String uid) {
    final held = table[row['id']];
    if (held != null && held['user_id'] != uid) {
      throw const PostgrestException(message: 'row-level security', code: '42501');
    }
    table[row['id'] as String] = {...?held, ...row};
  }

  /// No restore sends a file no run names, not even for a moment: it could be
  /// cut off there (decisions § 3403).
  void sentFor(String runId) =>
      expect(runs.keys, contains(runId), reason: 'a file before its run');

  List<_Row> owned(Map<String, _Row> table, String uid) =>
      [for (final r in table.values) if (r['user_id'] == uid) r];
}

class _Account extends ApiClient {
  _Account(this.db, this.uid, {this.consented = true, this.unread = false});
  final _Database db;
  final String uid;
  final bool consented;
  final bool unread;

  Set<String> _ids(Map<String, _Row> t) =>
      {for (final r in db.owned(t, uid)) r['id'] as String};

  @override
  String? get userId => uid;
  @override
  Future<bool> fetchHealthDataConsented() async =>
      unread ? throw const SocketException('offline') : consented;
  @override
  Future<OwnedRows> fetchOwnedRows() async => OwnedRows(
        runIds: _ids(db.runs),
        runIdByExternalId: {
          for (final r in db.owned(db.runs, uid))
            if (r['external_id'] is String)
              r['external_id'] as String: r['id'] as String,
        },
        runEfforts: [
          for (final r in db.owned(db.runs, uid))
            if (r['started_at'] case final String at)
              (
                startedAt: DateTime.parse(at),
                distanceMetres: (r['distance_m'] as num).toDouble(),
                duration:
                    Duration(seconds: (r['duration_s'] as num? ?? 0).toInt()),
              ),
        ],
        filledByRunId: {
          for (final r in db.owned(db.runs, uid))
            r['id'] as String: {
              for (final key in kRunFillColumns)
                if (r[key] != null) key,
            },
        },
        restoredAtByRunId: {
          for (final r in db.owned(db.runs, uid))
            if (r['metadata'] case {'restored_at': final String at})
              r['id'] as String: at,
        },
        routeIds: _ids(db.routes),
        gymWorkoutIds: _ids(db.gym),
        foodIds: _ids(db.food),
      );
  @override
  Future<void> uploadTrackBytes(
          {required String userId,
          required String runId,
          required Uint8List gzippedBytes}) async {
    db.sentFor(runId);
    db.files.add('$userId/$runId.json.gz');
  }

  @override
  Future<void> uploadHrSeriesBytes(
          {required String userId,
          required String runId,
          required Uint8List gzippedBytes}) async {
    db.sentFor(runId);
    db.files.add('$userId/$runId.hr.json.gz');
  }

  @override
  Future<void> upsertRouteRowRaw(_Row row) async => db.put(db.routes, row, uid);
  @override
  Future<bool> upsertRunRowRaw(_Row row) async {
    final route = row['route_id'];
    if (route != null && !db.routes.containsKey(route)) {
      throw const PostgrestException(
          message: 'violates "runs_route_id_fkey"', code: '23503');
    }
    if (db.trash.contains(row['id']) ||
        db.trashedExternalIds.contains(row['external_id'])) {
      return false;
    }
    db.put(db.runs, row, uid);
    return true;
  }

  @override
  Future<Set<String>?> fillRunRow(String id, Map<String, String> fill) async {
    if (db.runs[id]?['user_id'] != uid) return null;
    db.runs[id]!.addAll(fill);
    return fill.keys.toSet();
  }

  @override
  Future<Map<String, cm.DeletedRun>> trashedRuns() async =>
      db.trashUnread
          ? throw const SocketException('offline')
          : {
              for (final id in db.trash)
                id: db.deleted[id] ??
                    (startedAt: null, distanceMetres: null, duration: null),
            };

  @override
  Future<Set<String>> goneOnStravaRunIds(Iterable<String> ids) async =>
      db.goneUnread
          ? throw const SocketException('offline')
          : ids.toSet().intersection(db.goneOnStrava);

  @override
  Future<void> upsertGymWorkoutRowRaw(_Row row) async =>
      db.put(db.gym, row, uid);
  @override
  Future<void> upsertGymSetRowsRaw(List<_Row> rows) async {
    for (final r in rows) {
      db.sets[r['id'] as String] = r;
    }
  }

  @override
  Future<void> upsertFoodLogRowsRaw(List<_Row> rows) async {
    for (final r in rows) {
      db.put(db.food, r, uid);
    }
  }
}

void main() {
  late Directory dir;
  late File zip;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await initializeTestSupabase();
  });
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('backup_accounts_');
    zip = File('${dir.path}/backup.zip');
    _Row run(int n, [_Row over = const {}]) => {
          'id': _run(n),
          'started_at': '2026-06-0${n}T06:00:00Z',
          'duration_s': 600,
          'distance_m': 1000,
          'source': 'app',
          'activity_type': 'run',
          'metadata': <String, dynamic>{},
          ...over,
        };
    final runs = [
      run(1, {'route_id': _route, 'track_url': '$_alice/${_run(1)}.json.gz'}),
      run(2, {'hr_series_url': '$_alice/${_run(2)}.hr.json.gz'}),
      run(3, {'external_id': 'strava:3', 'source': 'strava'}),
    ];
    final written = await BackupService.writeBackupZipStreaming(
      outputFile: zip,
      runsOut: runs,
      routesOut: [
        {
          'id': _route,
          'name': 'Loop',
          'slug': 'loop',
          'distance_m': 1000,
          'waypoints': [
            {'lat': 1, 'lng': 1},
            {'lat': 1, 'lng': 1.01},
          ],
        },
      ],
      profile: null,
      settingsPrefs: const {},
      userId: _alice,
      exportedFrom: 'mobile_android',
      runsWithTracks: [runs[0]],
      runsWithHrSeries: [runs[1]],
      gymWorkoutsOut: [
        {'id': _workout, 'title': 'Legs', 'started_at': '2026-06-01T06:00:00Z', 'set_count': 2},
      ],
      gymSetsOut: [
        {'id': 's2', 'workout_id': _workout, 'set_index': 1, 'exercise_name': 'Squat', 'weight_kg': 105},
        {'id': 's1', 'workout_id': _workout, 'set_index': 0, 'exercise_name': 'Squat', 'weight_kg': 100},
      ],
      foodLogOut: [
        {'id': _food, 'item_name': 'Oats', 'started_at': '2026-06-01T06:00:00Z'},
      ],
      fetchTrackBytes: (_) async => Uint8List.fromList(gzip.encode(utf8.encode('[]'))),
    );
    expect(written.complete, isTrue);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<RestoreResult> into(_Database db, String uid,
          {bool consented = true, bool unread = false}) =>
      BackupService(
              api: _Account(db, uid, consented: consented, unread: unread))
          .restore(zipFile: zip);

  test('into an empty account everything lands, runs on saved routes included',
      () async {
    final db = _Database();
    final res = await into(db, _alice);
    expect(res.warnings, isEmpty);
    expect(res.copied, isFalse);
    expect(res.runsImported, 3);
    expect(db.runs[_run(1)]!['route_id'], _route);
    expect(db.runs[_run(2)]!['hr_series_url'], '$_alice/${_run(2)}.hr.json.gz');
    expect(db.files, contains('$_alice/${_run(2)}.hr.json.gz'));
    expect(res.gymWorkoutsImported, 1);
    expect(res.foodLogImported, 1);
    expect(db.sets.values.map((s) => s['weight_kg']), [100, 105]);
  });

  test('into another account while the first still exists, the rows land as copies',
      () async {
    final db = _Database();
    await into(db, _alice);
    final res = await into(db, _ben);
    expect(res.warnings, isEmpty);
    expect(res.copied, isTrue);
    expect(res.runsImported, 3);
    final route = db.owned(db.routes, _ben).single;
    expect(route['id'], isNot(_route));
    expect(route.containsKey('slug'), isFalse);
    final copy = db.runs[restoredCopyId(_ben, _run(1))]!;
    expect(copy['route_id'], route['id']);
    expect(copy['track_url'], '$_ben/${copy['id']}.json.gz');
    expect(db.owned(db.gym, _ben), hasLength(1));
    expect(db.owned(db.food, _ben), hasLength(1));
    expect(db.runs[_run(1)]!['user_id'], _alice);
  });

  test('a run a CSV brought back first takes its map from the backup', () async {
    for (final uid in [_alice, _ben]) {
      final db = _Database();
      final copy = CsvRunImporter.parse(
              'id,started_at,distance_m,duration_s\n'
              '${_run(1)},2026-06-01T06:00:00Z,1000,600\n',
              userId: uid)
          .runs
          .single;
      db.runs[copy.id] =
          cm.runRowFromRun(copy, userId: uid).toJson()..remove('route_id');
      final res = await into(db, uid);
      expect(res.warnings, isEmpty);
      expect(res.runsImported, 3);
      expect(db.owned(db.runs, uid), hasLength(3));
      expect(db.runs[copy.id]!['track_url'], '$uid/${copy.id}.json.gz');
    }
  });

  test('a copy edited since keeps every edit and only gains what it lacks',
      () async {
    for (final uid in [_alice, _ben]) {
      final db = _Database();
      final copy = restoredCopyId(uid, _run(1));
      final edited = <String, dynamic>{
        'id': copy,
        'user_id': uid,
        'external_id': 'csv:2026-06-01T06:00:00Z-1000-600',
        'started_at': '2026-06-01T06:00:00Z',
        'distance_m': 1200,
        'duration_s': 700,
        'activity_type': 'walk',
        'is_dnf': true,
        'is_public': false,
        'metadata': {'title': 'My own title', 'notes': 'Windy'},
      };
      db.runs[copy] = {...edited};
      final first = await into(db, uid);
      expect(first.runsImported, 3);
      expect(first.runsAlreadyHere, 0);
      final after = {...db.runs[copy]!};
      expect(after.remove('track_url'), '$uid/$copy.json.gz');
      expect(db.routes, contains(after.remove('route_id')));
      expect(after, edited);

      final before = {...db.runs[copy]!};
      final again = await into(db, uid);
      expect(db.runs[copy], before);
      expect(again.runsAlreadyHere, uid == _ben ? 3 : 1);
      expect(again.warnings, isEmpty);
    }
  });

  test('a copy with a map and a heart-rate file keeps its own', () async {
    final db = _Database();
    for (final n in [1, 2]) {
      final copy = restoredCopyId(_alice, _run(n));
      db.runs[copy] = {
        'id': copy,
        'user_id': _alice,
        'started_at': '2026-06-0${n}T06:00:00Z',
        'distance_m': 1000,
        'track_url': '$_alice/$copy.json.gz',
        'hr_series_url': '$_alice/$copy.hr.json.gz',
        'route_id': 'my-route',
      };
    }
    final before = {for (final e in db.runs.entries) e.key: {...e.value}};
    final res = await into(db, _alice);
    for (final e in before.entries) {
      expect(db.runs[e.key], e.value);
    }
    expect(db.files, isEmpty);
    expect(res.runsAlreadyHere, 2);
    expect(res.tracksUploaded, 0);
  });

  test('a copy in Recently deleted is left there, not added under the first id',
      () async {
    for (final uid in [_alice, _ben]) {
      final db = _Database()..trash.add(restoredCopyId(uid, _run(1)));
      final res = await into(db, uid);
      expect(res.runsInTrash, 1);
      expect(res.runsImported, 2);
      expect(db.owned(db.runs, uid), hasLength(2));
      expect(db.files.where((f) => f.endsWith('.json.gz') && !f.contains('.hr.')),
          isEmpty);
    }
  });

  test('a CSV read signed out, taken up by the account, then its backup is one '
      'run with its map', () async {
    final db = _Database();
    final store = LocalRunStore();
    await store.init(
        overrideDirectory: Directory('${dir.path}/runs')..createSync());
    await store.save(CsvRunImporter.parse('id,started_at,distance_m,duration_s\n'
            '${_run(1)},2026-06-01T06:00:00Z,1000,600\n')
        .runs
        .single);
    await store.adoptImports(_alice);
    final run = store.unsyncedRuns.single;
    db.runs[run.id] = cm.runRowFromRun(run, userId: _alice).toJson()
      ..remove('route_id')
      ..remove('track_url');
    final res = await into(db, _alice);
    expect(res.warnings, isEmpty);
    expect(db.owned(db.runs, _alice), hasLength(3));
    expect(db.runs[run.id]!['track_url'], '$_alice/${run.id}.json.gz');
  });

  test('restoring the same file twice adds nothing the second time', () async {
    final db = _Database();
    for (final uid in [_alice, _alice, _ben, _ben]) {
      await into(db, uid);
    }
    expect(db.runs, hasLength(6));
    expect(db.routes, hasLength(2));
    expect(db.gym, hasLength(2));
    expect(db.sets, hasLength(4));
    expect(db.food, hasLength(2));
  });

  test('a run the account already imported itself is skipped, not refused',
      () async {
    final db = _Database();
    db.runs['mine'] = {'id': 'mine', 'user_id': _ben, 'external_id': 'strava:3'};
    final res = await into(db, _ben);
    expect(res.runsAlreadyHere, 1);
    expect(res.runsImported, 2);
    expect(res.warnings, isEmpty);
  });

  test('a run in Recently deleted is counted apart, and none of its files go up',
      () async {
    final db = _Database()..trash.add(_run(1));
    final res = await into(db, _alice);
    expect(res.runsInTrash, 1);
    expect(res.runsImported, 2);
    expect(res.warnings, isEmpty);
    expect(db.runs.keys, isNot(contains(_run(1))));
    expect(db.files.where((f) => f.contains(_run(1))), isEmpty);
    final l10n = lookupAppLocalizations(const Locale('en'));
    final notes = restoreResultNotes(l10n, res);
    expect(notes, contains(l10n.recentlyDeletedRunsNotAdded(1)));
    expect(notes, isNot(contains(l10n.importStatusAlreadyHere(1))));
  });

  test('a run deleted on Strava is counted on its own line, before Recently '
      'deleted, and nothing of it is sent', () async {
    final db = _Database()
      ..goneOnStrava.add(_run(3))
      ..trash.add(_run(3));
    final res = await into(db, _alice);
    expect((res.runsGoneOnStrava, res.runsInTrash, res.runsImported), (1, 0, 2));
    expect(res.warnings, isEmpty);
    expect(db.files.where((f) => f.contains(_run(3))), isEmpty);
    final l10n = lookupAppLocalizations(const Locale('en'));
    final notes = restoreResultNotes(l10n, res);
    expect(notes, contains(l10n.restoreGoneOnStrava(1)));
    expect(notes, isNot(contains(l10n.recentlyDeletedRunsNotAdded(1))));
  });

  test('when that cannot be read the rest is restored, and the account still '
      'skips the run', () async {
    final db = _Database()
      ..goneUnread = true
      ..trashedExternalIds.add('strava:3');
    final res = await into(db, _alice);
    expect((res.runsGoneOnStrava, res.runsInTrash, res.runsImported), (0, 1, 2));
  });

  test('a second copy of a deleted run is left out by its start and distance',
      () async {
    for (final (metres, inTrash) in [(1040.0, 1), (1060.0, 0)]) {
      final db = _Database()
        ..trash.add('another-id')
        ..deleted['another-id'] = (
          startedAt: DateTime.utc(2026, 6, 1, 6, 2),
          distanceMetres: metres,
          duration: null,
        );
      final res = await into(db, _alice);
      expect(res.runsInTrash, inTrash);
      expect(res.runsImported, 3 - inTrash);
    }
  });

  test('a lap that began after a deleted one had ended comes back', () async {
    for (final (seconds, inTrash) in [(60, 0), (91, 1), (0, 1)]) {
      final db = _Database()
        ..trash.add('another-id')
        ..deleted['another-id'] = (
          startedAt: DateTime.utc(2026, 6, 1, 5, 58, 30),
          distanceMetres: 1000,
          duration: Duration(seconds: seconds),
        );
      final res = await into(db, _alice);
      expect(res.runsInTrash, inTrash, reason: '$seconds s');
      expect(res.runsImported, 3 - inTrash, reason: '$seconds s');
    }
  });

  test('one the account skips is never called restored', () async {
    final db = _Database()
      ..trashedExternalIds.add('strava:3');
    final res = await into(db, _alice);
    expect(res.runsInTrash, 1);
    expect(res.runsImported, 2);
    expect(db.files.where((f) => f.contains(_run(3))), isEmpty,
        reason: 'nothing names a file sent for a run that was not saved');
  });

  test('when Recently deleted cannot be read, nothing is restored', () async {
    final db = _Database()
      ..trashUnread = true
      ..trash.add(restoredCopyId(_alice, _run(1)));
    await expectLater(into(db, _alice), throwsA(isA<SocketException>()));
    expect(db.runs, isEmpty);
    expect(db.routes, isEmpty);
    expect(db.files, isEmpty);
  });

  test('a route only another account holds is never linked', () async {
    final db = _Database();
    await into(db, _alice);
    final archive = ZipDecoder().decodeBytes(zip.readAsBytesSync());
    final without = Archive();
    for (final f in archive.files.where((f) => f.name != 'routes.json')) {
      without.addFile(ArchiveFile(f.name, f.size, f.content));
    }
    zip.writeAsBytesSync(ZipEncoder().encode(without));

    final copy = restoredCopyId(_ben, _run(1));
    for (final held in [true, false]) {
      db.runs.remove(copy);
      if (held) {
        db.runs[copy] = {
          'id': copy,
          'user_id': _ben,
          'started_at': '2026-06-01T06:00:00Z',
          'distance_m': 1000,
        };
      }
      final res = await into(db, _ben);
      expect(res.warnings, isEmpty);
      expect(db.runs[copy]!['track_url'], isNotNull);
      expect(db.runs[copy]!['route_id'], isNull);
    }

    final mine = restoredCopyId(_ben, _route);
    db.routes[mine] = {'id': mine, 'user_id': _ben};
    await into(db, _ben);
    expect(db.runs[copy]!['route_id'], mine);
  });

  test('a run the account did not hold is marked as brought back, one it holds '
      'is not', () async {
    final db = _Database();
    await into(db, _alice);
    Object? stamp(int n) => (db.runs[_run(n)]!['metadata'] as Map)['restored_at'];
    expect(DateTime.parse(stamp(1)! as String).isUtc, isTrue);
    expect(stamp(3), stamp(1));

    db.runs[_run(1)]!['metadata'] = <String, dynamic>{};
    await into(db, _alice);
    expect(stamp(1), isNull);
  });

  test('restoring the same file again keeps the stamp of the first time',
      () async {
    final db = _Database();
    await into(db, _alice);
    List<Object?> stamps() => [
          for (final n in [1, 2, 3])
            (db.runs[_run(n)]!['metadata'] as Map)['restored_at'],
        ];
    final first = stamps();
    expect(first, everyElement(isA<String>()));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await into(db, _alice);
    expect(stamps(), first);
  });

  test('a run the account has from another source is skipped, with its files',
      () async {
    final db = _Database();
    db.runs['watch'] = {
      'id': 'watch',
      'user_id': _alice,
      'started_at': '2026-06-01T06:01:00Z',
      'distance_m': 1020,
    };
    final res = await into(db, _alice);
    expect(res.runsAlreadyHere, 1);
    expect(res.runsImported, 2);
    expect(db.runs.keys, isNot(contains(_run(1))));
    expect(db.files, isNot(contains('$_alice/${_run(1)}.json.gz')));
  });

  test('a lap that began after one the account holds had ended comes back',
      () async {
    for (final (seconds, already) in [(60, 0), (91, 1)]) {
      final db = _Database();
      db.runs['lap'] = {
        'id': 'lap',
        'user_id': _alice,
        'started_at': '2026-06-01T05:58:30Z',
        'distance_m': 1000,
        'duration_s': seconds,
      };
      final res = await into(db, _alice);
      expect(res.runsAlreadyHere, already, reason: '$seconds s');
      expect(res.runsImported, 3 - already, reason: '$seconds s');
    }
  });

  test('a run or route the account holds keeps who can see it now, and one it '
      'does not takes the file\'s', () async {
    const open = {
      'is_public': true,
      'followers_only': true,
      'safety_audience': 'public',
    };
    const hidden = {
      'is_public': false,
      'followers_only': false,
      'safety_audience': 'only_me',
    };
    final archive = Archive();
    void add(String name, Object json) {
      final bytes = utf8.encode(jsonEncode(json));
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    add('manifest.json', {
      'format': 'run-app-backup',
      'version': 1,
      'exported_by_user_id': _alice,
    });
    add('runs.json', [
      for (final n in [1, 2])
        {
          'id': _run(n),
          'started_at': '2026-06-0${n}T06:00:00Z',
          'duration_s': 600,
          'distance_m': 1000,
          'source': 'app',
          'metadata': {'title': 'Archived'},
          ...open,
        },
    ]);
    add('routes.json', [
      for (final id in [_route, '${_route}2'])
        {
          'id': id,
          'name': 'Archived',
          'waypoints': <Object>[],
          'is_public': true,
          'followers_only': true,
        },
    ]);
    zip.writeAsBytesSync(ZipEncoder().encode(archive));

    final db = _Database();
    db.runs[_run(1)] = {'id': _run(1), 'user_id': _alice, ...hidden};
    db.routes[_route] = {
      'id': _route,
      'user_id': _alice,
      'is_public': false,
      'followers_only': false,
    };
    final res = await into(db, _alice);
    expect(res.warnings, isEmpty);
    _Row audience(_Row row) => {for (final k in open.keys) k: row[k]};
    expect(audience(db.runs[_run(1)]!), hidden);
    expect((db.runs[_run(1)]!['metadata'] as Map)['title'], 'Archived');
    expect(audience(db.runs[_run(2)]!), open);
    expect(db.routes[_route]!['is_public'], isFalse);
    expect(db.routes[_route]!['followers_only'], isFalse);
    expect(db.routes[_route]!['name'], 'Archived');
    expect(db.routes['${_route}2']!['is_public'], isTrue);
    expect(db.routes['${_route}2']!['followers_only'], isTrue);
  });

  test('before signing in, a run is marked as brought back and one the phone '
      'has from another source is skipped', () async {
    final runs = LocalRunStore();
    await runs.init(overrideDirectory: Directory('${dir.path}/r')..createSync());
    await runs.save(cm.Run(
      id: 'watch',
      startedAt: DateTime.utc(2026, 6, 1, 6, 1),
      duration: const Duration(minutes: 10),
      distanceMetres: 1020,
      track: const [],
      source: cm.RunSource.watch,
    ));
    final res = await BackupService().restore(zipFile: zip, runStore: runs);
    expect(res.runsAlreadyHere, 1);
    expect(res.runsImported, 2);
    expect(runs.hasRun(_run(1)), isFalse);
    final back = (await runs.runById(_run(2)))!;
    expect(cm.runIsImport(back), isTrue);
    expect(back.metadata, contains('restored_at'));
  });

  test('without health-data consent the heart-rate file and food log stay out',
      () async {
    final db = _Database();
    final res = await into(db, _alice, consented: false);
    expect(res.runsImported, 3);
    expect(db.runs[_run(2)]!.containsKey('hr_series_url'), isFalse);
    expect(res.foodLogImported, 0);
    expect(res.gymWorkoutsImported, 1);
    expect(res.warnings.map((w) => w.kind),
        [RestoreWarningKind.healthDataNoConsent]);
  });

  test('consent that cannot be read says so, and the same file restored again '
      'brings the heart rate back', () async {
    final db = _Database();
    final res = await into(db, _alice, unread: true);
    expect(res.runsImported, 3);
    expect(res.foodLogImported, 0);
    expect(db.runs[_run(2)]!.containsKey('hr_series_url'), isFalse);
    expect(res.warnings.map((w) => w.kind),
        [RestoreWarningKind.healthDataUnchecked]);

    final again = await into(db, _alice);
    expect(again.warnings, isEmpty);
    expect(again.foodLogImported, 1);
    expect(db.runs[_run(2)]!['hr_series_url'], '$_alice/${_run(2)}.hr.json.gz');
    expect(db.files, contains('$_alice/${_run(2)}.hr.json.gz'));
  });

  test('only an archive with health data in it is short of any', () {
    Archive holding(String name) =>
        Archive()..addFile(ArchiveFile(name, 1, [0]));
    final none = holding('tracks/a.json.gz');
    expect(holdsHealthData(none, null, const []), isFalse);
    expect(
        holdsHealthData(none, {
          'profile': {'height_cm': null, 'display_name': 'Al'},
          'settings_prefs': {'preferred_unit': 'km'},
        }, const []),
        isFalse);
    expect(holdsHealthData(holding('hr/a.hr.json.gz'), null, const []), isTrue);
    expect(holdsHealthData(none, null, const [<String, dynamic>{}]), isTrue);
    expect(
        holdsHealthData(none, {
          'profile': {'height_cm': 180},
        }, const []),
        isTrue);
    expect(
        holdsHealthData(none, {
          'settings_prefs': {'body_weight_kg': 70},
        }, const []),
        isTrue);
  });

  test('a gym or food row whose id names a path is not sent', () async {
    final crafted = File('${dir.path}/crafted.zip');
    Map<String, dynamic> row(String id) =>
        {'id': id, 'started_at': '2026-06-01T06:00:00Z'};
    await BackupService.writeBackupZipStreaming(
      outputFile: crafted,
      runsOut: const [],
      routesOut: const [],
      profile: null,
      settingsPrefs: const {},
      userId: _alice,
      exportedFrom: 'test',
      runsWithTracks: const [],
      gymWorkoutsOut: [row(_workout), row('../runs/r1')],
      foodLogOut: [row(_food), row('../runs/r1')],
      fetchTrackBytes: (_) async => Uint8List(0),
    );
    final db = _Database();
    final res = await BackupService(api: _Account(db, _alice))
        .restore(zipFile: crafted);
    expect(db.gym.keys, [_workout]);
    expect(db.food.keys, [_food]);
    expect([for (final w in res.warnings) (w.kind, w.index)], [
      (RestoreWarningKind.gymUnusableId, 1),
      (RestoreWarningKind.foodUnusableId, 1),
    ]);
  });

  test('before signing in, gym and food wait in the phone\'s own stores',
      () async {
    final runs = LocalRunStore();
    final gym = LocalGymStore();
    final food = LocalFoodStore();
    await runs.init(overrideDirectory: Directory('${dir.path}/r')..createSync());
    await gym.init(overrideDirectory: Directory('${dir.path}/g')..createSync());
    await food.init(overrideDirectory: Directory('${dir.path}/f')..createSync());
    final res = await BackupService().restore(
        zipFile: zip, runStore: runs, gymStore: gym, foodStore: food);
    expect(res.gymWorkoutsImported, 1);
    expect(gym.workouts.single.sets.map((s) => s['weight_kg']), [100, 105]);
    expect(food.rows.single['item_name'], 'Oats');
  });

  test('the screen can tell whose backup it is before asking', () async {
    expect(await BackupService.fileIsFromAnotherAccount(zip, _alice), isFalse);
    expect(await BackupService.fileIsFromAnotherAccount(zip, _ben), isTrue);
    final junk = File('${dir.path}/junk.zip')..writeAsStringSync('no');
    expect(await BackupService.fileIsFromAnotherAccount(junk, _ben), isFalse);
  });

  test('a copy id is the same on every device', () {
    expect(restoredCopyId(_ben, _run(1)), 'e313d526-1856-5c35-9acf-d6c21e100255');
  });

  test('a refusal naming a dead link gives up that link alone', () {
    PostgrestException e(String message, [String code = '23503']) =>
        PostgrestException(message: message, code: code);
    expect(ApiClient.deadRunLink(e('violates "runs_route_id_fkey"')), 'route_id');
    expect(ApiClient.deadRunLink(e('violates "runs_race_listing_id_fkey"')),
        'race_listing_id');
    expect(ApiClient.deadRunLink(e('violates "runs_user_id_fkey"')), isNull);
    expect(ApiClient.deadRunLink(e('runs_route_id_fkey', '42501')), isNull);
  });

  test('a run the server refused is in the full backup', () async {
    final store = LocalRunStore();
    await store.init(overrideDirectory: Directory('${dir.path}/s')..createSync());
    final big = cm.Run(
      id: _run(9),
      startedAt: DateTime.utc(2026),
      duration: const Duration(hours: 20),
      distanceMetres: 160000,
      track: const [],
      source: cm.RunSource.app,
      metadata: const {'activity_type': 'run'},
    );
    await store.save(big);
    await store.markBlocked({big.id: cm.RunPushBlockReason.trackTooLarge});
    expect(store.unsyncedRuns, isEmpty);
    expect((await BackupService.runsOnlyHere(store)).map((r) => r.id), [big.id]);
  });
}
