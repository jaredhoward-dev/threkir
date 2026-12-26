import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/import_queue_drain.dart';
import '../lib/imported_run_id.dart';
import '../lib/local_run_store.dart';

/// One activity imported by two accounts, or twice by one, from Health Connect,
/// HealthKit or a Strava archive (decisions § 3398). The server keeps the rules
/// that decide it: an id is taken once by anybody, an external id once by an
/// account, a write never changes a stored run's id, and a run in Recently
/// deleted is skipped by either.
const _alice = '00000000-0000-4000-8000-00000000000a';
const _ben = '00000000-0000-4000-8000-00000000000b';
const _external = 'healthconnect:11111111-aaaa';
final _shared = stableRunIdFromExternalId(_external);

class _Server extends http.BaseClient {
  final rows = <String, Map<String, dynamic>>{};

  /// Run id to its owner and external id.
  final trash = <String, ({String user, String externalId})>{};
  late String user;
  bool offline = false;

  /// The write lands and its answer does not arrive.
  bool loseAnswer = false;

  /// Rows of somebody else this account may read, as a coach may.
  final readable = <String>{};
  int writes = 0;

  Iterable<Map<String, dynamic>> of(String user) =>
      rows.values.where((r) => r['user_id'] == user);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (offline) throw const SocketException('offline');
    final path = request.url.path;
    if (path.endsWith('/rpc/list_deleted_items')) {
      return _json([
        for (final e in trash.entries)
          if (e.value.user == user)
            {
              'item_kind': 'run',
              'item_id': e.key,
              'deleted_at': '2026-12-20T00:00:00Z',
            },
      ], 200, request);
    }
    if (!path.endsWith('/rest/v1/runs')) {
      return _json(const <Object>[], 200, request);
    }
    if (request.method == 'GET') {
      final asked = request.url.queryParametersAll;
      bool named(String column, Object? value) => (asked[column] ?? const [])
          .where((f) => f.startsWith('in.') || f.startsWith('eq.'))
          .every((f) => value != null && f.contains('$value'));
      return _json([
        for (final r in rows.values)
          if ((r['user_id'] == user || readable.contains(r['id'])) &&
              named('user_id', r['user_id']) &&
              named('id', r['id']) &&
              named('external_id', r['external_id']))
            r,
      ], 200, request);
    }
    writes++;
    final body = jsonDecode((request as http.Request).body);
    final insertOnly =
        '${request.headers['Prefer'] ?? request.headers['prefer']}'
            .contains('ignore-duplicates');
    final next = {...rows};
    for (final r in (body is List ? body : [body]).cast<Map<String, dynamic>>()) {
      if (trash.entries.any((e) =>
              e.value.user == user &&
              (e.key == r['id'] || e.value.externalId == r['external_id'])) &&
          !next.containsKey(r['id'])) {
        continue;
      }
      final same = next.values
          .where((o) =>
              o['user_id'] == user && o['external_id'] == r['external_id'])
          .firstOrNull;
      if (same != null) {
        if (!insertOnly && same['id'] == r['id']) {
          next[r['id'] as String] = {...same, ...r};
        }
      } else if (next.containsKey(r['id'])) {
        return _json({
          'code': '23505',
          'message':
              'duplicate key value violates unique constraint "runs_pkey"',
        }, 409, request);
      } else {
        next[r['id'] as String] = r;
      }
    }
    rows
      ..clear()
      ..addAll(next);
    if (loseAnswer) throw const SocketException('connection lost');
    return _json(const <Object>[], 201, request);
  }

  static http.StreamedResponse _json(
          Object body, int status, http.BaseRequest request) =>
      http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), status,
          headers: {'content-type': 'application/json'}, request: request);
}

