import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/csv_run_importer.dart';
import '../lib/imported_run_id.dart';
import '../lib/local_run_store.dart';

/// A CSV run on its way to the account, by how it was read and what the
/// account has of the run it came from (decisions § 3378). The server keeps
/// the rule that matters: an id belongs to one account.
const _alice = '00000000-0000-4000-8000-00000000000a';
const _ben = '00000000-0000-4000-8000-00000000000b';
const _original = '22222222-2222-4222-8222-000000000001';

// No distance, so nothing but the file's id can match it to its original.
const _csv = 'id,started_at,distance_m,duration_s\n'
    '$_original,2026-06-01T06:00:00Z,0,600\n';

class _Server extends http.BaseClient {
  final rows = <String, Map<String, dynamic>>{};
  final trash = <String, String>{};
  final trashedExternalIds = <String>{};
  final routes = <String, String>{};
  late String user;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    if (path.endsWith('/rpc/save_imported_runs')) {
      return _json(const {'code': 'PGRST202', 'message': 'no such function'}, 404, request);
    }
    if (path.endsWith('/rpc/list_deleted_items')) {
      return _json([
        for (final e in trash.entries)
          if (e.value == user)
            {
              'item_kind': 'run',
              'item_id': e.key,
              'deleted_at': '2026-12-20T00:00:00Z',
            },
      ], 200, request);
    }
    if (path.endsWith('/rest/v1/routes')) {
      final ids = '${request.url.queryParametersAll['id']}';
      return _json([
        for (final e in routes.entries)
          if (e.value == user && ids.contains(e.key)) {'id': e.key},
      ], 200, request);
    }
    if (!path.endsWith('/rest/v1/runs')) {
      return _json(const <Object>[], 200, request);
    }
    if (request.method == 'GET') {
      final asked = request.url.queryParametersAll;
      bool named(String column, Object? value) => (asked[column] ?? const [])
          .where((f) => f.startsWith('in.'))
          .every((f) => value != null && f.contains('$value'));
      return _json([
        for (final r in rows.values)
          if (r['user_id'] == user &&
              named('id', r['id']) &&
              named('external_id', r['external_id']))
            r,
      ], 200, request);
    }
    final body = jsonDecode((request as http.Request).body);
    final sent = [
      for (final r in body is List ? body : [body]) r as Map<String, dynamic>,
    ];
    for (final r in sent) {
      final held = rows[r['id']];
      if (held != null && held['user_id'] != user) {
        return _json({'code': '42501', 'message': 'row-level security'}, 403,
            request);
      }
    }
    final externalIds = [for (final r in sent) ?r['external_id']];
    if (externalIds.toSet().length != externalIds.length) {
      return _json({
        'code': '21000',
        'message': 'ON CONFLICT DO UPDATE command cannot affect row a second '
            'time',
      }, 500, request);
    }
    for (final r in sent) {
      if (!rows.containsKey(r['id']) &&
          (trash.containsKey(r['id']) ||
              trashedExternalIds.contains(r['external_id']))) {
        continue;
      }
      rows[r['id'] as String] = {...?rows[r['id']], ...r};
    }
    return _json(const <Object>[], 201, request);
  }

  static http.StreamedResponse _json(
          Object body, int status, http.BaseRequest request) =>
      http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), status,
          headers: {'content-type': 'application/json'}, request: request);
}

enum _Read { signedIn, offline, signedOut }

