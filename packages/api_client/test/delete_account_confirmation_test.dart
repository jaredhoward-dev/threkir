import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// `deleteAccount` returning is what lets the app erase the phone's only copy
/// of an account's runs, so it returns for `{ok: true}` and nothing else
/// (decisions § 3177).
class _FakeHttp extends http.BaseClient {
  int status = 200;
  String body = '{"ok":true}';
  bool offline = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (offline) throw http.ClientException('offline', request.url);
    return http.StreamedResponse(Stream.value(utf8.encode(body)), status,
        headers: {'content-type': 'application/json'}, request: request);
  }
}

void main() {
  late _FakeHttp fake;
  late SupabaseClient client;
  late ApiClient api;

  setUp(() {
    fake = _FakeHttp();
    client = SupabaseClient(
      'http://127.0.0.1:24321',
      'test-anon-key',
      httpClient: fake,
      authOptions: const AuthClientOptions(
        authFlowType: AuthFlowType.implicit,
        autoRefreshToken: false,
      ),
    );
    api = ApiClient.withClient(client);
  });

  tearDown(() => client.dispose());

  test('returns once the server says the account is deleted', () async {
    await api.deleteAccount();
  });

  test('throws on a refusal', () async {
    fake
      ..status = 500
      ..body = '{"error":"storage_drain_failed"}';
    await expectLater(api.deleteAccount(), throwsA(anything));
  });

  test('throws when the request never got through', () async {
    fake.offline = true;
    await expectLater(api.deleteAccount(), throwsA(anything));
  });

  for (final body in ['{}', '{"ok":false}', '[]', '{"error":"late"}']) {
    test('throws on a 200 that does not confirm: $body', () async {
      fake.body = body;
      await expectLater(api.deleteAccount(), throwsA(anything));
    });
  }
}
