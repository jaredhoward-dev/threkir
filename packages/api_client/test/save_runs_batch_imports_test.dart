import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// An import whose first push was put off goes up through the ordinary batch,
/// which compares it with the account like the import's own push did
/// (decisions § 3211).
class _FakeServer extends http.BaseClient {
  final List<Map<String, dynamic>> held = [];
  final List<Map<String, dynamic>> sent = [];
  final Set<String> trash = {};

  /// What the list says of a deleted run besides its id.
  Map<String, Object?> deleted = const {};
  final Set<String> events = {};
  bool trashFails = false;
  bool readsFail = false;

  /// Only the question which runs the account holds, before files are removed.
  bool ownersFail = false;
  bool writesFail = false;
  int reads = 0;
  final Set<String> files = {};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.contains('/storage/')) {
      if (request.method == 'DELETE') {
        final names = jsonDecode((request as http.Request).body)['prefixes'];
        files.removeAll(names as List);
        return _json(const <Object>[], 200, request);
      }
      files.add(request.url.path.split('/object/runs/').last);
      return _json(const {'Key': 'k', 'Id': '1'}, 200, request);
    }
    if (request.url.path.endsWith('/rpc/list_deleted_items')) {
      if (trashFails) return _json({'message': 'down'}, 403, request);
      return _json([
        for (final id in trash)
          {
            'item_kind': 'run',
            'item_id': id,
            'deleted_at': '2026-12-20T00:00:00Z',
            ...deleted,
          },
      ], 200, request);
    }
    // An older database, so these also hold for the write it falls back to.
    if (request.url.path.endsWith('/rpc/save_imported_runs')) {
      return _json(const {'code': 'PGRST202', 'message': 'no such function'}, 404, request);
    }
    if (request.url.path.endsWith('/rest/v1/events')) {
      return _json([for (final id in events) {'id': id}], 200, request);
    }
    if (!request.url.path.endsWith('/rest/v1/runs')) {
      return _json(const <Object>[], 200, request);
    }
    if (request.method != 'GET') {
      if (writesFail) return _json({'message': 'down'}, 403, request);
      final body = jsonDecode((request as http.Request).body);
      sent.addAll([
        for (final r in body is List ? body : [body]) r as Map<String, dynamic>,
      ]);
      return _json(const <Object>[], 201, request);
    }
    reads++;
    if (readsFail) return _json({'message': 'down'}, 403, request);
    final asked = request.url.queryParametersAll;
    if (ownersFail && asked['select']!.single.contains('user_id')) {
      return _json({'message': 'down'}, 403, request);
    }
    bool named(String column, Object? value) =>
        !(asked[column]?.any((f) => f.startsWith('in.')) ?? false) ||
        asked[column]!.any((f) => value != null && f.contains('$value'));
    return _json([
      for (final r in held)
        if (named('id', r['id']) && named('external_id', r['external_id'])) r,
    ], 200, request);
  }

  static http.StreamedResponse _json(
          Object body, int status, http.BaseRequest request) =>
      http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), status,
          headers: {'content-type': 'application/json'}, request: request);
}

/// What the phone keeps past a restart.
class _KeptMaps implements SentMaps {
  final kept = <String>{};
  bool broken = false;

  @override
  Future<void> sent(String userId, String runId) async {
    if (broken) throw StateError('disk full');
    kept.add('$userId/$runId');
  }

  @override
  Future<Set<String>> sentBy(String userId) async {
    if (broken) throw StateError('unreadable');
    return {
      for (final k in kept)
        if (k.startsWith('$userId/')) k.substring(userId.length + 1),
    };
  }

  @override
  Future<void> settled(String userId, Iterable<String> runIds) async =>
      kept.removeAll([for (final id in runIds) '$userId/$id']);
}

final _seven = DateTime.utc(2026, 4, 9, 7);

Run _run(
  String id, {
  RunSource source = RunSource.healthconnect,
  String? externalId,
  Map<String, dynamic>? metadata,
  List<Waypoint> track = const [],
}) =>
    Run(
      id: id,
      startedAt: _seven,
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      track: track,
      source: source,
      externalId: externalId,
      metadata: metadata,
    );

Map<String, dynamic> _row(String id,
        {String? externalId, String? restoredAt}) =>
    {
      'id': id,
      'external_id': externalId,
      'started_at': '2026-04-09T07:01:30+00:00',
      'distance_m': 5060,
      'restored_at': restoredAt,
    };

