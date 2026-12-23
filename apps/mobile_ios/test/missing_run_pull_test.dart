// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/local_run_store.dart';
import '../lib/missing_run_pull.dart';
import '../lib/preferences.dart';

Run _run(
  String id,
  DateTime startedAt, {
  Map<String, dynamic>? metadata,
  RunSource source = RunSource.app,
}) =>
    Run(
      id: id,
      startedAt: startedAt,
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      source: source,
      metadata: metadata,
    );

Run _strava(String id, String sport) => _run(
      id,
      DateTime.utc(2026, 3, 1),
      source: RunSource.strava,
      metadata: {'imported_from': 'strava', 'strava_activity_type': sport},
    );

/// The server as the reconcile sees it: an owned id set, and full rows on
/// request. [switchTo] simulates a sign-out landing mid-read.
class _ServerApi extends ApiClient {
  _ServerApi(this.rows);

  final List<Run> rows;
  String? session = 'me';
  String? switchTo;
  bool failOwnedRead = false;
  final List<Set<String>> fetched = [];

  @override
  String? get userId => session;

  @override
  Future<Set<String>> fetchOwnedRunIds() async {
    if (failOwnedRead) throw Exception('network down');
    return {for (final r in rows) r.id};
  }

  @override
  Future<List<Run>> getRunsByIds(Iterable<String> ids) async {
    final want = ids.toSet();
    fetched.add(want);
    if (switchTo != null) session = switchTo;
    return [
      for (final r in rows)
        if (want.contains(r.id)) r,
    ];
  }
}

/// The server's delta read, counted; [gate] holds its answer back.
class _DeltaApi extends ApiClient {
  _DeltaApi(this.rows);

  List<Run> rows;
  DateTime cursor = DateTime.utc(2026, 12, 20, 9);
  String? session = 'me';
  Completer<void>? gate;
  final List<DateTime?> asked = [];

  @override
  String? get userId => session;

  @override
  Future<({List<Run> runs, DateTime? cursor})> getRunsModifiedSince(
      DateTime? since) async {
    asked.add(since);
    await gate?.future;
    return (runs: rows, cursor: cursor);
  }
}