void main() {
  late Directory dir;
  late _Server server;
  String? user;
  final clients = <SupabaseClient>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('import_accounts_');
    server = _Server();
    user = null;
  });
  tearDown(() async {
    for (final c in clients) {
      await c.dispose();
    }
    clients.clear();
    dir.deleteSync(recursive: true);
  });

  Future<ApiClient> signIn(String id) async {
    user = server.user = id;
    final client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: server);
    clients.add(client);
    await client.auth.setInitialSession(jsonEncode({
      'access_token': 'fake-token',
      'token_type': 'bearer',
      'user': {
        'id': id,
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    }));
    return ApiClient.withClient(client);
  }

  Future<LocalRunStore> phone(String name) async {
    final store = LocalRunStore()..currentUserIdProvider = () => user;
    await store.init(
        overrideDirectory: Directory('${dir.path}/$name')
          ..createSync(recursive: true));
    return store;
  }

  /// The activity as an importer gives it to [account], null for signed out.
  /// [older] is as every build before § 3398 gave it to any account.
  Run activity(String? account,
          {String externalId = _external,
          DateTime? at,
          String? title,
          bool older = false}) =>
      Run(
        id: importedRunId(older ? null : account, externalId),
        startedAt: at ?? DateTime.utc(2026, 6, 1, 6),
        duration: const Duration(minutes: 30),
        distanceMetres: 5000,
        track: const [],
        source: RunSource.healthconnect,
        externalId: externalId,
        metadata: {
          'imported_from': 'health_connect',
          'activity_type': 'run',
          'title': ?title,
          if (!older) 'exported_run_id': externalId,
        },
      );

  Run titled(Run run, String title) => Run(
        id: run.id,
        startedAt: run.startedAt,
        duration: run.duration,
        distanceMetres: run.distanceMetres,
        track: run.track,
        source: run.source,
        externalId: run.externalId,
        metadata: {...?run.metadata, 'title': title},
      );

  /// One sync cycle's worth of runs, as `SyncService` sends them.
  Future<RunPushOutcome> sync(ApiClient api, LocalRunStore store) async {
    await takeUpImports(api, store);
    final unsynced = store.pushableRuns;
    if (unsynced.isEmpty) return const RunPushOutcome();
    final outcome = await api.saveRunsBatch(unsynced);
    await store.noteRefused(outcome.refused, sent: unsynced);
    await store.yieldToStored(outcome.alreadyStored,
        owner: api.userId!, holdsMore: outcome.holdsMore);
    await store.markManySynced([
      for (final r in unsynced)
        if (!outcome.failedIds.contains(r.id) &&
            !outcome.alreadyStored.containsKey(r.id))
          r,
    ]);
    return outcome;
  }

  final bens = importedRunId(_ben, _external);
  final alices = importedRunId(_alice, _external);

  Map<String, dynamic> row(String id, String owner, {String? title}) => {
        'id': id,
        'user_id': owner,
        'external_id': _external,
        'started_at': '2026-06-01T06:00:00Z',
        'distance_m': 5000,
        'metadata': {'title': ?title},
      };

  test('the id every account shares is refused to the second one for good',
      () async {
    server.rows[_shared] = row(_shared, _alice);
    final api = await signIn(_ben);
    for (final push in [api.saveRunsBatch, api.saveImportedRuns]) {
      final outcome = await push([activity(null, older: true)]);
      expect(outcome.refused, {_shared: '23505 runs_pkey'});
    }
    expect(server.of(_ben), isEmpty);
  });

  group('two accounts importing one activity each have it', () {
    test('signed in', () async {
      for (final account in [_alice, _ben]) {
        final api = await signIn(account);
        final outcome = await api.saveImportedRuns([activity(account)]);
        expect(outcome.failedIds, isEmpty);
        expect(outcome.alreadyStored, isEmpty);
      }
      expect(server.rows.keys, {alices, bens});
    });

    test('read signed out, on one phone or two', () async {
      for (final name in ['one', 'two', 'one']) {
        user = null;
        final store = await phone(name);
        await store.save(activity(null));
        final account = name == 'one' && server.rows.isEmpty ? _alice : _ben;
        final outcome = await sync(await signIn(account), store);
        expect(outcome.failedIds, isEmpty);
        expect(store.unsyncedRuns, isEmpty);
      }
      expect(server.rows.keys, {alices, bens});
    });

    test('from one phone: the other account\'s copy is not touched', () async {
      final api = await signIn(_alice);
      final store = await phone('shared');
      await store.save(activity(null, title: 'With Sam', older: true));
      await store.markManySynced(store.unsyncedRuns);
      server.rows[_shared] = row(_shared, _alice, title: 'With Sam');
      expect(api.userId, _alice);

      final ben = await signIn(_ben);
      expect(store.summaryRuns, isEmpty);
      await store.save(activity(_ben));
      await sync(ben, store);
      expect(server.rows.keys, {_shared, bens});
      user = _alice;
      expect(store.summaryRuns.single.metadata!['title'], 'With Sam');
    });
  });

  group('a run already here under the shared id', () {
    test('uploaded: it keeps its id, and an edit stays an ordinary one',
        () async {
      final api = await signIn(_alice);
      server.rows[_shared] = row(_shared, _alice);
      final store = await phone('a');
      await store.save(activity(null, older: true));
      await store.markManySynced(store.unsyncedRuns);
      await sync(api, store);
      expect(store.summaryRuns.single.id, _shared);
      expect(server.rows.keys, {_shared});
    });

    test('uploaded with the answer lost: it keeps its id and its edit goes up',
        () async {
      final api = await signIn(_alice);
      final store = await phone('a');
      final run = await store.save(activity(null, older: true));
      server.loseAnswer = true;
      await expectLater(api.saveRunsBatch([run]), throwsA(anything));
      server.loseAnswer = false;
      expect(server.rows.keys, {_shared});

      await store.update(titled(run, 'With Sam'));
      final outcome = await sync(api, store);
      expect(outcome.failedIds, isEmpty);
      expect(server.rows.keys, {_shared});
      expect('${server.rows[_shared]}', contains('With Sam'));
      expect(store.unsyncedRuns, isEmpty);
    });

    test('refused for another account\'s: it lands at the next sync, edit '
        'and all', () async {
      server.rows[_shared] = row(_shared, _alice);
      final api = await signIn(_ben);
      var store = await phone('b');
      final run = await store.save(activity(null, older: true));
      await store.update(titled(run, 'With Sam'));
      await store.noteRefused({_shared: '23505 runs_pkey'},
          sent: store.unsyncedRuns);
      expect(store.pushableRuns, isEmpty);

      store = await phone('b');
      final outcome = await sync(api, store);
      expect(outcome.failedIds, isEmpty);
      expect(server.rows.keys, {_shared, bens});
      expect('${server.rows[bens]}', contains('With Sam'));
      expect(server.rows[_shared], row(_shared, _alice));
      expect(store.summaryRuns.single.id, bens);
      expect((await phone('b')).unsyncedRuns, isEmpty);
    });

    test('an athlete\'s row a coach can read is not the coach\'s', () async {
      server.rows[_shared] = row(_shared, _alice);
      server.readable.add(_shared);
      final store = await phone('coach');
      final api = await signIn(_ben);
      await store.save(activity(null, older: true));
      await sync(api, store);
      expect(server.rows.keys, {_shared, bens});
    });

    test('offline: nothing changes, and it goes up once', () async {
      final api = await signIn(_alice);
      final store = await phone('a');
      await store.save(activity(null, older: true));
      server.offline = true;
      final outcome = await sync(api, store);
      expect(outcome.retryable, {_shared});
      expect(store.unsyncedRuns.single.id, _shared);
      server.offline = false;
      await sync(api, store);
      expect(server.rows.keys, {alices});
      expect(store.summaryRuns, hasLength(1));
    });

    test('parked: it is left for the runner', () async {
      final api = await signIn(_alice);
      final store = await phone('a');
      await store.save(activity(null, older: true));
      await store
          .markBlocked({_shared: RunPushBlockReason.alreadyInAccount});
      await sync(api, store);
      expect(store.blockedReason(_shared), RunPushBlockReason.alreadyInAccount);
      expect(server.writes, 0);
    });

    test('waiting to be deleted: it is not taken up or sent', () async {
      final api = await signIn(_alice);
      server.rows[_shared] = row(_shared, _alice);
      final store = await phone('a');
      await store.save(activity(null, older: true));
      await store.markPendingRemoteDelete(_shared);
      await sync(api, store);
      expect(store.hasRun(alices), isFalse);
      expect(server.writes, 0);
      expect(store.pendingRemoteDeletesForUser(_alice), {_shared});
    });

    test('another account\'s, unsent: it is left alone', () async {
      await signIn(_alice);
      final store = await phone('a');
      await store.save(activity(null, older: true));
      await sync(await signIn(_ben), store);
      expect(server.writes, 0);
      user = _alice;
      expect(store.unsyncedRuns.single.id, _shared);
    });
  });

  group('importing it again', () {
    for (final (name, stored) in [
      ('under the shared id', _shared),
      ('under the account\'s id', alices),
      ('from the web', '99999999-9999-4999-8999-999999999999'),
    ]) {
      for (final readAs in [_alice, null]) {
        final how = readAs == null ? 'read signed out' : 'signed in';
        test('on the account $name, $how: nothing is added', () async {
          server.rows[stored] = row(stored, _alice, title: 'With Sam');
          user = readAs;
          final store = await phone('a');
          await store.save(activity(readAs));
          final api = await signIn(_alice);
          await sync(api, store);
          expect(server.rows,
              {stored: row(stored, _alice, title: 'With Sam')});
          expect(store.unsyncedRuns, isEmpty);
          expect(store.blockedCount, 0);
        });

        test('in Recently deleted $name, $how: it stays deleted', () async {
          server.trash[stored] = (user: _alice, externalId: _external);
          user = readAs;
          final store = await phone('a');
          await store.save(activity(readAs));
          final api = await signIn(_alice);
          final outcome = await sync(api, store);
          expect(outcome.inTrash, hasLength(1));
          expect(server.rows, isEmpty);
          expect(store.summaryRuns, isEmpty);
        });
      }
    }
  });

  test('a map added to an import whose answer was lost still goes up',
      () async {
    final api = await signIn(_alice);
    final store = await phone('a');
    final run = await store.save(activity(_alice));
    server.loseAnswer = true;
    await expectLater(api.saveImportedRuns([run]), throwsA(anything));
    server.loseAnswer = false;
    await store.save(titled(run, 'As filled in'));
    await sync(api, store);
    expect('${server.rows[alices]}', contains('As filled in'));
    expect('${server.rows[alices]}', isNot(contains('exported_run_id')));
  });

  group('the import queue', () {
    Future<LocalRunStore> queue(String name, int runs, String? account,
        {bool older = false}) async {
      user = account;
      final store = await phone(name);
      await store.saveImportedRuns([
        for (var i = 0; i < runs; i++)
          activity(null,
              older: older,
              externalId: 'strava:$i',
              at: DateTime.utc(2025).add(Duration(hours: i * 9))),
      ], heartRate: {
        stableRunIdFromExternalId('strava:0'): Uint8List.fromList([1, 2, 3]),
      });
      return store;
    }

    String mine(String account, int i) => importedRunId(account, 'strava:$i');

    test('read signed out by two accounts, every run lands for both', () async {
      for (final account in [_alice, _ben]) {
        final store = await queue(account, 40, null);
        final api = await signIn(account);
        expect(await drainImportQueue(api, store), ImportDrain.finished);
        expect(server.of(account).map((r) => r['id']).toSet(),
            {for (var i = 0; i < 40; i++) mine(account, i)});
        expect(store.queuedImportCount, 0);
        expect(store.runs, isEmpty, reason: 'none is held in memory');
        expect(store.summaryRuns, hasLength(40));
        expect((await phone(account)).summaryRuns, hasLength(40));
      }
    });

    test('waiting heart rate follows its run', () async {
      final store = await queue('a', 2, null, older: true);
      server.user = user = _alice;
      final old = stableRunIdFromExternalId('strava:0');
      await store.adoptQueuedImports(_alice, await store.loadQueuedImports(9),
          notOnAccount: {old});
      expect(await store.readImportedHeartRate(mine(_alice, 0)), [1, 2, 3]);
      expect(await store.readImportedHeartRate(old), isNull);
      expect(store.isQueuedImport(mine(_alice, 0)), isTrue);
      expect(store.isQueuedImport(old), isFalse);
      expect(store.hasRun(stableRunIdFromExternalId('strava:1')), isTrue);
    });

    test('offline, the queue waits as it was', () async {
      final store = await queue('a', 3, _alice, older: true);
      final api = await signIn(_alice);
      server.offline = true;
      expect(await drainImportQueue(api, store), ImportDrain.stopped);
      expect(store.queuedImportCount, 3);
      server.offline = false;
      expect(await drainImportQueue(api, store), ImportDrain.finished);
      expect(server.rows, hasLength(3));
    });

    test('one the account has under the shared id lands on it', () async {
      final store = await queue('a', 1, _alice, older: true);
      final old = stableRunIdFromExternalId('strava:0');
      server.rows[old] = {...row(old, _alice), 'external_id': 'strava:0'};
      final api = await signIn(_alice);
      expect(await drainImportQueue(api, store), ImportDrain.finished);
      expect(server.rows.keys, {old});
      expect(store.summaryRuns.single.id, old);
    });

    test('the background task leaves the ids to the app', () async {
      final store = await queue('a', 1, _alice, older: true);
      final api = await signIn(_alice);
      await drainImportQueue(api, store, takeUp: false);
      expect(server.rows.keys, {stableRunIdFromExternalId('strava:0')});
    });

    test('a disk that refuses the new files keeps the old runs, and ends',
        () async {
      final store = await queue('a', 1, _alice, older: true);
      final api = await signIn(_alice);
      Directory('${dir.path}/a/${mine(_alice, 0)}.json').createSync();
      await drainImportQueue(api, store);
      expect(server.of(_alice), hasLength(1));
      expect(store.summaryRuns, hasLength(1));
    });
  });

  group('stopped half way through taking up', () {
    for (final queued in [false, true]) {
      final what = queued ? 'a queued run' : 'a run';
      test('$what: with both files there, one goes up', () async {
        user = null;
        var store = await phone('a');
        if (queued) {
          await store.saveImportedRuns([activity(null)]);
        } else {
          await store.save(activity(null));
        }
        final files = {
          for (final f in Directory('${dir.path}/a').listSync(recursive: true))
            if (f is File) f.path: f.readAsBytesSync(),
        };
        final api = await signIn(_alice);
        if (queued) {
          await store.adoptQueuedImports(
              _alice, await store.loadQueuedImports(9),
              notOnAccount: {_shared});
        } else {
          await store.adoptImports(_alice, notOnAccount: {_shared});
        }
        // Everything the removal of the old run would have changed.
        for (final e in files.entries) {
          if (e.key.contains('index')) continue;
          if (queued && e.key.endsWith('import_queue.json')) {
            File(e.key).writeAsStringSync(jsonEncode({
              'v': 1,
              'ids': [_shared, alices],
            }));
            continue;
          }
          File(e.key).writeAsBytesSync(e.value);
        }
        for (final f in Directory('${dir.path}/a').listSync()) {
          if (f.path.contains('index')) f.deleteSync();
        }

        store = await phone('a');
        expect(store.summaryRuns, hasLength(2));
        await sync(api, store);
        await drainImportQueue(api, store);
        expect(server.rows.keys, {alices});
        expect(store.summaryRuns.single.id, alices);
        expect((await phone('a')).summaryRuns.single.id, alices);
      });
    }

    test('after the upload and before its answer: one run', () async {
      user = null;
      var store = await phone('a');
      await store.save(activity(null));
      final api = await signIn(_alice);
      server.loseAnswer = true;
      await sync(api, store).then((_) {}, onError: (_) {});
      server.loseAnswer = false;
      store = await phone('a');
      await sync(api, store);
      expect(server.rows.keys, {alices});
      expect(store.unsyncedRuns, isEmpty);
      expect(store.hasRun(_shared), isFalse);
    });
  });
}
