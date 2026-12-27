import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

const _off = {'code': '0A000', 'message': 'recently deleted is not switched on'};

/// An account with runs in Recently deleted: it skips their rows without an
/// error and refuses their files (decisions § 3224).
class _FakeServer extends http.BaseClient {
  final trashed = <String>{};
  final trashedExternalIds = <String>{};
  final goneOnStrava = <String>{};
  final stored = <String>{};
  final asked = <String>[];
  final files = <String>{};
  bool runsDown = false;
  bool switchedOff = false;
  bool trashDown = false;
  bool storageDown = false;
  bool storageLost = false;
  Object? restoreAnswer = 'restored';

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    final name = path.split('/').last;
    if (path.contains('/storage/')) {
      if (storageLost) throw const SocketException('lost');
      if (storageDown) {
        return _json({'statusCode': '503', 'message': 'down'}, 503, request);
      }
      if (request.method == 'DELETE') {
        final names = jsonDecode((request as http.Request).body)['prefixes'];
        files.removeAll((names as List)
            .where((n) => !trashed.any((n as String).contains)));
        return _json(const <Object>[], 200, request);
      }
      final refused = trashed.any(path.contains);
      if (!refused) files.add(path.split('/object/runs/').last);
      return refused
          ? _json({'statusCode': '403', 'message': 'refused'}, 400, request)
          : _json({'Key': path, 'Id': '1'}, 200, request);
    }
    if (path.endsWith('/rpc/save_imported_runs')) {
      return _json(const {'code': 'PGRST202', 'message': 'no such function'}, 404, request);
    }
    if (path.contains('/rpc/')) {
      asked.add(name);
      if (trashDown) return _json(const {'message': 'down'}, 500, request);
      if (switchedOff) return _json(_off, 400, request);
      if (name == 'restore_deleted_item') {
        return _json(restoreAnswer, 200, request);
      }
      if (name == 'move_to_trash') return _json('not_found', 200, request);
      final before = request.url.queryParameters['p_before'];
      final limit = int.parse(request.url.queryParameters['p_limit']!);
      final from = before == null ? 0 : int.parse(before) + 1;
      final rows = [
        for (final (i, id) in trashed.indexed)
          {'item_kind': 'run', 'item_id': id, 'deleted_at': '$i'},
      ];
      return _json(rows.skip(from).take(limit).toList(), 200, request);
    }
    if (name == 'run_deletions') {
      final q = request.url.queryParameters;
      asked.add('$name ${q['gone_on_strava']} ${q['user_id']}');
      return _json([
        for (final id in goneOnStrava)
          if ((q['run_id'] ?? '').contains(id)) {'run_id': id},
      ], 200, request);
    }
    if (name != 'runs') return _json(const <Object>[], 200, request);
    if (runsDown && request.method != 'GET') {
      return _json(const {'message': 'down'}, 503, request);
    }
    if (request.method == 'GET') {
      final ids = request.url.queryParameters['id'] ?? '';
      return _json([
        for (final id in stored)
          if (ids.contains(id)) {'id': id, 'user_id': 'user-1'},
      ], 200, request);
    }
    final body = jsonDecode((request as http.Request).body);
    final landed = [
      for (final r in body is List ? body : [body])
        if (!trashed.contains(r['id']) &&
            !goneOnStrava.contains(r['id']) &&
            !trashedExternalIds.contains(r['external_id']))
          {'id': r['id'] as String},
    ];
    stored.addAll(landed.map((r) => r['id']!));
    return _json(landed, 201, request);
  }

  static http.StreamedResponse _json(
          Object? body, int status, http.BaseRequest request) =>
      http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), status,
          headers: {'content-type': 'application/json'}, request: request);
}

Run _run(
  String id, {
  RunSource source = RunSource.app,
  String? externalId,
  bool map = false,
  Map<String, dynamic>? metadata,
}) =>
    Run(
      id: id,
      startedAt: DateTime.utc(2026, 4, 9, 7),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      track: [
        if (map) const Waypoint(lat: 1, lng: 2),
        if (map) const Waypoint(lat: 1.1, lng: 2),
      ],
      source: source,
      externalId: externalId,
      metadata: metadata,
    );