void main() {
  group('pullChangedRuns', () {
    late Directory dir;
    late LocalRunStore store;
    late Preferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = Preferences();
      await prefs.init();
      dir = Directory.systemTemp.createTempSync('pull_changed_runs_');
      store = LocalRunStore();
      await store.init(overrideDirectory: dir);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('a run logged elsewhere lands, and the next pull asks from the cursor',
        () async {
      final api = _DeltaApi([_run('web', DateTime.utc(2026, 12, 20, 7))]);
      var landed = 0;
      store.landed.addListener(() => landed++);

      expect(await pullChangedRuns(api, store, prefs), isTrue);
      expect(store.runs.single.id, 'web');
      expect(landed, 1, reason: 'the plan surfaces re-read on it');

      api.rows = const [];
      expect(await pullChangedRuns(api, store, prefs), isFalse);
      expect(api.asked, [null, api.cursor]);
    });

    test('the Runs tab and a resume share one read', () async {
      final api = _DeltaApi([_run('web', DateTime.utc(2026, 12, 20, 7))])
        ..gate = Completer<void>();
      final both = Future.wait([
        pullChangedRuns(api, store, prefs),
        pullChangedRuns(api, store, prefs),
      ]);
      api.gate!.complete();
      await both;
      expect(api.asked, hasLength(1));
    });

    test('a run started during the read: nothing saved, the cursor kept',
        () async {
      final api = _DeltaApi([_run('web', DateTime.utc(2026, 12, 20, 7))]);
      await pullChangedRuns(api, store, prefs, mayApply: () => false);
      expect(store.runs, isEmpty);
      expect(prefs.runsSyncCursor, isNull);
    });

    test('a sign-out during the read writes nothing', () async {
      final api = _DeltaApi([_run('web', DateTime.utc(2026, 12, 20, 7))])
        ..gate = Completer<void>();
      final pull = pullChangedRuns(api, store, prefs);
      api.session = null;
      api.gate!.complete();
      await pull;
      expect(store.runs, isEmpty);
      expect(prefs.runsSyncCursor, isNull);
    });
  });

  group('planMissingRunIds', () {
    test('is the owned ids the device does not hold', () {
      expect(planMissingRunIds(ownedIds: {'a', 'b', 'c'}, localIds: {'a'}), {
        'b',
        'c',
      });
    });

    test('never re-pulls a run whose remote delete is queued', () {
      expect(
        planMissingRunIds(
          ownedIds: {'a', 'b'},
          localIds: const {},
          pendingDeleteIds: {'b'},
        ),
        {'a'},
      );
    });

    test(
      'a local-only run (recorded offline) is not the planner\'s concern',
      () {
        expect(
          planMissingRunIds(ownedIds: {'a'}, localIds: {'a', 'offline'}),
          isEmpty,
        );
      },
    );
  });

  group('heldStravaCopy', () {
    test('is an archive import whose Strava sport is not on foot', () {
      expect(heldStravaCopy(_strava('a', 'Ride')), isTrue);
      expect(heldStravaCopy(_strava('a', 'Natation')), isTrue);
      expect(heldStravaCopy(_strava('a', 'Run')), isFalse);
      expect(heldStravaCopy(_strava('a', 'Wanderung')), isFalse);
    });

    test('a run with no sport, or not from the archive, is never one', () {
      expect(heldStravaCopy(_strava('a', ' ')), isFalse);
      expect(
        heldStravaCopy(_run('a', DateTime.utc(2026), source: RunSource.strava)),
        isFalse,
      );
      expect(
        heldStravaCopy(_run('a', DateTime.utc(2026),
            metadata: {'strava_activity_type': 'Ride'})),
        isFalse,
      );
    });
  });

  group('pullMissingRuns', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('missing_run_pull_'));
    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('a server row whose clocks predate the delta watermark still arrives '
        '(restored backup, Garmin import, web manual entry)', () async {
      final held = _run('held', DateTime.utc(2026, 10, 9));
      // No last_modified_at at all, and a February start: invisible to the
      // `metadata->>last_modified_at > since` delta and below no cursor.
      final restored = _run('restored', DateTime.utc(2026, 2, 14));
      final stale = _run(
        'stale',
        DateTime.utc(2026, 7, 14),
        metadata: {'last_modified_at': '2026-07-14T08:00:00.000Z'},
      );
      final store = LocalRunStore()
        // ignore: invalid_use_of_visible_for_testing_member
        ..debugSeed([held], dir: dir);
      final api = _ServerApi([held, restored, stale]);

      final pulled = await pullMissingRuns(api, store);

      expect(pulled, 2);
      expect(api.fetched.single, {
        'restored',
        'stale',
      }, reason: 'only the gap is fetched in full');
      expect(store.knownIds, {'held', 'restored', 'stale'});
      expect(
        store.isSynced('restored'),
        isTrue,
        reason: 'a pulled row is the server copy, not unsynced work',
      );
      expect(
        store.summaries.map((s) => s.id).toList(),
        ['held', 'stale', 'restored'],
        reason: 'the index stays newest-first',
      );
    });

    for (final stopAt in const [1, 2]) {
      test('a run started during read $stopAt: nothing is written', () async {
        final store = LocalRunStore()
          // ignore: invalid_use_of_visible_for_testing_member
          ..debugSeed([_strava('ride', 'Ride')], dir: dir);
        final api = _ServerApi([_run('new', DateTime.utc(2026, 2, 14))]);
        var asked = 0;
        final pulled = await pullMissingRuns(api, store,
            mayApply: () => ++asked < stopAt);
        expect(pulled, 0);
        expect(store.knownIds, isNot(contains('new')));
        expect(store.hasRun('ride'), stopAt == 1);
        expect(api.fetched, hasLength(stopAt - 1));
      });
    }

    test('a device already in step makes no row read', () async {
      final held = _run('held', DateTime.utc(2026, 10, 9));
      final store = LocalRunStore()
        // ignore: invalid_use_of_visible_for_testing_member
        ..debugSeed([held], dir: dir);
      final api = _ServerApi([held]);

      expect(await pullMissingRuns(api, store), 0);
      expect(api.fetched, isEmpty);
    });

    test('a synced copy of a ride the server holds is removed; the rest stay',
        () async {
      final ride = _strava('ride', 'Ride');
      final run = _strava('run', 'Run');
      // Deleted elsewhere, but a run: not this repair's business.
      final goneRun = _strava('gone-run', 'Run');
      final unsyncedRide = _strava('unsynced-ride', 'Ride');
      final store = LocalRunStore()
        // ignore: invalid_use_of_visible_for_testing_member
        ..debugSeed([ride, run, goneRun], dir: dir);
      await store.save(unsyncedRide);
      final api = _ServerApi([run]);

      await pullMissingRuns(api, store);

      expect(store.knownIds, {'run', 'gone-run', 'unsynced-ride'});
      expect(store.pendingRemoteDeleteIds, isEmpty,
          reason: 'the server row is already gone; nothing to delete there');
    });

    test('a session change mid-read writes nothing', () async {
      final store = LocalRunStore()
        // ignore: invalid_use_of_visible_for_testing_member
        ..debugSeed(const [], dir: dir);
      final api = _ServerApi([_run('theirs', DateTime.utc(2026, 5, 1))])
        ..switchTo = 'someone-else';

      expect(await pullMissingRuns(api, store), 0);
      expect(store.knownIds, isEmpty);
    });

    test(
      'signed out is a no-op, and a failed read throws to the caller',
      () async {
        final store = LocalRunStore()
          // ignore: invalid_use_of_visible_for_testing_member
          ..debugSeed(const [], dir: dir);
        final api = _ServerApi([_run('a', DateTime.utc(2026, 5, 1))])
          ..session = null;
        expect(await pullMissingRuns(api, store), 0);

        api
          ..session = 'me'
          ..failOwnedRead = true;
        await expectLater(pullMissingRuns(api, store), throwsException);
        expect(store.knownIds, isEmpty);
      },
    );
  });

  test('the reconcile tags runs an older build pulled without an owner',
      () async {
    final dir = Directory.systemTemp.createTempSync('pull_owner_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = LocalRunStore();
    await store.init(overrideDirectory: dir);
    final mine = _run('mine', DateTime.utc(2026, 3, 1));
    await store.saveManyFromRemote(
        [mine, _run('not-mine', DateTime.utc(2026, 3, 2))]);
    final api = _ServerApi([mine]);
    store.currentUserIdProvider = () => api.userId;
    await pullMissingRuns(api, store);
    api.session = 'someone-else';
    expect([for (final s in store.summaries) s.id], ['not-mine']);
    expect([for (final r in store.runs) r.id], ['not-mine']);
  });
}
