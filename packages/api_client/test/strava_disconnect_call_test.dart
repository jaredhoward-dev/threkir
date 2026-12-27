import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// Disconnecting Strava is the function's job: only it can revoke the grant
/// at Strava and drop the tokens from Vault. The phone used to delete the
/// `integrations` row itself, which left both behind. The fake sits at the
/// http boundary; the functions client and ApiClient are real. Mirrors web
/// `disconnectIntegration`.
class _FakeHttp extends http.BaseClient {
  final List<http.Request> requests = [];
  (int, String) answer = (200, '{"ok":true,"strava_deauth":"ok"}');

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request as http.Request);
    final (status, body) = answer;
    return http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      status,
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
  });

  tearDown(() => client.dispose());

  test('Strava posts the disconnect action and leaves the row to the function',
      () async {
    final outcome = await api.disconnectIntegration('strava');

    expect(outcome, DisconnectOutcome.done);
    final call = fake.requests.single;
    expect(call.method, 'POST');
    expect(call.url.path, endsWith('/functions/v1/strava-import'));
    expect(jsonDecode(call.body), {'action': 'disconnect'});
  });

  test('a refusal the screen words throws its reason', () async {
    fake.answer = (401, jsonEncode({'error': 'unauthorized'}));

    await expectLater(
      api.disconnectIntegration('strava'),
      throwsA(isA<StravaConnectFailure>()
          .having((f) => f.reason, 'reason', StravaConnectError.signedOut)
          .having((f) => f.code, 'code', 'unauthorized')),
    );
    expect(fake.requests, hasLength(1));
  });

  test('a revoke Strava did not confirm is reported, not swallowed', () async {
    fake.answer = (200, '{"ok":true,"strava_deauth":"failed"}');

    expect(await api.disconnectIntegration('strava'),
        DisconnectOutcome.grantMayRemain);
  });

  test('an unfinished teardown throws its own type, not a delete', () async {
    for (final code in ['vault_cleanup_failed', 'stamp_failed']) {
      fake.requests.clear();
      fake.answer = (500, jsonEncode({'error': code}));

      await expectLater(
        api.disconnectIntegration('strava'),
        throwsA(isA<StravaDisconnectUnfinished>()
            .having((f) => f.code, 'code', code)),
      );
      expect(fake.requests, hasLength(1));
    }
  });

  test('any other failure throws as it came', () async {
    fake.answer = (500, jsonEncode({'error': 'internal'}));

    await expectLater(
      api.disconnectIntegration('strava'),
      throwsA(isA<FunctionException>()),
    );
  });

  test('a provider with no grant to revoke still has its row deleted',
      () async {
    fake.answer = (200, '[]');

    expect(await api.disconnectIntegration('garmin'), DisconnectOutcome.done);

    final call = fake.requests.single;
    expect(call.method, 'DELETE');
    expect(call.url.path, endsWith('/rest/v1/integrations'));
    expect(call.url.queryParameters['user_id'], 'eq.user-1');
    expect(call.url.queryParameters['provider'], 'eq.garmin');
  });
}
