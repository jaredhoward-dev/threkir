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
  int trackUploads = 0;
  final List<http.Request> patches = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final isRunWrite = request.url.path.endsWith('/rest/v1/runs') &&
        request.method == 'POST';
    if (request.url.path.contains('/storage/v1/object/')) {
      trackUploads++;
      return _json({'Key': 'runs/x', 'Id': 'x'}, 200, request);
    }
    if (request.method == 'PATCH') patches.add(request as http.Request);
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
    ApiClient.runRouteLinkWaits = null;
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

  test('a route still to be sent is never named, though the server has a row '
      'under its id', () async {
    ApiClient.runRouteLinkWaits = (route) => route == _liveRoute;

    await api.saveRun(_run('one', routeId: _liveRoute));
    await api.saveRunsBatch([
      _run('two', routeId: _liveRoute),
      _run('plain'),
      _run('three', routeId: _liveRoute),
    ]);

    expect(fake.landed.map((r) => r['id']), ['one', 'two', 'plain', 'three']);
    expect(fake.landed.any((r) => r.containsKey('route_id')), isFalse);
    expect(dropped, [
      for (final id in ['one', 'two', 'three']) (id, _liveRoute),
    ]);
  });

  test('a link made later goes only to the caller\'s run that has none',
      () async {
    await api.linkRunToLandedRoute('run-1', _liveRoute);

    final sent = fake.patches.single;
    expect(jsonDecode(sent.body), {'route_id': _liveRoute});
    expect(sent.url.queryParameters, {
      'id': 'eq.run-1',
      'user_id': 'eq.user-1',
      'route_id': 'is.null',
    });
  });

  test('a check that throws costs the link, never the run', () async {
    ApiClient.runRouteLinkWaits = (_) => throw StateError('store');

    await api.saveRun(_run('one', routeId: _liveRoute));

    expect(fake.landed.single['id'], 'one');
    expect(fake.landed.single.containsKey('route_id'), isFalse);
    expect(dropped, [('one', _liveRoute)]);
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

  test('every run refused is reported, with what refused it', () async {
    fake.checkRefused.add('a');
    fake.rlsRefused.add('b');
    final outcome = await api.saveRunsBatch([_run('a'), _run('b')]);
    expect(outcome.retryable, {'a', 'b'});
    expect(outcome.refused,
        {'a': '23514 runs_distance_m_check', 'b': '42501'});
  });

  test('a hundred refused rows cost a bounded number of requests', () async {
    final ids = [for (var i = 0; i < 100; i++) 'bad-$i'];
    fake.checkRefused.addAll(ids);

    final outcome = await api.saveRunsBatch([for (final id in ids) _run(id)]);

    expect(fake.runWrites.length, 1 + kMaxRefusalProbes);
    expect(outcome.retryable, ids.toSet(), reason: 'no run is dropped');
    expect(outcome.refused.length, greaterThan(20));
    expect(outcome.refused.length, lessThan(100));
    expect(outcome.unsent, ids.toSet().difference(outcome.refused.keys.toSet()));
    expect(outcome.trackFailed, isEmpty);
  });

  test('a few refused rows are all found, and everything else lands',
      () async {
    final bad = {'r-3', 'r-41', 'r-77'};
    fake.checkRefused.addAll(bad);
    final outcome =
        await api.saveRunsBatch([for (var i = 0; i < 100; i++) _run('r-$i')]);
    expect(outcome.refused.keys.toSet(), bad);
    expect(outcome.retryable, bad);
    expect(fake.landed, hasLength(97));
  });

  test('a refused run does not send the same track again, and a changed one '
      'does', () async {
    fake.checkRefused.add('bad');
    Run withTrack(double lat) => Run(
          id: 'bad',
          startedAt: DateTime.utc(2026, 12, 1, 7),
          duration: const Duration(minutes: 30),
          distanceMetres: 5000,
          track: [Waypoint(lat: lat, lng: 20)],
          source: RunSource.app,
        );

    await api.saveRunsBatch([withTrack(10)]);
    await api.saveRunsBatch([withTrack(10)]);
    expect(fake.trackUploads, 1);
    await api.saveRunsBatch([withTrack(11)]);
    expect(fake.trackUploads, 2);

    fake.checkRefused.clear();
    await api.saveRunsBatch([withTrack(11)]);
    expect(fake.trackUploads, 2);
    expect(fake.landed.single['track_url'], 'user-1/bad.json.gz');
    // Landed: the next push of the run stores its track as before.
    await api.saveRunsBatch([withTrack(11)]);
    expect(fake.trackUploads, 3);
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
