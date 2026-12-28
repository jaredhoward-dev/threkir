import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// False ends the wait for a run's segment times (decisions § 3541), so
/// nothing but the server's own false may read as one.
class _FakeHttp extends http.BaseClient {
  _FakeHttp(this.status, this.body);

  final int status;
  final String body;
  final List<http.BaseRequest> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    return http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      status,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

void main() {
  Future<bool?> ask(_FakeHttp fake) {
    final client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
    addTearDown(client.dispose);
    return ApiClient.withClient(client).fetchRunTimingPassPending('run-1');
  }

  for (final (body, answer) in [
    ('true', true),
    ('false', false),
    ('null', null),
  ]) {
    test('the server\'s $body is passed on', () async {
      final fake = _FakeHttp(200, body);
      expect(await ask(fake), answer);
      final req = fake.requests.single;
      expect(req.method, 'GET');
      expect(req.url.path, '/rest/v1/rpc/run_timing_pass_pending');
      expect(req.url.queryParameters, {'p_run_id': 'run-1'});
    });
  }

  test('a database without the function is no answer', () async {
    expect(
      await ask(_FakeHttp(404, '{"code":"PGRST202","message":"not found"}')),
      isNull,
    );
  });

  test('a refused read throws', () async {
    await expectLater(
      ask(_FakeHttp(403, '{"code":"42501","message":"denied"}')),
      throwsA(isA<PostgrestException>()),
    );
  });
}
