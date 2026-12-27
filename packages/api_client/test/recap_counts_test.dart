import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

class _FakeHttp extends http.BaseClient {
  final requests = <http.BaseRequest>[];
  final Map<String, (int, String)> replies = {
    'run_photos': (206, '0-0/12'),
    'personal_records': (200, '0-2/3'),
  };

  /// Tables answered with rows instead of a count.
  final Map<String, String> lists = {};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    final rows = lists[request.url.pathSegments.last];
    if (rows != null) {
      return http.StreamedResponse(Stream.value(utf8.encode(rows)), 200,
          headers: {'content-type': 'application/json'}, request: request);
    }
    final reply = replies[request.url.pathSegments.last]!;
    return http.StreamedResponse(
      Stream.value(utf8.encode(reply.$1 < 300 ? '[]' : '{"message":"no"}')),
      reply.$1,
      headers: {'content-type': 'application/json', 'content-range': reply.$2},
      request: request,
    );
  }
}

/// A published recap replaces the one web published, so its counts have to be
/// the numbers web reads, or an error.
void main() {
  late _FakeHttp fake;
  late SupabaseClient client;
  late ApiClient api;

  setUp(() async {
    fake = _FakeHttp();
    client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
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

  test('counts this runner\'s photos and records in the UTC year', () async {
    final counts = await api.fetchRecapCounts(2026);
    expect(counts, (photoCount: 12, personalRecordCount: 3));

    Map<String, List<String>> query(String table) => fake.requests
        .singleWhere((r) => r.url.pathSegments.last == table)
        .url
        .queryParametersAll;
    expect(query('run_photos')['owner_id'], ['eq.user-1']);
    expect(query('run_photos')['runs.started_at'],
        ['gte.2026-01-01T00:00:00.000Z', 'lt.2027-01-01T00:00:00.000Z']);
    expect(query('personal_records')['user_id'], ['eq.user-1']);
    expect(query('personal_records')['achieved_at'],
        ['gte.2026-01-01T00:00:00.000Z', 'lt.2027-01-01T00:00:00.000Z']);
  });

  for (final table in ['run_photos', 'personal_records']) {
    test('a refused $table count throws rather than reading as zero', () async {
      fake.replies[table] = (403, '*/*');
      await expectLater(
          api.fetchRecapCounts(2026), throwsA(isA<PostgrestException>()));
    });
  }

  group('a month', () {
    final from = DateTime(2026, 3);
    final before = DateTime(2026, 4);

    test('reads this runner\'s photos and best times up to its own midnight',
        () async {
      fake.lists['personal_records'] =
          '[{"distance":"5k","best_time_s":1300,"achieved_at":"2026-06-06T08:00:00+00:00"}]';
      fake.lists['personal_record_improvements'] =
          '[{"id":"a","distance":"5k","best_time_s":1400,"achieved_at":"2026-03-07T08:00:00+00:00"}]';
      final read = await api.fetchMonthRecapCounts(from, before);
      expect(read.photoCount, 12);
      expect(read.standing.single['best_time_s'], 1300);
      expect(read.log.single['best_time_s'], 1400);

      Map<String, List<String>> query(String table) => fake.requests
          .singleWhere((r) => r.url.pathSegments.last == table)
          .url
          .queryParametersAll;
      final end = 'lt.${before.toUtc().toIso8601String()}';
      expect(query('run_photos')['owner_id'], ['eq.user-1']);
      expect(query('run_photos')['runs.started_at'],
          ['gte.${from.toUtc().toIso8601String()}', end]);
      expect(query('personal_records')['user_id'], ['eq.user-1']);
      expect(query('personal_record_improvements')['user_id'], ['eq.user-1']);
      expect(query('personal_record_improvements')['achieved_at'], [end]);
    });

    test('a refused log throws rather than reading as no records', () async {
      fake.lists['personal_records'] = '[]';
      fake.replies['personal_record_improvements'] = (403, '*/*');
      await expectLater(api.fetchMonthRecapCounts(from, before),
          throwsA(isA<PostgrestException>()));
    });
  });
}
