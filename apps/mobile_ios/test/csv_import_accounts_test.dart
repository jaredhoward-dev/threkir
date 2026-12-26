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
  late String user;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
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
    for (final r in sent) {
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
        owner: user, holdsMore: outcome.holdsMore);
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

  group('taking up a run read signed out', () {
    Run read() => CsvRunImporter.parse(_csv).runs.single;

    test('keeps an edit, and survives a relaunch', () async {
      final store = await phone('a');
      final run = await store.save(read());
      await store.update(Run(
        id: run.id,
        startedAt: run.startedAt,
        duration: run.duration,
        distanceMetres: run.distanceMetres,
        track: run.track,
        source: run.source,
        externalId: run.externalId,
        metadata: {...run.metadata!, 'title': 'With Sam'},
      ));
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