void main() {
  late _FakeServer fake;
  late SupabaseClient client;
  late ApiClient api;

  setUp(() async {
    fake = _FakeServer();
    client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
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
  tearDown(() => client.dispose());

  List<Object?> sentIds() => [for (final r in fake.sent) r['id']];

  for (final (what, run) in [
    ('Health Connect', _run('here', externalId: 'healthconnect:1')),
    ('HealthKit', _run('here', source: RunSource.healthkit)),
    (
      'CSV',
      _run('here',
          source: RunSource.app, metadata: const {'imported_from': 'csv'})
    ),
    (
      'restored',
      _run('here',
          source: RunSource.app,
          metadata: const {'restored_at': '2026-12-23T00:00:00Z'})
    ),
  ]) {
    test('a $what run the account has from another source is not sent',
        () async {
      fake.held.add(_row('there', externalId: 'strava:1'));
      final outcome = await api.saveRunsBatch([run]);
      expect(outcome.alreadyStored, {'here': 'there'});
      expect(outcome.failedIds, isEmpty);
      expect(fake.sent, isEmpty);
    });
  }

  test('a CSV copy saved offline never writes over the run it came from',
      () async {
    fake.held.add({
      ..._row('there'),
      'started_at': '2026-04-09T07:00:00+00:00',
      'distance_m': 5000.4,
      'track_url': 'user-1/there.json.gz',
    });
    final copy = _run('copy',
        source: RunSource.app,
        externalId: 'csv:2026-04-09T07:00:00Z-5000-1800',
        metadata: const {'imported_from': 'csv'});
    for (final push in [api.saveImportedRuns, api.saveRunsBatch]) {
      final outcome = await push([copy]);
      expect(outcome.alreadyStored, {'copy': 'there'});
      expect(outcome.holdsMore, isEmpty);
    }
    expect(fake.sent, isEmpty);
  });

  test('one held under another id by its external id is not sent', () async {
    fake.held.add({
      ..._row('there', externalId: 'healthconnect:1'),
      'started_at': '2020-01-01T00:00:00+00:00',
    });
    final outcome =
        await api.saveRunsBatch([_run('here', externalId: 'healthconnect:1')]);
    expect(outcome.alreadyStored, {'here': 'there'});
    expect(fake.sent, isEmpty);
  });

  group('a copy that holds more than the account\'s row', () {
    const trace = [Waypoint(lat: 1, lng: 2), Waypoint(lat: 1.1, lng: 2.1)];
    final notes = _run('here', metadata: const {'notes': 'Windy'});
    for (final (what, run, row, more) in [
      ('a trace it lacks', _run('here', track: trace), const {}, true),
      (
        'a trace it has too',
        _run('here', track: trace),
        const {'track_url': 'user-1/there.json.gz'},
        false
      ),
      ('notes it lacks', notes, const {}, true),
      ('notes where it has some', notes, const {'notes': 'Hot'}, false),
      ('nothing it lacks', _run('here'), const {}, false),
    ]) {
      test('$what: ${more ? 'said' : 'not said'}', () async {
        fake.held.add({..._row('there'), ...row});
        final outcome = await api.saveRunsBatch([run]);
        expect(outcome.alreadyStored, {'here': 'there'});
        expect(outcome.holdsMore, more ? {'here'} : isEmpty);
        expect(fake.sent, isEmpty);
        expect((await api.saveImportedRuns([run])).holdsMore,
            outcome.holdsMore);
      });
    }

    test('is said of one matched by its external id too', () async {
      fake.held.add(_row('there', externalId: 'healthconnect:1'));
      final outcome = await api.saveRunsBatch(
          [_run('here', externalId: 'healthconnect:1', track: trace)]);
      expect(outcome.holdsMore, {'here'});
    });
  });

  test('the map of one the account got from elsewhere after its row failed is '
      'taken back', () async {
    final run = _run('here',
        externalId: 'healthconnect:1',
        track: const [Waypoint(lat: 1, lng: 2), Waypoint(lat: 1.1, lng: 2)]);
    fake.writesFail = true;
    await expectLater(api.saveRunsBatch([run]), throwsA(anything));
    expect(fake.files, {'user-1/here.json.gz'});

    fake
      ..writesFail = false
      ..held.add(_row('there', externalId: 'healthconnect:1'))
      ..files.add('user-1/there.json.gz');
    final out = await api.saveRunsBatch([run]);
    expect(out.alreadyStored, {'here': 'there'});
    expect(fake.files, {'user-1/there.json.gz'});
  });

  // Decisions § 3545.
  group('after a restart,', () {
    late _KeptMaps maps;
    final run = _run('here',
        externalId: 'healthconnect:1',
        track: const [Waypoint(lat: 1, lng: 2), Waypoint(lat: 1.1, lng: 2)]);

    setUp(() => ApiClient.sentMaps = maps = _KeptMaps());
    tearDown(() => ApiClient.sentMaps = null);

    Future<void> sentWithoutItsRow() async {
      fake.writesFail = true;
      await expectLater(api.saveRunsBatch([run]), throwsA(anything));
      fake
        ..writesFail = false
        ..held.add(_row('there', externalId: 'healthconnect:1'))
        ..files.add('user-1/there.json.gz');
      api = ApiClient.withClient(client);
    }

    test('the map of an import given up is still taken back', () async {
      await sentWithoutItsRow();
      expect(maps.kept, {'user-1/here'});
      final out = await api.saveRunsBatch([run]);
      expect(out.alreadyStored, {'here': 'there'});
      expect(fake.files, {'user-1/there.json.gz'});
      expect(maps.kept, isEmpty);
    });

    test('it stays when the account cannot say who holds the run', () async {
      await sentWithoutItsRow();
      fake.ownersFail = true;
      await api.saveRunsBatch([run]);
      expect(fake.files, {'user-1/here.json.gz', 'user-1/there.json.gz'});
      expect(maps.kept, {'user-1/here'});
    });

    test('a file this phone did not send is not touched', () async {
      fake
        ..held.add(_row('there', externalId: 'healthconnect:1'))
        ..files.add('user-1/here.json.gz');
      final out = await api.saveRunsBatch([run]);
      expect(out.alreadyStored, {'here': 'there'});
      expect(fake.files, {'user-1/here.json.gz'});
    });

    test('a saved import leaves no note, and a recorded run never has one',
        () async {
      final recorded = _run('own', source: RunSource.app, track: run.track);
      await api.saveRunsBatch([run]);
      expect(maps.kept, isEmpty);
      fake.writesFail = true;
      await expectLater(api.saveRunsBatch([recorded]), throwsA(anything));
      expect(fake.files, contains('user-1/own.json.gz'));
      expect(maps.kept, isEmpty);
    });

    test('a note that cannot be kept does not hold back the push', () async {
      maps.broken = true;
      final out = await api.saveRunsBatch([run]);
      expect(out.failedIds, isEmpty);
      expect(sentIds(), ['here']);
    });
  });

  test('a run recorded here is never compared', () async {
    fake.held.add(_row('there'));
    final outcome = await api.saveRunsBatch([
      _run('phone', source: RunSource.app),
      _run('wrist', source: RunSource.watch),
    ]);
    expect(outcome.alreadyStored, isEmpty);
    expect(sentIds(), ['phone', 'wrist']);
    expect(fake.reads, 0);
  });

  test('an import the account holds under its own id is updated, however near '
      'another run it is', () async {
    fake.held.addAll([_row('here'), _row('there')]);
    final outcome = await api.saveRunsBatch([_run('here')]);
    expect(outcome.alreadyStored, isEmpty);
    expect(sentIds(), ['here']);
  });

  test('a comparison that fails keeps the imports waiting and sends the rest',
      () async {
    fake.readsFail = true;
    final outcome = await api
        .saveRunsBatch([_run('import'), _run('own', source: RunSource.app)]);
    expect(outcome.retryable, {'import'});
    expect(outcome.uncompared, {'import'});
    expect(outcome.alreadyStored, isEmpty);
    expect(sentIds(), ['own']);
  });

  test('a push that stops after the comparison found a copy keeps both '
      'findings, and what stopped it', () async {
    fake.held.add(_row('there'));
    fake.writesFail = true;
    final outcome = await api
        .saveRunsBatch([_run('import'), _run('own', source: RunSource.app)]);
    expect(outcome.alreadyStored, {'import': 'there'});
    expect(outcome.retryable, {'own'});
    expect(outcome.interruptedBy, isA<PostgrestException>());
    expect(outcome.trackFailed, isEmpty);
  });

  test('with only imports to send, a comparison that fails says they wait',
      () async {
    fake.readsFail = true;
    final outcome = await api.saveRunsBatch([_run('import')]);
    expect(outcome.uncompared, {'import'});
    expect(outcome.retryable, {'import'});
    expect(fake.sent, isEmpty);
  });

  test('a restored run keeps its stamp when the account did not have it, and '
      'loses it when the account did', () async {
    const stamp = {'restored_at': '2026-12-23T00:00:00Z', 'title': 'Loop'};
    Run restored(String id) =>
        _run(id, source: RunSource.app, metadata: stamp);

    await api.saveRunsBatch([restored('new')]);
    expect(fake.sent.single['metadata'], containsPair('restored_at', isNotNull));

    fake.sent.clear();
    fake.held.add(_row('old'));
    await api.saveRunsBatch([restored('old')]);
    final metadata = fake.sent.single['metadata'] as Map;
    expect(metadata, isNot(contains('restored_at')));
    expect(metadata['title'], 'Loop');

    fake.sent.clear();
    fake.held.single['restored_at'] = '2026-12-23T00:00:00Z';
    await api.saveRunsBatch([restored('old')]);
    expect(fake.sent.single['metadata'], contains('restored_at'));
  });

  group('a CSV run knows the id its file gave it', () {
    const original = '22222222-2222-4222-8222-000000000001';
    const copy = 'c1f0f7c2-5d0f-5b0e-9a55-000000000001';
    const event = '77777777-7777-4777-8777-000000000001';
    Run csv([Map<String, dynamic> more = const {}]) => _run(copy,
        source: RunSource.app,
        externalId: 'csv:x',
        metadata: {'imported_from': 'csv', 'exported_run_id': original, ...more});
    // Far from the run in time, so only its id can match.
    Map<String, dynamic> row(String id) =>
        {..._row(id), 'started_at': '2020-01-01T00:00:00Z'};
    final pushes = <String, Future<RunPushOutcome> Function(List<Run>)>{
      'batch': (runs) => api.saveRunsBatch(runs),
      'import': (runs) => api.saveImportedRuns(runs),
    };

    for (final MapEntry(key: how, value: push) in pushes.entries) {
      test('$how: a deleted run does not come back', () async {
        for (final id in [original, copy]) {
          fake.trash
            ..clear()
            ..add(id);
          final outcome = await push([csv()]);
          expect(outcome.inTrash, {copy});
          expect(outcome.alreadyStored, {copy: copy});
          expect(fake.sent, isEmpty);
        }
      });

      test('$how: a run the account still has is not added again', () async {
        fake.held.add(row(original));
        final outcome = await push([csv()]);
        expect(outcome.alreadyStored, {copy: original});
        expect(fake.sent, isEmpty);
      });

      test('$how: the file id and an unseen event stay off the row', () async {
        await push([csv({'event_id': event})]);
        expect(fake.sent.single['id'], copy);
        expect(fake.sent.single['event_id'], isNull);
        expect('${fake.sent.single}', isNot(contains(original)));

        fake.sent.clear();
        fake.events.add(event);
        await push([csv({'event_id': event})]);
        expect(fake.sent.single['event_id'], event);
      });
    }

    for (final MapEntry(key: how, value: push) in pushes.entries) {
      test('$how: a Strava file that names a run finds the copy a restore made',
          () async {
        final restored = restoredCopyId('user-1', original);
        final strava = _run('strava-run',
            externalId: 'strava:1', metadata: {'exported_run_id': original});
        fake.trash.add(restored);
        final deleted = await push([strava]);
        expect(deleted.inTrash, {'strava-run'});

        // The copy is still here, though the run it was made from is deleted.
        fake.trash
          ..clear()
          ..add(original);
        fake.held.add(row(restored));
        final here = await push([strava]);
        expect(here.alreadyStored, {'strava-run': restored});
        expect(here.inTrash, isEmpty);
        expect(fake.sent, isEmpty);
      });
    }

    for (final MapEntry(key: how, value: push) in pushes.entries) {
      Run strava([Map<String, dynamic> more = const {}]) => _run('strava-run',
          source: RunSource.strava,
          externalId: 'strava:1',
          metadata: {'exported_run_id': 'strava:1', ...more});

      test('$how: a file that names no run is a deleted one by its start and '
          'distance', () async {
        fake.trash.add(original);
        for (final (at, metres, same) in [
          ('2026-04-09T07:02:59+00:00', 5200.0, true),
          ('2026-04-09T07:02:59+00:00', 5300.0, false),
          ('2026-04-09T07:03:01+00:00', 5000.0, false),
          ('2026-04-09T07:00:00.4+00:00', 9000.0, true),
          // A database that gives no distance.
          ('2026-04-09T07:00:00.4+00:00', null, true),
          ('2026-04-09T07:01:00+00:00', null, false),
        ]) {
          fake.sent.clear();
          fake.deleted = {'item_date': at, 'distance_m': ?metres};
          final outcome = await push([strava()]);
          expect(fake.sent, hasLength(same ? 0 : 1), reason: '$at $metres');
          if (same) expect(outcome.inTrash, {'strava-run'});
        }
      });

      test('$how: a run that began after the deleted one had ended goes up',
          () async {
        fake.trash.add(original);
        for (final (seconds, same) in [
          (60, false),
          (91, true),
          (0, true),
          // A database that gives no duration.
          (null, true),
        ]) {
          fake.sent.clear();
          fake.deleted = {
            'item_date': '2026-04-09T06:58:30+00:00',
            'distance_m': 5000,
            'duration_s': ?seconds,
          };
          final outcome = await push([strava()]);
          expect(fake.sent, hasLength(same ? 0 : 1), reason: '$seconds s');
          if (same) expect(outcome.inTrash, {'strava-run'});
        }
      });

      test('$how: a near copy of a deleted run goes up when the account has the '
          'run, or the runner asked', () async {
        fake.trash.add(original);
        fake.deleted = const {
          'item_date': '2026-04-09T07:01:00+00:00',
          'distance_m': 5000,
        };
        await push([strava(const {'upload_asked': true})]);
        expect(fake.sent, hasLength(1));

        fake.sent.clear();
        fake.held.add(_row('kept'));
        final held = await push([strava()]);
        expect(held.alreadyStored, {'strava-run': 'kept'});
        expect(held.inTrash, isEmpty);
        expect(fake.sent, isEmpty);
      });
    }

    test('an edited import deleted under its own id is still parked to keep or '
        'delete', () async {
      fake.trash.add('gone');
      fake.deleted = const {
        'item_date': '2026-04-09T07:00:00+00:00',
        'distance_m': 5000,
      };
      final outcome = await api.saveRunsBatch([
        _run('gone',
            source: RunSource.strava,
            externalId: 'strava:1',
            metadata: const {
              'exported_run_id': 'strava:1',
              'edited_here': true,
            }),
      ]);
      expect(outcome.blocked, {'gone': RunPushBlockReason.deletedElsewhere});
      expect(outcome.inTrash, isEmpty);
    });

    test('a copy already on the account is never written over', () async {
      fake.held.add(row(copy));
      final outcome = await api.saveRunsBatch([csv()]);
      expect(outcome.alreadyStored, {copy: copy});
      expect(outcome.inTrash, isEmpty);
      expect(fake.sent, isEmpty);

      final named = await api.saveRunsBatch([csv({'title': 'Mine'})]);
      expect(named.holdsMore, isEmpty,
          reason: 'parked, deleting it would delete the account\'s run');
    });

    test('an edit made here after its answer was lost still goes up', () async {
      fake.held.add(row(copy));
      final outcome = await api
          .saveRunsBatch([csv({'title': 'Mine', 'edited_here': true})]);
      expect(outcome.alreadyStored, isEmpty);
      expect((fake.sent.single['metadata'] as Map)['title'], 'Mine');
    });

    test('it waits while Recently deleted cannot be read', () async {
      fake.trashFails = true;
      final outcome = await api.saveRunsBatch([csv()]);
      expect(outcome.uncompared, {copy});
      expect(fake.sent, isEmpty);
    });

    test('one whose file had no ids is still sent', () async {
      final outcome = await api
          .saveRunsBatch([csv({'exported_run_id': 'csv:x'})]);
      expect(outcome.failedIds, isEmpty);
      expect(fake.sent, hasLength(1));
    });

    test('one read again from a source that names no run is not written over',
        () async {
      fake.held.add(row(copy));
      final outcome = await api
          .saveRunsBatch([csv({'exported_run_id': 'healthconnect:x'})]);
      expect(outcome.alreadyStored, {copy: copy});
      expect(fake.sent, isEmpty);
    });
  });
}
