import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

class _FakeHttp extends http.BaseClient {
  String body = '[]';
  final List<http.BaseRequest> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    return http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

Future<(ApiClient, _FakeHttp)> _signedIn() async {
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
  return (ApiClient.withClient(client), fake);
}

void main() {
  // A connect creates its row before it has tokens, and a disconnect keeps it,
  // so a row alone does not mean connected (decisions § 3179).
  test('a link that is not live is not read as connected', () async {
    final (api, fake) = await _signedIn();

    await api.fetchIntegrations();

    final query = fake.requests
        .singleWhere((r) => r.url.path.endsWith('/rest/v1/integrations'))
        .url
        .queryParameters;
    expect(query['disconnected_at'], 'is.null');
    expect(query['user_id'], 'eq.user-1');
  });

  // Decisions § 3380.
  test('an unconfirmed revoke is read from the disconnected link only',
      () async {
    final (api, fake) = await _signedIn();

    expect(await api.fetchStravaRevokeUnconfirmed(), isFalse);

    final query = fake.requests.single.url.queryParameters;
    expect(query['user_id'], 'eq.user-1');
    expect(query['provider'], 'eq.strava');
    expect(query['disconnected_at'], 'not.is.null');
    expect(query['revoke_unconfirmed_at'], 'not.is.null');
  });

  test('clearing it writes that column alone, on the runner\'s own link',
      () async {
    final (api, fake) = await _signedIn();

    await api.clearStravaRevokeUnconfirmed();

    final request = fake.requests.single as http.Request;
    expect(request.method, 'PATCH');
    expect(jsonDecode(request.body), {'revoke_unconfirmed_at': null});
    expect(request.url.queryParameters, {
      'user_id': 'eq.user-1',
      'provider': 'eq.strava',
    });
  });

  // Decisions § 3397.
  test('a link Strava ended is read from the runner\'s own row, with its date',
      () async {
    const at = '2026-12-20T10:00:00.123456+00:00';
    final (api, fake) = await _signedIn();
    expect(await api.fetchStravaEnd(), isNull, reason: 'no link');

    fake.body = jsonEncode([
      {
        'disconnected_at': at,
        'disconnected_reason': 'invalid_grant',
        'end_dismissed_for': null,
      }
    ]);
    expect(await api.fetchStravaEnd(), (at: at, heldElsewhere: false));
    expect(fake.requests.last.url.queryParameters, {
      'select': 'disconnected_at,disconnected_reason,end_dismissed_for',
      'user_id': 'eq.user-1',
      'provider': 'eq.strava',
    });
  });

  test('closing its notice names that end and no later one', () async {
    const at = '2026-12-20T10:00:00.123456+00:00';
    final (api, fake) = await _signedIn();

    await api.dismissStravaEnd(at);

    final request = fake.requests.single as http.Request;
    expect(request.method, 'PATCH');
    expect(jsonDecode(request.body), {'end_dismissed_for': at});
    expect(request.url.queryParameters, {
      'user_id': 'eq.user-1',
      'provider': 'eq.strava',
      'disconnected_at': 'eq.$at',
    });
  });
}
