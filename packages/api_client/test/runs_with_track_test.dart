import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// `getRunsWithTrack` has the server leave out runs with no stored track, so
/// the limit counts tracks: read as "the newest N runs, then keep the ones
/// with a track", a history of imports without GPS hid every older track.
///
/// It asks for `id` and `track_url` alone and breaks a tie on the start
/// instant by `id`, as web's `fetchRunsWithTrack` does (decisions § 3298):
/// the rows carry no `metadata` bag, and which of two runs sharing a start
/// instant takes the last place is not the server's choice.
class _FakeHttp extends http.BaseClient {
  final List<http.BaseRequest> requests = [];
  Object body = const <dynamic>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

void main() {
  late _FakeHttp fake;
  late SupabaseClient client;
  late ApiClient api;

  setUp(() async {
    fake = _FakeHttp();
    client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
    await client.auth.setInitialSession(jsonEncode({
      'access_token': 'fake-token',
      'token_type': 'bearer',
      'user': {
        'id': 'runner-1',
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    }));
    api = ApiClient.withClient(client);
  });

  tearDown(() => client.dispose());

  Map<String, String> query() => fake.requests
      .singleWhere((r) => r.url.path.endsWith('/rest/v1/runs'))
      .url
      .queryParameters;

  test('asks for the newest runs that have a track', () async {
    expect(await api.getRunsWithTrack(limit: 250), isEmpty);

    final q = query();
    expect(q['track_url'], 'not.is.null');
    expect(q['user_id'], 'eq.runner-1');
    expect(q['limit'], '250');
  });

  test('selects id and track_url alone', () async {
    await api.getRunsWithTrack(limit: 250);

    expect(query()['select'], 'id,track_url');
  });

  test('orders by start, newest first, then by id', () async {
    await api.getRunsWithTrack(limit: 250);

    expect(query()['order'], 'started_at.desc.nullslast,id.desc.nullslast');
  });

  test('reads rows that carry nothing but id and track_url', () async {
    fake.body = [
      {'id': 'b', 'track_url': 'runner-1/b.json.gz'},
      {'id': 'a', 'track_url': 'runner-1/a.json.gz'},
    ];

    expect(await api.getRunsWithTrack(limit: 250), [
      (id: 'b', trackUrl: 'runner-1/b.json.gz'),
      (id: 'a', trackUrl: 'runner-1/a.json.gz'),
    ]);
  });
}
