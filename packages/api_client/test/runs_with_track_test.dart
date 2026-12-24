import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// `getRunsWithTrack` has the server leave out runs with no stored track, so
/// the limit counts tracks: read as "the newest N runs, then keep the ones
/// with a track", a history of imports without GPS hid every older track.
class _FakeHttp extends http.BaseClient {
  final List<http.BaseRequest> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    return http.StreamedResponse(
      Stream.value(utf8.encode('[]')),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

void main() {
  test('asks for the newest runs that have a track', () async {
    final fake = _FakeHttp();
    final client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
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
    final api = ApiClient.withClient(client);

    expect(await api.getRunsWithTrack(limit: 250), isEmpty);

    final q = fake.requests
        .singleWhere((r) => r.url.path.endsWith('/rest/v1/runs'))
        .url
        .queryParameters;
    expect(q['track_url'], 'not.is.null');
    expect(q['user_id'], 'eq.runner-1');
    expect(q['order'], 'started_at.desc.nullslast');
    expect(q['limit'], '250');
  });
}
