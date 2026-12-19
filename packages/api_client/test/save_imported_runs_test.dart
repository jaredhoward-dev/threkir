import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// A bulk import adds runs and never writes over one the server holds
/// (decisions § 3019). The fake answers the external-id lookup from [stored]
/// and records every write.
class _FakeServer extends http.BaseClient {
  final Map<String, String> stored = {};
  final List<http.Request> runWrites = [];
  final List<String> uploads = [];
  final List<Map<String, dynamic>> identityRows = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    if (path.contains('/storage/')) {
      uploads.add(path);
      return _json({'Key': path, 'Id': 'x'}, 200, request);
    }
    if (path.endsWith('/rest/v1/runs') && request.method == 'GET') {
      if (request.url.queryParameters['select']!.contains('distance_m')) {
        return _json(
            request.url.queryParameters.containsKey('or')
                ? const <Object>[]
                : identityRows,
            200,
            request);
      }
      return _json([
        for (final e in stored.entries)
          if (request.url.query.contains(Uri.encodeQueryComponent(e.key)))
            {'id': e.value, 'external_id': e.key},
      ], 200, request);
    }
    if (path.endsWith('/rest/v1/runs')) {
      runWrites.add(request as http.Request);
      return _json(const <Object>[], 201, request);
    }
    return _json(const <Object>[], 200, request);
  }

  static http.StreamedResponse _json(
          Object payload, int status, http.BaseRequest request) =>
      http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(payload))),
          status,
          headers: {'content-type': 'application/json'}, request: request);
}

Run _run(String id, String externalId) => Run(
      id: id,
      startedAt: DateTime.utc(2026, 4, 9, 7),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      track: [
        Waypoint(lat: 1, lng: 1, timestamp: DateTime.utc(2026, 4, 9, 7)),
        Waypoint(lat: 1.1, lng: 1, timestamp: DateTime.utc(2026, 4, 9, 8)),
      ],
      source: RunSource.strava,
      externalId: externalId,
      metadata: const {'title': 'From the archive'},
    );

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

  test('a run the server holds under another id is left alone', () async {
    fake.stored['strava:1'] = 'web-id';
    final outcome = await api
        .saveImportedRuns([_run('phone-1', 'strava:1'), _run('phone-2', 'strava:2')]);
    expect(outcome.alreadyStored, {'phone-1': 'web-id'});
    expect(outcome.failedIds, isEmpty);
    final sent = fake.runWrites.map((r) => jsonDecode(r.body)).toList();
    expect(sent.toString(), isNot(contains('phone-1')));
    expect(sent.toString(), contains('phone-2'));
    expect(fake.uploads.where((p) => p.contains('phone-1')), isEmpty);
  });

  test('what is sent adds a row and cannot replace one', () async {
    await api.saveImportedRuns([_run('phone-2', 'strava:2')]);
    final write = fake.runWrites.single;
    expect(write.headers['Prefer'], contains('resolution=ignore-duplicates'));
    expect(write.url.queryParameters['on_conflict'], 'user_id,external_id');
  });

  test('the row says nothing about who may see it, so it is born private',
      () async {
    await api.saveImportedRuns([_run('phone-2', 'strava:2')]);
    final body = jsonDecode(fake.runWrites.single.body);
    final row = (body is List ? body.single : body) as Map<String, dynamic>;
    expect(row.keys, isNot(contains('is_public')));
    expect(row.keys, isNot(contains('followers_only')));
  });

  test('one that landed before its answer was lost is not sent again',
      () async {
    fake.stored['strava:2'] = 'phone-2';
    final outcome = await api.saveImportedRuns([_run('phone-2', 'strava:2')]);
    expect(outcome.alreadyStored, isEmpty);
    expect(outcome.failedIds, isEmpty);
    expect(fake.runWrites, isEmpty);
  });

  test('reports progress as the rows land, for the import screen', () async {
    final seen = <int>[];
    await api.saveImportedRuns(
        [_run('phone-2', 'strava:2'), _run('phone-3', 'strava:3')],
        onProgress: seen.add);
    expect(seen.last, 2);
  });

  test('an ordinary save still updates the row it matches', () async {
    await api.saveRunsBatch([_run('phone-2', 'strava:2')]);
    expect(fake.runWrites.single.headers['Prefer'],
        contains('resolution=merge-duplicates'));
  });

  test('the identities of the runs already there', () async {
    fake.identityRows.add({
      'id': 'a',
      'started_at': '2026-04-09T07:00:00+00:00',
      'distance_m': 5000,
      'external_id': 'strava:1',
    });
    final got = (await api.fetchOwnedRunIdentities()).single;
    expect(got.externalId, 'strava:1');
    expect(got.startedAt, DateTime.utc(2026, 4, 9, 7));
    expect(got.distanceMetres, 5000);
  });

  test('an impossible start time is refused, not rolled over to a real day',
      () async {
    fake.identityRows.add({
      'id': 'a',
      'started_at': '2026-06-31T07:00:00+00:00',
      'distance_m': 5000,
      'external_id': 'strava:1',
    });
    await expectLater(api.fetchOwnedRunIdentities(), throwsFormatException);
  });
}
