import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

const _liveRoute = '11111111-1111-4111-8111-111111111111';
const _goneRoute = '22222222-2222-4222-8222-222222222222';
const _millisRoute = '1760000000123';

/// Plays Postgres for `runs` writes at the http boundary. A statement is
/// atomic: one row naming a malformed or missing route, or a run id in
/// [checkRefused] / [rlsRefused], refuses every row sent with it.
class _FakePostgrest extends http.BaseClient {
  final Set<String> checkRefused = {};
  final Set<String> rlsRefused = {};
  int? statusForAll;
  final List<List<Map<String, dynamic>>> runWrites = [];
  final List<Map<String, dynamic>> landed = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final isRunWrite = request.url.path.endsWith('/rest/v1/runs') &&
        request.method == 'POST';
    if (!isRunWrite) return _json(const <dynamic>[], 200, request);
    final decoded = jsonDecode((request as http.Request).body);
    final rows = [
      for (final r in decoded is List ? decoded : [decoded])
        Map<String, dynamic>.from(r as Map),
    ];
    runWrites.add(rows);
    final status = statusForAll;
    if (status != null) {
      return _json({'code': 'PGRST000', 'message': 'down'}, status, request);
    }
    for (final row in rows) {
      final route = row['route_id'];
      if (route == _millisRoute) {
        return _json({
          'code': '22P02',
          'details': null,
          'hint': null,
          'message': 'invalid input syntax for type uuid: "$route"',
        }, 400, request);
      }
    }
    for (final row in rows) {
      if (checkRefused.contains(row['id'])) {
        return _json({
          'code': '23514',
          'details': null,
          'hint': null,
          'message': 'new row for relation "runs" violates check constraint '
              '"runs_distance_m_check"',
        }, 400, request);
      }
      if (rlsRefused.contains(row['id'])) {
        return _json({
          'code': '42501',
          'details': null,
          'hint': null,
          'message': 'new row violates row-level security policy for table '
              '"runs"',
        }, 403, request);
      }
      final route = row['route_id'];
      if (route != null && route != _liveRoute) {
        return _json({
          'code': '23503',
          'details': 'Key (route_id)=($route) is not present in table '
              '"routes".',
          'hint': null,
          'message': 'insert or update on table "runs" violates foreign key '
              'constraint "runs_route_id_fkey"',
        }, 409, request);
      }
    }
    landed.addAll(rows);
    return _json(const <dynamic>[], 201, request);
  }

  static http.StreamedResponse _json(
          Object payload, int status, http.BaseRequest request) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(payload))),
        status,
        headers: {'content-type': 'application/json'},
        request: request,
      );
}

Run _run(String id, {String? routeId, String? externalId}) => Run(
      id: id,
      startedAt: DateTime.utc(2026, 12, 1, 7),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      routeId: routeId,
      source: RunSource.app,
      externalId: externalId,
    );

void main() {
  late _FakePostgrest fake;
  late SupabaseClient client;
  late ApiClient api;
  late List<(String, String)> dropped;

  setUp(() async {
    fake = _FakePostgrest();
    client = SupabaseClient(
      'http://127.0.0.1:24321',
      'test-anon-key',
      httpClient: fake,
    );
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
    dropped = [];
    ApiClient.onRunRouteLinkDropped = (run, route) => dropped.add((run, route));
  });

  tearDown(() {
    ApiClient.onRunRouteLinkDropped = null;
    client.dispose();
  });

  for (final (label, routeId) in [
    ('a deleted route', _goneRoute),
    ('a route id that is not a uuid', _millisRoute),
  ]) {
    test('saveRun lands a run that followed $label, without the link',
        () async {
      await api.saveRun(_run('run-1', routeId: routeId));

      expect(fake.landed.single['id'], 'run-1');
      expect(fake.landed.single['distance_m'], 5000);
      expect(fake.landed.single.containsKey('route_id'), isFalse);
      expect(dropped, [('run-1', routeId)]);
    });
  }

  test('a live route keeps its link and costs one request', () async {
    await api.saveRun(_run('run-1', routeId: _liveRoute));

    expect(fake.runWrites, hasLength(1));
    expect(fake.landed.single['route_id'], _liveRoute);
    expect(dropped, isEmpty);
  });

  test('a batch loses only the dead links, and every run lands once',
      () async {
    final outcome = await api.saveRunsBatch([
      _run('plain'),
      _run('millis', routeId: _millisRoute),
      _run('live', routeId: _liveRoute),
      _run('gone', routeId: _goneRoute),
      _run('imported', routeId: _goneRoute, externalId: 'strava:1'),
    ]);

    expect(outcome.isEmpty, isTrue);
    final byId = {for (final r in fake.landed) r['id']: r};
    expect(fake.landed, hasLength(5));
    expect(byId['live']!['route_id'], _liveRoute);
    for (final id in ['plain', 'millis', 'gone', 'imported']) {
      expect(byId[id]!.containsKey('route_id'), isFalse, reason: id);
    }
    expect(dropped, hasLength(3));
  });

  test('a run refused for another reason fails alone and is reported',
      () async {
    fake.checkRefused.add('bad');
    fake.rlsRefused.add('not-mine');

    final outcome = await api.saveRunsBatch([
      for (var i = 0; i < 9; i++) _run('ok-$i', routeId: _liveRoute),
      _run('bad', routeId: _liveRoute),
      _run('not-mine'),
    ]);

    expect(outcome.retryable, {'bad', 'not-mine'});
    expect(outcome.blocked, isEmpty);
    expect(fake.landed.map((r) => r['id']).toSet(),
        {for (var i = 0; i < 9; i++) 'ok-$i'});
    expect(fake.landed.every((r) => r['route_id'] == _liveRoute), isTrue);
    expect(dropped, isEmpty);
  });

  test('a refusal of every run is still thrown', () async {
    fake.checkRefused.addAll(['a', 'b']);
    await expectLater(
      api.saveRunsBatch([_run('a'), _run('b')]),
      throwsA(isA<PostgrestException>().having((e) => e.code, 'code', '23514')),
    );
  });

  test('a server outage is thrown once and never retried row by row',
      () async {
    fake.statusForAll = 400;
    await expectLater(
      api.saveRunsBatch([_run('a', routeId: _goneRoute), _run('b')]),
      throwsA(isA<PostgrestException>()),
    );
    expect(fake.runWrites, hasLength(1));
    expect(dropped, isEmpty);
  });

  test('a listener that throws cannot fail the save', () async {
    ApiClient.onRunRouteLinkDropped = (_, _) => throw StateError('listener');
    await api.saveRun(_run('run-1', routeId: _goneRoute));
    expect(fake.landed, hasLength(1));
  });
}
