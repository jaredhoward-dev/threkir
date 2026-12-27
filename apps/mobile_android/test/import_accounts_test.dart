import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/foreign_row_cleanup.dart';
import '../lib/import_queue_drain.dart';
import '../lib/imported_run_id.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/run_deletion.dart';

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

  /// Reading whole rows fails, and nothing else.
  bool rowsUnreadable = false;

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
    if (path.endsWith('/rpc/save_imported_runs')) {
      return _json(const {'code': 'PGRST202', 'message': 'no such function'}, 404, request);
    }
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
    if (path.endsWith('/rpc/move_to_trash')) {
      final asked = (request as http.Request).body;
      final hit = [
        for (final r in of(user))
          if (asked.contains('${r['id']}')) '${r['id']}',
      ];
      hit.forEach(rows.remove);
      return _json(hit.isEmpty ? 'not_found' : 'moved', 200, request);
    }
    if (!path.endsWith('/rest/v1/runs')) {
      return _json(const <Object>[], 200, request);
    }
    if (request.method == 'GET') {
      final asked = request.url.queryParametersAll;
      if (rowsUnreadable && '${asked['select']}' == '[*]') {
        throw const SocketException('connection lost');
      }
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
        owner: api.userId!,
        holdsMore: outcome.holdsMore,
        inTrash: outcome.inTrash,
        readStored: api.getRunsByIds);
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
        'duration_s': 1800,
        'distance_m': 5000,
        'source': 'healthconnect',
        'activity_type': 'run',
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

    test('another account asked for its own copy to go: this one stays',
        () async {
      final store = await phone('a');
      await store.saveImportedRuns([activity(null)]);
      await store.markPendingRemoteDelete(_shared, ownerUserId: _alice);
      await signIn(_ben);
      await store.adoptQueuedImports(_ben, await store.loadQueuedImports(10),
          notOnAccount: {_shared});
      expect(store.pendingRemoteDeletesForUser(_alice), {_shared});
      expect(store.pendingRemoteDeletesForUser(_ben), isEmpty);
      final api = await signIn(_alice);
      for (final id in store.pendingRemoteDeletesForUser(_alice)) {
        await sendRunDelete(api, store, id);
      }
      user = _ben;
      expect((await phone('a')).knownIds, {bens});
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

  group('an upload that landed and whose answer was lost', () {
    Future<(ApiClient, LocalRunStore, Run)> landed() async {
      final api = await signIn(_alice);
      final store = await phone('a');
      final run = await store.save(activity(_alice, title: 'Morning'));
      server.loseAnswer = true;
      await expectLater(api.saveImportedRuns([run]), throwsA(anything));
      server.loseAnswer = false;
      expect(server.rows.keys, {alices});
      return (api, store, run);
    }

    void retitle(String title) => server.rows[alices] = {
          ...server.rows[alices]!,
          'metadata': {'title': title},
        };

    test('stays on screen, as the account has it, across a relaunch', () async {
      final (api, store, _) = await landed();
      retitle('Renamed on web');
      await sync(api, store);
      for (final s in [store, await phone('a')]) {
        expect(s.summaryRuns.single.id, alices);
        expect(s.summaryRuns.single.metadata?['title'], 'Renamed on web');
        expect(s.isSynced(alices), isTrue);
        expect(s.unsyncedRuns, isEmpty);
      }
      expect('${server.rows[alices]}', contains('Renamed on web'));
    });

    test('its row cannot be read: it stays, waits, and settles next time',
        () async {
      final (api, store, _) = await landed();
      server.rowsUnreadable = true;
      await sync(api, store);
      expect(store.summaryRuns.single.id, alices);
      expect((await phone('a')).unsyncedRuns.single.id, alices);
      server.rowsUnreadable = false;
      await sync(api, store);
      expect(store.isSynced(alices), isTrue);
    });

    test('offline: it stays and waits', () async {
      final (api, store, _) = await landed();
      server.offline = true;
      final outcome = await sync(api, store);
      expect(outcome.uncompared, {alices});
      expect(store.unsyncedRuns.single.id, alices);
    });

    test('edited while the comparison was out: the edit goes up, unasked',
        () async {
      final (api, store, run) = await landed();
      final outcome = await api.saveRunsBatch(store.unsyncedRuns);
      await store.update(titled(run, 'With Sam'));
      await store.yieldToStored(outcome.alreadyStored,
          owner: _alice, readStored: api.getRunsByIds);
      expect(store.blockedCount, 0);
      await sync(api, store);
      expect('${server.rows[alices]}', contains('With Sam'));
      expect(store.isSynced(alices), isTrue);
    });

    test('asked to be deleted meanwhile: the delete stands', () async {
      final (api, store, _) = await landed();
      final outcome = await api.saveRunsBatch(store.unsyncedRuns);
      await store.markPendingRemoteDelete(alices, ownerUserId: _alice);
      await store.yieldToStored(outcome.alreadyStored,
          owner: _alice, readStored: api.getRunsByIds);
      expect(store.pendingRemoteDeletesForUser(_alice), {alices});
      final out = await deleteRunsEverywhere(api, store, [alices]);
      expect(out.deleted, {alices});
      expect(server.rows, isEmpty);
      expect((await phone('a')).summaryRuns, isEmpty);
    });

    test('its waiting heart rate stays with it', () async {
      final (api, store, _) = await landed();
      await store.keepImportedHeartRate(alices, Uint8List.fromList([1, 2]));
      await sync(api, store);
      expect(await store.importedHeartRateToSend(), [alices]);
    });
  });

  group('the foreign-row cleanup deletes nothing unsent', () {
    Future<void> cleanUp(ApiClient api, LocalRunStore store) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      expect(
          await ForeignRowCleanup(preferences: prefs, runStore: store)
              .runOnce(api),
          isTrue);
    }

    for (final queued in [false, true]) {
      test('a coach\'s ${queued ? 'queued ' : ''}import from an older build, '
          'which an athlete has too', () async {
        server.rows[_shared] = row(_shared, _alice);
        server.readable.add(_shared);
        final api = await signIn(_ben);
        final store = await phone('coach');
        final run = titled(activity(null, older: true), 'My own words');
        if (queued) {
          await store.saveImportedRuns([run]);
        } else {
          await store.save(run);
        }
        await cleanUp(api, store);
        expect(store.summaryRuns.single.metadata?['title'], 'My own words');
        await sync(api, store);
        await drainImportQueue(api, store);
        expect(server.of(_ben).single['id'], bens);
        expect('${server.rows[bens]}', contains('My own words'));
        expect(server.rows[_shared], row(_shared, _alice));
      });
    }

    for (final (state, put) in <(
      String,
      Future<void> Function(LocalRunStore)
    )>[
      ('refused', (s) => s.noteRefused({_shared: '23505'}, sent: s.unsyncedRuns)),
      (
        'parked',
        (s) => s.markBlocked({_shared: RunPushBlockReason.trackTooLarge})
      ),
      (
        'uploaded, with an edit not sent',
        (s) async {
          await s.markManySynced(s.unsyncedRuns);
          await s.update(titled((await s.runById(_shared))!, 'Edited'));
          expect(s.pendingEdit(_shared), isNotNull);
        }
      ),
      (
        'waiting to be deleted',
        (s) => s.markPendingRemoteDelete(_shared, ownerUserId: _ben)
      ),
    ]) {
      test('one $state', () async {
        server.rows[_shared] = row(_shared, _alice);
        server.readable.add(_shared);
        final api = await signIn(_ben);
        final store = await phone('coach');
        await store.save(activity(null, older: true));
        await put(store);
        await cleanUp(api, store);
        expect((await phone('coach')).hasRun(_shared), isTrue);
      });
    }

    test('one whose heart rate waits here', () async {
      server.rows[_shared] = row(_shared, _alice);
      server.readable.add(_shared);
      final api = await signIn(_ben);
      final store = await phone('coach');
      await store.saveManyFromRemote([activity(null, older: true)]);
      await store.keepImportedHeartRate(_shared, Uint8List.fromList([1, 2]));
      await cleanUp(api, store);
      expect((await phone('coach')).hasRun(_shared), isTrue);
      expect(await store.readImportedHeartRate(_shared), isNotNull);
    });

    test('an athlete\'s run pulled by an older build still goes', () async {
      server.rows[_shared] = row(_shared, _alice);
      server.readable.add(_shared);
      final api = await signIn(_ben);
      final store = await phone('coach');
      await store.save(activity(null, older: true));
      await store.markManySynced(store.unsyncedRuns);
      await cleanUp(api, store);
      expect(store.hasRun(_shared), isFalse);
    });
  });

  group('a run given a new id while somebody holds the old one', () {
    /// The page's copy, the app's store, and the store that took it up: the
    /// app's own, or the background task's over the same folder.
    Future<(ApiClient, LocalRunStore, Run)> takenUp(bool background,
        {bool upload = true}) async {
      final api = await signIn(_alice);
      final app = await phone('a');
      final onPage = await app.save(activity(null, older: true));
      final by = background ? await phone('a') : app;
      if (upload) {
        await sync(api, by);
        expect(server.rows.keys, {alices});
      } else {
        await takeUpImports(api, by);
      }
      return (api, app, onPage);
    }

    for (final background in [false, true]) {
      final by = background ? 'the background task' : 'the app';
      test('$by took it up: Delete deletes it', () async {
        final (api, app, onPage) = await takenUp(background);
        final out = await deleteRunsEverywhere(api, app, [onPage.id]);
        expect(out.deleted, {onPage.id});
        expect(out.trashed, {onPage.id});
        expect(server.rows, isEmpty);
        expect(app.summaryRuns, isEmpty);
        expect((await phone('a')).summaryRuns, isEmpty);
        await sync(api, app);
        expect(server.rows, isEmpty, reason: 'no copy left to go up again');
      });

      test('$by took it up: Delete offline waits under the new id', () async {
        final (api, app, onPage) = await takenUp(background);
        server.offline = true;
        final out = await deleteRunsEverywhere(api, app, [onPage.id]);
        expect(out.queued, {onPage.id});
        expect((await phone('a')).pendingRemoteDeletesForUser(_alice),
            {alices});
      });

      for (final upload in [true, false]) {
        test('$by took it up, ${upload ? '' : 'not '}sent: an edit is kept',
            () async {
          final (_, app, onPage) = await takenUp(background, upload: upload);
          expect(await app.update(titled(onPage, 'With Sam')), isTrue);
          for (final s in [app, await phone('a')]) {
            expect(s.summaryRuns.single.id, alices);
            expect(s.summaryRuns.single.metadata?['title'], 'With Sam');
            expect((await s.runById(onPage.id))?.metadata?['title'],
                'With Sam');
            if (upload) {
              expect(s.pendingEdit(alices)?.fields, {'metadata.title'});
            } else {
              expect(s.unsyncedRuns.single.id, alices);
            }
          }
        });
      }
    }

    test('one that is gone says nothing was written', () async {
      final api = await signIn(_alice);
      final app = await phone('a');
      final onPage = await app.save(activity(_alice));
      await (await phone('a')).delete(onPage.id);
      expect(await app.update(titled(onPage, 'With Sam')), isFalse);
      expect(api.userId, _alice);
    });

    test('a delete asked for while it was being taken up follows it', () async {
      final api = await signIn(_alice);
      final app = await phone('a');
      await app.save(activity(null, older: true));
      final background = await phone('a');
      await app.markPendingRemoteDelete(_shared, ownerUserId: _alice);
      await background.adoptImports(_alice, notOnAccount: {_shared});
      expect(background.summaryRuns.single.id, _shared,
          reason: 'asked first: it is left to the delete');
      await sync(api, app);
      expect(server.rows, isEmpty);
    });

    test('killed after the new id was noted and before the old file went',
        () async {
      final api = await signIn(_alice);
      final store = await phone('a');
      await store.save(activity(null, older: true));
      final file = File('${dir.path}/a/$_shared.json');
      final before = file.readAsStringSync();
      await store.adoptImports(_alice, notOnAccount: {_shared});
      expect(store.currentRunId(_shared), alices);
      file.writeAsStringSync(before);

      final again = await phone('a');
      expect(await again.update(titled((await again.runById(_shared))!,
          'With Sam')), isTrue);
      await sync(api, again);
      await sync(api, again);
      expect(server.of(_alice), hasLength(1));
      final here = (await phone('a')).summaryRuns;
      expect(here.where((r) => r.metadata?['title'] == 'With Sam'),
          hasLength(1), reason: 'the edit is not lost');
    });

    test('erasing the account drops its ids from the record, and no others',
        () async {
      await signIn(_alice);
      final store = await phone('a');
      await store.save(activity(null, older: true));
      await store.adoptImports(_alice, notOnAccount: {_shared});
      await signIn(_ben);
      await store.save(
          activity(null, older: true, externalId: 'strava:77'));
      final other = stableRunIdFromExternalId('strava:77');
      await store.adoptImports(_ben, notOnAccount: {other});
      await store.eraseOwner(_alice);
      for (final s in [store, await phone('a')]) {
        expect(s.currentRunId(_shared), _shared);
        expect(s.currentRunId(other), importedRunId(_ben, 'strava:77'));
      }
    });

    test('the record of old ids is bounded, and the newest are kept', () async {
      user = _alice;
      final store = await phone('a');
      final n = LocalRunStore.kMovedIdsKept + 5;
      final ids = [
        for (var i = 0; i < n; i++) stableRunIdFromExternalId('strava:$i'),
      ];
      await store.saveImportedRuns([
        for (var i = 0; i < n; i++)
          activity(null, older: true, externalId: 'strava:$i'),
      ]);
      await store.adoptQueuedImports(
          _alice, await store.loadQueuedImports(n),
          notOnAccount: ids.toSet());
      final again = await phone('a');
      expect(ids.where((id) => again.currentRunId(id) != id),
          hasLength(LocalRunStore.kMovedIdsKept));
    });
  });

  group('the account changes while an import is read', () {
    for (final to in [_ben, null]) {
      test('to ${to == null ? 'nobody' : 'another'}: nothing is saved', () async {
        final read = activity(_alice);
        await signIn(_ben);
        user = to;
        final store = await phone('p');
        await expectLater(store.saveImport(read, readFor: _alice),
            throwsA(isA<ImportAccountChanged>()));
        await expectLater(store.saveImportedRuns([read], readFor: _alice),
            throwsA(isA<ImportAccountChanged>()));
        expect(store.summaryRuns, isEmpty);

        final api = await signIn(_alice);
        await store.saveImport(activity(_alice), readFor: _alice);
        await sync(api, store);
        expect(server.of(_alice), hasLength(1));
      });
    }

    test('read signed out and signed in since: it is taken up', () async {
      final read = activity(null);
      final api = await signIn(_ben);
      final store = await phone('p');
      await store.saveImport(read, readFor: null);
      await sync(api, store);
      expect(server.of(_ben).single['id'], bens);
    });
  });
}
