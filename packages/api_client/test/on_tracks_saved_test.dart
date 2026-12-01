import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// `ApiClient.onTracksSaved` (decisions § 2670) fires once a save has landed,
/// with exactly the runs whose tracks that call uploaded, and a listener that
/// throws never fails the save.
class _FakeBackend extends http.BaseClient {
  final List<String> events = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    if (path.contains('/storage/v1/object/')) {
      if (path.contains('fail')) {
        return _json({'statusCode': '500', 'error': 'x', 'message': 'boom'}, 500, request);
      }
      events.add('upload ${path.split('/').last}');
      return _json({'Key': path}, 200, request);
    }
    if (path.endsWith('/rest/v1/runs') && request.method == 'POST') {
      final decoded = jsonDecode((request as http.Request).body);
      for (final r in decoded is List ? decoded : [decoded]) {
        events.add('row ${(r as Map)['id']}');
      }
      return _json(const <dynamic>[], 201, request);
    }
    return _json(const <dynamic>[], 200, request);
  }

  static http.StreamedResponse _json(Object payload, int status, http.BaseRequest request) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(payload))),
        status,
        headers: {'content-type': 'application/json'},
        request: request,
      );
}

Run _run(String id, {bool track = true}) => Run(
      id: id,
      startedAt: DateTime.utc(2026, 11, 30, 9),
      duration: const Duration(minutes: 20),
      distanceMetres: 5000,
      track: track
          ? [
              Waypoint(lat: 37.5, lng: -77.5, timestamp: DateTime.utc(2026, 11, 30, 9)),
              Waypoint(lat: 37.501, lng: -77.5, timestamp: DateTime.utc(2026, 11, 30, 9, 0, 30)),
            ]
          : const [],
      source: RunSource.app,
    );

void main() {
  late _FakeBackend fake;
  late SupabaseClient client;
  late ApiClient api;

  setUp(() async {
    fake = _FakeBackend();
    client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key', httpClient: fake);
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

  tearDown(() {
    ApiClient.onTracksSaved = null;
    client.dispose();
  });

  test('saveRun reports its uploaded run after the row lands', () async {
    final seen = <List<String>>[];
    ApiClient.onTracksSaved = (runs) {
      fake.events.add('listener');
      seen.add([for (final r in runs) r.id]);
    };
    await api.saveRun(_run('a'));
    expect(seen, [
      ['a'],
    ]);
    expect(fake.events, ['upload a.json.gz', 'row a', 'listener']);
  });

  test('saveRun without a track reports nothing', () async {
    var calls = 0;
    ApiClient.onTracksSaved = (_) => calls++;
    await api.saveRun(_run('a', track: false));
    expect(calls, 0);
  });

  test('saveRunsBatch reports only the runs whose upload succeeded', () async {
    final seen = <String>[];
    ApiClient.onTracksSaved = (runs) => seen.addAll(runs.map((r) => r.id));
    await api.saveRunsBatch([_run('a'), _run('fail-b'), _run('c', track: false)]);
    expect(seen, ['a']);
  });

  test('a throwing listener does not fail the save', () async {
    ApiClient.onTracksSaved = (_) => throw StateError('listener bug');
    await api.saveRun(_run('a'));
    expect(fake.events, contains('row a'));
  });
}
