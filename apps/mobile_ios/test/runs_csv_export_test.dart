import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/local_run_store.dart';
import '../lib/runs_csv_export.dart';
import 'supabase_test_init.dart';

class _Api extends ApiClient {
  _Api(this.uid, this.rows);
  final String? uid;
  final List<Map<String, dynamic>>? rows;
  @override
  String? get userId => uid;
  @override
  Future<List<Map<String, dynamic>>> fetchRunRowsRaw() async =>
      rows ?? (throw const SocketException('offline'));
}

Run _run(int n) => Run(
      id: '22222222-2222-4222-8222-${n.toString().padLeft(12, '0')}',
      startedAt: DateTime.utc(2024).add(Duration(days: n)),
      duration: const Duration(minutes: 25),
      distanceMetres: 5000,
      track: const [],
      source: RunSource.strava,
      metadata: const {'activity_type': 'run'},
    );

void main() {
  late Directory dir;
  late LocalRunStore store;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await initializeTestSupabase();
  });
  setUp(() => dir = Directory.systemTemp.createTempSync('runs_csv_export_'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> hold(List<Run> runs) async {
    store = LocalRunStore();
    await store.init(overrideDirectory: dir);
    final kept = [for (final r in runs) await store.save(r)];
    await store.markManySynced(kept);
    store = LocalRunStore();
    await store.init(overrideDirectory: dir);
  }

  List<Map<String, dynamic>> serverRows(Iterable<Run> runs) =>
      [for (final r in runs) runRowFromRun(r, userId: 'u1').toJson()];

  test('holds every run, not the newest 200 the phone keeps open', () async {
    final runs = [for (var i = 0; i < 260; i++) _run(i)];
    await hold(runs);
    expect(store.runs, hasLength(LocalRunStore.kResidentWindow));

    final signedIn =
        await runRowsForCsv(api: _Api('u1', serverRows(runs)), store: store);
    final signedOut = await runRowsForCsv(api: _Api(null, null), store: store);

    expect(signedIn, hasLength(260));
    expect(signedOut, hasLength(260));
  });

  test('an account that could not be read is not exported as whole', () async {
    await hold([_run(1)]);
    expect(
      runRowsForCsv(api: _Api('u1', null), store: store),
      throwsA(isA<AccountRunsUnread>()),
    );
  });

  test('adds what only the phone holds, refused runs included', () async {
    await hold([_run(1)]);
    final waiting = _run(2);
    final refused = _run(3);
    await store.save(waiting);
    await store.save(refused);
    await store.markBlocked(
        {refused.id: RunPushBlockReason.trackTooLarge});

    final rows = await runRowsForCsv(
        api: _Api('u1', serverRows([_run(1)])), store: store);

    expect(rows.map((r) => r['id']),
        unorderedEquals([_run(1).id, waiting.id, refused.id]));
  });

  test('adds imported runs still queued to upload, which only the phone holds',
      () async {
    await hold([_run(1)]);
    final queued = _run(4);
    await store.saveImportedRuns([queued]);
    expect(store.queuedImportIds, [queued.id]);

    final rows = await runRowsForCsv(
        api: _Api('u1', serverRows([_run(1)])), store: store);

    expect(rows.map((r) => r['id']),
        unorderedEquals([_run(1).id, queued.id]));
  });
}