void main() {
  late _FakeServer fake;
  late ApiClient api;

  setUp(() async {
    fake = _FakeServer();
    final client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
    addTearDown(client.dispose);
    await client.auth.setInitialSession(jsonEncode({
      'access_token': 'fake-token',
      'token_type': 'bearer',
      'user': {
        'id': 'user-1',
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    }));
    api = ApiClient.withClient(client);
  });

  test('a recorded run in the trash is parked for the runner, not called saved',
      () async {
    fake.trashed.add('gone');
    final out = await api.saveRunsBatch([_run('gone'), _run('here')]);
    expect(out.blocked, {'gone': RunPushBlockReason.deletedElsewhere});
    expect(out.failedIds, {'gone'});
    expect(fake.stored, {'here'});
  });

  test('its refused map is not a failure to try again', () async {
    fake.trashed.add('gone');
    final out =
        await api.saveRunsBatch([_run('gone', map: true), _run('here')]);
    expect(out.retryable, isEmpty);
    expect(out.trackFailed, isEmpty);
    expect(out.blocked, {'gone': RunPushBlockReason.deletedElsewhere});
  });

  test('a lone run with a map is parked too, though its map is all that was '
      'sent', () async {
    fake.trashed.addAll(['gone', 'import']);
    var out = await api.saveRunsBatch([_run('gone', map: true)]);
    expect(out.blocked, {'gone': RunPushBlockReason.deletedElsewhere});
    expect(out.retryable, isEmpty);
    expect(out.interruptedBy, isNull);

    out = await api.saveImportedRuns([
      _run('import', source: RunSource.strava, externalId: 'strava:7', map: true)
    ]);
    expect(out.inTrash, {'import'});
    expect(out.retryable, isEmpty);
    expect(out.interruptedBy, isNull);
    expect(fake.stored, isEmpty);
  });

  test('an import edited here, alone with its map and itself deleted, is parked '
      'to keep or delete', () async {
    fake.trashed.add('gone');
    final out = await api.saveRunsBatch([
      _run('gone',
          source: RunSource.strava,
          externalId: 'strava:6',
          map: true,
          metadata: {MetadataKeys.editedHere: true}),
    ]);
    expect(out.blocked, {'gone': RunPushBlockReason.deletedElsewhere});
    expect(out.retryable, isEmpty);
  });

  // Decisions § 3425.
  test('a run removed because of Strava is parked, not sent on every sync',
      () async {
    fake.goneOnStrava.add('gone');
    final out = await api.saveRunsBatch([
      _run('gone', source: RunSource.strava, externalId: 'strava:6'),
      _run('here'),
    ]);
    expect(out.blocked, {'gone': RunPushBlockReason.deletedElsewhere});
    expect(out.retryable, isEmpty);
    expect(out.inTrash, isEmpty);
    expect(fake.stored, {'here'});
    expect(fake.asked, contains('run_deletions eq.true eq.user-1'));
  });

  test('runs that never came from Strava cost no question about it', () async {
    await api.saveRunsBatch([_run('here')]);
    expect(fake.asked.where((a) => a.startsWith('run_deletions')), isEmpty);
  });

  test('a lone run whose map Storage refuses for another reason is counted as '
      'one, to try again', () async {
    fake.storageDown = true;
    for (final trashDown in [false, true]) {
      fake.trashDown = trashDown;
      final out = await api.saveRunsBatch([_run('own', map: true)]);
      expect(out.retryable, {'own'});
      expect(out.trackFailed, {'own'});
      expect(out.blocked, isEmpty);
      expect(out.interruptedBy, isNull);
    }
    expect(fake.stored, isEmpty);
  });

  test('a lost connection is what a push of maps says stopped it', () async {
    fake.storageLost = true;
    final out = await api.saveRunsBatch([_run('own', map: true)]);
    expect(out.retryable, {'own'});
    expect('${out.interruptedBy}', contains('SocketException'));
  });

  test('an import is given up, by its id or its external id', () async {
    fake
      ..trashed.add('gone')
      ..trashedExternalIds.add('strava:7');
    for (final push in [api.saveRunsBatch, api.saveImportedRuns]) {
      final out = await push([
        _run('gone', source: RunSource.strava, externalId: 'strava:6'),
        _run('again', source: RunSource.strava, externalId: 'strava:7'),
        _run('new', source: RunSource.strava, externalId: 'strava:8'),
      ]);
      expect(out.inTrash, {'gone', 'again'});
      expect(out.alreadyStored.keys, containsAll(['gone', 'again']));
      expect(out.failedIds, isEmpty);
    }
  });

  test('the map of a run skipped for its external id is taken back, and no '
      'other run\'s', () async {
    fake
      ..trashed.add('other')
      ..trashedExternalIds.add('strava:7');
    for (final push in [api.saveRunsBatch, api.saveImportedRuns]) {
      await push([
        _run('again',
            source: RunSource.strava, externalId: 'strava:7', map: true),
        _run('new', source: RunSource.strava, externalId: 'strava:8', map: true),
      ]);
      expect(fake.files, {'user-1/new.json.gz'});
    }
  });

  test('files are taken back only for a run the account does not hold',
      () async {
    fake
      ..trashed.add('gone')
      ..stored.add('here')
      ..files.addAll([
        'user-1/gone.json.gz',
        'user-1/here.json.gz',
        'user-1/never.json.gz',
        'user-1/never.hr.json.gz',
      ]);
    await api.removeFilesWithoutRun(['gone', 'here', 'never']);
    expect(fake.files, {'user-1/gone.json.gz', 'user-1/here.json.gz'});
  });

  test('a kept run sends its map again after it was taken back', () async {
    fake.runsDown = true;
    await expectLater(
        api.saveRunsBatch([_run('a', map: true)]), throwsA(anything));
    expect(fake.files, {'user-1/a.json.gz'});
    await api.removeFilesWithoutRun(['a']);
    expect(fake.files, isEmpty);
    fake.runsDown = false;
    await api.saveRunsBatch([_run('a', map: true)]);
    expect(fake.files, {'user-1/a.json.gz'});
  });

  test('with nothing deleted, or the switch off, a push is as before',
      () async {
    for (final off in [false, true]) {
      fake.switchedOff = off;
      final out = await api.saveRunsBatch([_run('here$off')]);
      expect(out.isEmpty, isTrue);
      expect(out.alreadyStored, isEmpty);
    }
  });

  test('when the trash cannot be read, a run the account does not show waits',
      () async {
    fake
      ..trashDown = true
      ..trashed.add('gone');
    final out = await api.saveRunsBatch([_run('gone'), _run('here')]);
    expect(out.retryable, {'gone'});
    expect(out.unconfirmed, {'gone'});
    expect(out.blocked, isEmpty);
  });

  test('an import edited here and itself deleted is parked to keep or delete',
      () async {
    fake.trashed.add('gone');
    final out = await api.saveRunsBatch([
      _run('gone',
          source: RunSource.strava,
          externalId: 'strava:6',
          metadata: const {'edited_here': true}),
      _run('here'),
    ]);
    expect(out.blocked, {'gone': RunPushBlockReason.deletedElsewhere});
    expect(out.alreadyStored, isEmpty);
    expect(out.inTrash, isEmpty);
  });

  test('the trashed runs are read past one page', () async {
    fake.trashed.addAll([for (var i = 0; i < 201; i++) 'r$i']);
    expect(await api.trashedRunIds(), hasLength(201));
    fake.switchedOff = true;
    expect(await api.trashedRunIds(), isEmpty);
  });

  test('a skipped row is told from a saved one', () async {
    fake.trashed.add('gone');
    expect(await api.upsertRunRowRaw({'id': 'gone'}), isFalse);
    expect(await api.upsertRunRowRaw({'id': 'here'}), isTrue);
  });

  test('restoring a run says whether it is back', () async {
    expect(await api.restoreTrashedRun('a'), isTrue);
    fake.restoreAnswer = 'already_restored';
    expect(await api.restoreTrashedRun('a'), isTrue);
    fake.restoreAnswer = 'not_found';
    expect(await api.restoreTrashedRun('a'), isFalse);
    fake.restoreAnswer = 'conflict';
    await expectLater(api.restoreTrashedRun('a'), throwsFormatException);
    fake.switchedOff = true;
    expect(await api.restoreTrashedRun('a'), isFalse);
  });

  test('the runs switch is asked by a move that can move nothing', () async {
    expect(await api.recentlyDeletedRunsOn(), isTrue);
    fake.switchedOff = true;
    expect(await api.recentlyDeletedRunsOn(), isFalse);
    expect(fake.asked, ['move_to_trash', 'move_to_trash']);
  });
}