void main() {
  late Directory dir;
  late _Server server;
  final clients = <SupabaseClient>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('csv_import_accounts_');
    server = _Server()..user = _alice;
  });
  tearDown(() async {
    for (final c in clients) {
      await c.dispose();
    }
    clients.clear();
    dir.deleteSync(recursive: true);
  });

  Future<ApiClient> signIn(String user) async {
    server.user = user;
    final client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: server);
    clients.add(client);
    await client.auth.setInitialSession(jsonEncode({
      'access_token': 'fake-token',
      'token_type': 'bearer',
      'user': {
        'id': user,
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    }));
    return ApiClient.withClient(client);
  }

  Future<LocalRunStore> phone(String name) async {
    final store = LocalRunStore();
    await store.init(
        overrideDirectory: Directory('${dir.path}/$name')..createSync());
    return store;
  }

  /// Read the file on [store], then send it the way the app would.
  Future<RunPushOutcome> bring(LocalRunStore store, String user, _Read read) async {
    final run = CsvRunImporter.parse(_csv,
            userId: read == _Read.signedOut ? null : user)
        .runs
        .single;
    await store.save(run);
    final api = await signIn(user);
    await store.adoptImports(user);
    final unsynced = store.unsyncedRuns;
    final outcome = read == _Read.signedIn
        ? await api.saveImportedRuns(unsynced)
        : await api.saveRunsBatch(unsynced);
    await store.yieldToStored(outcome.alreadyStored,
        owner: user,
        holdsMore: outcome.holdsMore,
        inTrash: outcome.inTrash);
    return outcome;
  }

  Map<String, dynamic> held(String user, {String? title}) => {
        'id': _original,
        'user_id': user,
        'started_at': '2026-06-01T06:00:00Z',
        'distance_m': 0,
        'track_url': '$user/$_original.json.gz',
        'title': title,
      };

  for (final read in _Read.values) {
    test('${read.name}: the original is there, so the copy gives way', () async {
      server.rows[_original] = held(_alice);
      final store = await phone('a');
      final outcome = await bring(store, _alice, read);
      expect(outcome.alreadyStored.values, [_original]);
      expect(server.rows, {_original: held(_alice)});
      expect(store.summaryRuns, isEmpty);
    });

    test('${read.name}: the original was edited, and stays as edited', () async {
      server.rows[_original] = held(_alice, title: 'With Sam');
      await bring(await phone('a'), _alice, read);
      expect(server.rows, {_original: held(_alice, title: 'With Sam')});
    });

    test('${read.name}: the original is in Recently deleted, and stays there',
        () async {
      server.trash[_original] = _alice;
      final store = await phone('a');
      final outcome = await bring(store, _alice, read);
      expect(outcome.inTrash, hasLength(1));
      expect(server.rows, isEmpty);
      expect(store.summaryRuns, isEmpty);
    });

    test('${read.name}: in another account it is a run of its own', () async {
      server.rows[_original] = held(_alice);
      final outcome = await bring(await phone('b'), _ben, read);
      expect(outcome.failedIds, isEmpty);
      expect(outcome.alreadyStored, isEmpty);
      final copy = restoredCopyId(_ben, _original);
      expect(server.rows.keys, {_original, copy});
      expect(server.rows[_original], held(_alice));
      expect(server.rows[copy]!['user_id'], _ben);
    });
  }

  test('two accounts that read the file signed out each get their run',
      () async {
    for (final user in [_alice, _ben]) {
      final outcome = await bring(await phone(user), user, _Read.signedOut);
      expect(outcome.failedIds, isEmpty);
    }
    expect(server.rows.keys,
        {for (final u in [_alice, _ben]) restoredCopyId(u, _original)});
  });

  Run titled(Run run, String title) => Run(
        id: run.id,
        startedAt: run.startedAt,
        duration: run.duration,
        distanceMetres: run.distanceMetres,
        track: run.track,
        routeId: run.routeId,
        source: run.source,
        externalId: run.externalId,
        metadata: {...?run.metadata, 'title': title},
      );

  test('an edited copy goes up once the runner deletes the other and retries',
      () async {
    server.rows[_original] = held(_alice);
    final store = await phone('a');
    final id = restoredCopyId(_alice, _original);
    await store.update(titled(
        await store.save(
            CsvRunImporter.parse(_csv, userId: _alice).runs.single),
        'With Sam'));
    final api = await signIn(_alice);
    Future<void> push() async {
      final o = await api.saveRunsBatch(store.unsyncedRuns);
      await store.yieldToStored(o.alreadyStored,
          owner: _alice, holdsMore: o.holdsMore, inTrash: o.inTrash);
    }

    await push();
    expect(store.blockedReason(id), RunPushBlockReason.alreadyInAccount);

    await store.retryAlreadyInAccount(id);
    await push();
    expect(store.blockedReason(id), RunPushBlockReason.alreadyInAccount,
        reason: 'the other one is still there');

    server.rows.remove(_original);
    server.trash[_original] = _alice;
    await store.retryAlreadyInAccount(id);
    await push();
    expect(store.blockedReason(id), isNull);
    expect(server.rows.keys, {id});
    expect('${server.rows[id]}', allOf(contains('With Sam'),
        isNot(contains('upload_asked'))));
  });

  test('Retry cannot send a copy while the other is in Recently deleted under '
      'the same external id, and can once it is deleted for good', () async {
    Run copy(Map<String, dynamic>? metadata) => Run(
          id: 'copy',
          startedAt: DateTime.utc(2026, 7, 1),
          duration: const Duration(minutes: 30),
          distanceMetres: 5000,
          source: RunSource.strava,
          externalId: 'strava:7',
          metadata: metadata,
        );
    server.rows[_original] = {
      'id': _original,
      'user_id': _alice,
      'external_id': 'strava:7',
      'started_at': '2026-07-01T00:00:00Z',
      'distance_m': 5000,
    };
    final store = await phone('a');
    await store.save(copy(null));
    await store.update(copy(const {'title': 'With Sam'}));
    final api = await signIn(_alice);
    Future<void> push() async {
      final o = await api.saveRunsBatch(store.unsyncedRuns);
      expect(o.failedIds, isEmpty);
      await store.yieldToStored(o.alreadyStored,
          owner: _alice, holdsMore: o.holdsMore, inTrash: o.inTrash);
    }

    await push();
    expect(store.blockedReason('copy'), RunPushBlockReason.alreadyInAccount);

    server.rows.remove(_original);
    server.trash[_original] = _alice;
    server.trashedExternalIds.add('strava:7');
    await store.retryAlreadyInAccount('copy');
    await push();
    expect(server.rows, isEmpty);
    expect(store.blockedReason('copy'), RunPushBlockReason.otherCopyInTrash);
    expect((await store.runById('copy'))!.metadata!['title'], 'With Sam');

    server.trash.clear();
    server.trashedExternalIds.clear();
    await store.retryAlreadyInAccount('copy');
    await push();
    expect(store.blockedReason('copy'), isNull);
    expect(server.rows.keys, {'copy'});
    expect('${server.rows['copy']}', contains('With Sam'));
  });

  test('two runs with one external id never go up together', () async {
    final api = await signIn(_alice);
    Run run(String id, String? externalId, int day) => Run(
          id: id,
          startedAt: DateTime.utc(2026, 7, day),
          duration: const Duration(minutes: 9),
          distanceMetres: 2000,
          track: const [],
          source: RunSource.app,
          externalId: externalId,
        );
    final outcome = await api.saveRunsBatch(
        [run('a', 'x', 1), run('b', 'x', 2), run('c', null, 3)]);
    expect(outcome.retryable, {'b'});
    expect(outcome.unsent, {'b'});
    expect(server.rows.keys, {'a', 'c'});
  });

  test('a run keeps its route only when the account holds it', () async {
    const route = '33333333-3333-4333-8333-000000000001';
    const csv = 'id,started_at,distance_m,duration_s,route_id\n'
        '$_original,2026-06-01T06:00:00Z,0,600,$route\n';
    final copy = restoredCopyId(_ben, route);
    for (final (holders, expected) in [
      ({route: _alice}, null),
      ({route: _alice, copy: _ben}, copy),
      ({route: _ben}, route),
    ]) {
      for (final insert in [true, false]) {
        server.rows.clear();
        server.routes
          ..clear()
          ..addAll(holders);
        final api = await signIn(_ben);
        final run = CsvRunImporter.parse(csv, userId: _ben).runs.single;
        await (insert ? api.saveImportedRuns([run]) : api.saveRunsBatch([run]));
        expect(server.rows.values.single['route_id'], expected);
      }
    }
  });

  group('taking up a run read signed out', () {
    Run read() => CsvRunImporter.parse(_csv).runs.single;

    /// [name]'s folder as a stop between the new file and the old one's
    /// removal leaves it.
    Future<LocalRunStore> stopped(String name, {bool edited = false}) async {
      final store = await phone(name);
      final old = await store.save(read());
      if (edited) {
        await store.update(titled(old, 'With Sam'));
      }
      final file = File('${dir.path}/$name/${old.id}.json');
      final bytes = file.readAsBytesSync();
      await store.adoptImports(_alice);
      file.writeAsBytesSync(bytes);
      for (final f in Directory('${dir.path}/$name').listSync()) {
        if (f.path.contains('index')) f.deleteSync();
      }
      return phone(name);
    }

    test('finishes one that was stopped halfway', () async {
      for (final edited in [false, true]) {
        final store = await stopped('$edited', edited: edited);
        expect(store.unsyncedRuns, hasLength(2));
        final api = await signIn(_alice);
        server.rows.clear();
        await store.adoptImports(_alice);
        final id = restoredCopyId(_alice, _original);
        final outcome = await api.saveRunsBatch(store.unsyncedRuns);
        expect(outcome.failedIds, isEmpty);
        expect(server.rows.keys, {id});
        expect(store.summaryRuns.single.id, id);
        expect('${server.rows[id]}',
            edited ? contains('With Sam') : isNot(contains('With Sam')));
      }
    });

    test('keeps an edit made to the old copy after the stop', () async {
      final store = await stopped('a');
      await store.update(titled(read(), 'With Sam'));
      await store.adoptImports(_alice);
      final left = store.unsyncedRuns.single;
      expect(left.id, restoredCopyId(_alice, _original));
      expect(left.metadata!['title'], 'With Sam');
      final reopened = await phone('a');
      expect(reopened.unsyncedRuns.single.metadata!['title'], 'With Sam');
    });

    test('two copies edited apart are both kept, and neither blocks the rest',
        () async {
      final store = await stopped('a');
      final id = restoredCopyId(_alice, _original);
      await store.update(titled((await store.runById(id))!, 'New'));
      await store.update(titled(read(), 'Old'));
      await store.save(Run(
        id: '99999999-9999-4999-8999-999999999999',
        startedAt: DateTime.utc(2026, 7, 1),
        duration: const Duration(minutes: 9),
        distanceMetres: 2000,
        track: const [],
        source: RunSource.app,
      ));
      await store.adoptImports(_alice);
      expect(store.unsyncedRuns, hasLength(3));
      final api = await signIn(_alice);
      final first = await api.saveRunsBatch(store.unsyncedRuns);
      expect(first.retryable, hasLength(1));
      expect(server.rows, hasLength(2));
      await store.markManySynced([
        for (final r in store.unsyncedRuns)
          if (!first.failedIds.contains(r.id)) r,
      ]);
      final waiting = store.unsyncedRuns.single.id;
      final second = await api.saveRunsBatch(store.unsyncedRuns);
      await store.yieldToStored(second.alreadyStored,
          owner: _alice,
          holdsMore: second.holdsMore,
          inTrash: second.inTrash);
      expect(store.blockedReason(waiting), RunPushBlockReason.alreadyInAccount);
      expect(server.rows, hasLength(2));
    });

    test('takes up many with one write of the index', () async {
      final csv = StringBuffer('id,started_at,distance_m,duration_s\n');
      for (var i = 0; i < 40; i++) {
        final at = DateTime.utc(2024).add(Duration(hours: i * 9));
        csv.writeln('22222222-2222-4222-8222-${'$i'.padLeft(12, '0')},'
            '${at.toIso8601String()},5000,1800');
      }
      final store = await phone('a');
      for (final r in CsvRunImporter.parse('$csv').runs) {
        await store.save(r);
      }
      var told = 0;
      store.addListener(() => told++);
      await store.adoptImports(_alice);
      expect(told, 1);
      expect(store.unsyncedRuns, hasLength(40));
      expect((await phone('a')).unsyncedRuns.map((r) => r.id).toSet(),
          store.unsyncedRuns.map((r) => r.id).toSet());
    });

    test('never opens a file per run at once', () {
      // A phone caps the files an app holds open, and a thousand runs in one
      // Future.wait passed it, so none were taken up.
      final src = File('lib/local_run_store.dart').readAsStringSync();
      final body = src.substring(src.indexOf('Future<void> _writeEncodedRuns('));
      expect(body.substring(0, body.indexOf('\n  }\n')),
          contains('i += kRemoteWriteBatch'));
      expect('_writeEncodedRuns('.allMatches(src), hasLength(3));
      expect('compute(_encodeRunFiles'.allMatches(src), hasLength(1));
    });

    test('keeps an edit, and survives a relaunch', () async {
      final store = await phone('a');
      final run = await store.save(read());
      await store.update(titled(run, 'With Sam'));
      await store.adoptImports(_alice);
      final reopened = await phone('a');
      for (final s in [store, reopened]) {
        final taken = s.unsyncedRuns.single;
        expect(taken.id, restoredCopyId(_alice, _original));
        expect(taken.metadata!['title'], 'With Sam');
        expect(taken.metadata!['edited_here'], isTrue);
      }
    });

    test('leaves a run already uploaded, or another account\'s, alone',
        () async {
      final store = await phone('a');
      await store.markManySynced([await store.save(read())]);
      await store.adoptImports(_alice);
      expect(store.summaryRuns.single.id, read().id);

      final shared = await phone('b')
        ..currentUserIdProvider = () => _alice;
      await shared.save(read());
      shared.currentUserIdProvider = () => _ben;
      await shared.adoptImports(_ben);
      expect(shared.hasRun(read().id), isTrue);
    });
  });
}
