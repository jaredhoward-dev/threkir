import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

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
  // A connect creates its row before it has tokens, and a disconnect keeps it,
  // so a row alone does not mean connected (decisions § 3179).
  test('a link that is not live is not read as connected', () async {
    final fake = _FakeHttp();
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

    await ApiClient.withClient(client).fetchIntegrations();

    final query = fake.requests
        .singleWhere((r) => r.url.path.endsWith('/rest/v1/integrations'))
        .url
        .queryParameters;
    expect(query['disconnected_at'], 'is.null');
    expect(query['user_id'], 'eq.user-1');
  });
}
