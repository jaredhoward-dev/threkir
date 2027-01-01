import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

class _FakeHttp extends http.BaseClient {
  final List<http.Request> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request as http.Request);
    return http.StreamedResponse(
      Stream.value(utf8.encode('{}')),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

/// The device may change its own settings between any read here and the write,
/// so the one changed key is sent for the server to merge, never a bag.
void main() {
  for (final value in ['mi', null]) {
    test('an override set to $value sends that key alone, and reads no bag',
        () async {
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

      await ApiClient.withClient(client).setDeviceOverride(
        deviceId: 'watch',
        platform: 'wear_os',
        label: 'Watch',
        key: 'preferred_unit',
        value: value,
      );

      final sent = fake.requests.single;
      expect(sent.url.path, endsWith('/rpc/merge_my_device_settings'));
      expect(jsonDecode(sent.body), {
        'p_device_id': 'watch',
        'p_changes': {'preferred_unit': value},
        'p_platform': 'wear_os',
        'p_label': 'Watch',
      });
    });
  }
}
