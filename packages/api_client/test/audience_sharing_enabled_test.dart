import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// A check that failed is not "off": a caller that reads it as off shows a
/// shared run or route as private.
class _Fake extends http.BaseClient {
  _Fake(this.status, this.body);

  final int status;
  final String body;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(
        Stream.value(utf8.encode(body)),
        status,
        headers: {'content-type': 'application/json'},
        request: request,
      );
}

void main() {
  for (final (status, body, expected) in const [
    (200, 'true', true),
    (200, 'false', false),
    (400, '{"message":"down"}', null),
  ]) {
    test('an answer of $status $body is $expected', () async {
      final client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
          httpClient: _Fake(status, body));
      addTearDown(client.dispose);
      expect(await ApiClient.withClient(client).audienceSharingEnabled(),
          expected);
    });
  }
}
