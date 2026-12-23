import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// An import skips a run the account already has from another source, even
/// when this phone has never seen it (decisions § 3209).
class _FakeServer extends http.BaseClient {
  final List<Map<String, dynamic>> held = [];
  final List<Uri> windows = [];
  final List<String> writes = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final isRuns = request.url.path.endsWith('/rest/v1/runs');
    if (isRuns && request.method == 'GET') {
      if (!request.url.queryParametersAll.containsKey('started_at')) {
        return _json(const <Object>[], request);
      }
      windows.add(request.url);
      return _json(held, request);
    }
    if (isRuns) writes.add((request as http.Request).body);
    return _json(const <Object>[], request);
  }

  static http.StreamedResponse _json(Object body, http.BaseRequest request) =>
      http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), 200,
          headers: {'content-type': 'application/json'}, request: request);
}

Run _run(String id, DateTime startedAt, {double metres = 5000}) => Run(
      id: id,
      startedAt: startedAt,
      duration: const Duration(minutes: 30),
      distanceMetres: metres,
      track: const [],
      source: RunSource.healthconnect,
      externalId: 'healthconnect:$id',
    );

void main() {
  late _FakeServer fake;
  late SupabaseClient client;
  late ApiClient api;
  final seven = DateTime.utc(2026, 4, 9, 7);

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

  Map<String, dynamic> row(String id, String startedAt, num metres) =>
      {'id': id, 'started_at': startedAt, 'distance_m': metres};

  test('the same run from Strava, seconds and metres apart, is left alone',
      () async {
    fake.held.add(row('strava-row', '2026-04-09T07:01:30+00:00', 5060));
    final outcome = await api.saveImportedRuns([_run('phone-1', seven)]);
    expect(outcome.alreadyStored, {'phone-1': 'strava-row'});
    expect(outcome.failedIds, isEmpty);
    expect(fake.writes, isEmpty);
  });

  test('a run minutes later, or of another length, is a run of its own',
      () async {
    fake.held.addAll([
      row('earlier', '2026-04-09T06:55:00+00:00', 5000),
      row('longer', '2026-04-09T07:00:30+00:00', 8000),
    ]);
    final outcome = await api.saveImportedRuns([_run('phone-1', seven)]);
    expect(outcome.alreadyStored, isEmpty);
    expect(fake.writes.single, contains('phone-1'));
  });

  test('its own row, from a push whose answer was lost, is not another run',
      () async {
    fake.held.addAll([
      row('phone-1', '2026-04-09T07:00:00+00:00', 5000),
      row('other', '2026-04-09T07:00:10+00:00', 5000),
    ]);
    final outcome = await api.saveImportedRuns([_run('phone-1', seven)]);
    expect(outcome.alreadyStored, isEmpty);
  });

  test('only the stretch of history the batch covers is read', () async {
    await api.saveImportedRuns([
      _run('phone-2', seven.add(const Duration(days: 2))),
      _run('phone-1', seven),
    ]);
    expect(fake.windows.first.queryParametersAll['started_at'], [
      'gte.2026-04-09T06:57:00.000Z',
      'lte.2026-04-11T07:03:00.000Z',
    ]);
  });
}
