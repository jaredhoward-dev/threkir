import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

class _FakeHttp extends http.BaseClient {
  http.BaseRequest? request;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    this.request = request;
    Map<String, Object?> record(String distance, Object? run) => {
          'user_id': 'user-1',
          'distance': distance,
          'best_time_s': 1500,
          'achieved_at': '2026-06-06T08:00:00Z',
          'updated_at': '2026-06-06T08:00:00Z',
          'run_id': run == null ? null : 'run-$distance',
          'runs': run,
        };
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode([
        record('5k', {'activity_type': 'run'}),
        record('10k', {'activity_type': 'walk'}),
        record('marathon', null),
      ]))),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

void main() {
  test('each record says what its run was, and null when that run is gone',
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

    final records = await ApiClient.withClient(client).fetchPersonalRecords();

    expect([for (final r in records) (r.row.distance, r.activityType)],
        [('5k', 'run'), ('10k', 'walk'), ('marathon', null)]);
    expect(fake.request!.url.queryParameters['select'],
        contains('runs(activity_type)'));
  });
}
