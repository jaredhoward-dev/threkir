import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// The three parameters are named by hand, and the request id is what lets a
/// tap be sent again without counting twice (decisions § 3121).
class _FakeHttp extends http.BaseClient {
  final List<http.Request> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request as http.Request);
    return http.StreamedResponse(
      Stream.value(utf8.encode('750')),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

void main() {
  test('sends the day, the change and the request id, and returns the total',
      () async {
    final fake = _FakeHttp();
    final client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
    addTearDown(client.dispose);

    final total = await ApiClient.withClient(client).adjustWaterIntake(
        '2026-12-21', -250, '7d9f3c1e-0000-4000-8000-000000000001');

    expect(total, 750);
    final req = fake.requests.single;
    expect(req.url.path, '/rest/v1/rpc/adjust_water_intake');
    expect(jsonDecode(req.body), {
      'p_day': '2026-12-21',
      'p_delta_ml': -250,
      'p_request_id': '7d9f3c1e-0000-4000-8000-000000000001',
    });
  });
}
