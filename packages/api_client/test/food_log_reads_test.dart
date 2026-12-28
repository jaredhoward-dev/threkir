import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show kPostgrestMaxRows;
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

class _FakePostgrest extends http.BaseClient {
  final requests = <http.BaseRequest>[];
  final List<List<Map<String, dynamic>>> pages = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    final reply = pages.isEmpty ? const <dynamic>[] : pages.removeAt(0);
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(reply))),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

void main() {
  late _FakePostgrest fake;
  late SupabaseClient client;
  late ApiClient api;

  setUp(() async {
    fake = _FakePostgrest();
    client = SupabaseClient(
      'http://127.0.0.1:24321',
      'test-anon-key',
      httpClient: fake,
    );
    await client.auth.setInitialSession(
      jsonEncode({
        'access_token': 'fake-token',
        'token_type': 'bearer',
        'user': {
          'id': 'user-1',
          'aud': 'authenticated',
          'app_metadata': <String, dynamic>{},
          'user_metadata': <String, dynamic>{},
          'created_at': '2026-01-01T00:00:00Z',
        },
      }),
    );
    api = ApiClient.withClient(client);
  });

  tearDown(() => client.dispose());

  test('a local day window is sent as instants, not bare wall clock', () async {
    // Without the offset PostgREST reads it in UTC, so west of Greenwich an
    // evening meal falls outside the fetch and the store prunes it as deleted.
    final from = DateTime(2026, 6, 1);
    final to = DateTime(2026, 6, 2);
    await api.fetchFoodLog(from: from, to: to);
    expect(fake.requests.single.url.queryParametersAll['started_at'], [
      'gte.${from.toUtc().toIso8601String()}',
      'lt.${to.toUtc().toIso8601String()}',
    ]);
  });

  test('a day of activities is read by its bounds, not by a row count',
      () async {
    final from = DateTime(2026, 6, 1);
    final to = DateTime(2026, 6, 2);
    fake.pages.add([
      {
        'id': 'r1',
        'kind': 'run',
        'started_at': DateTime(2026, 6, 1, 7).toUtc().toIso8601String(),
        'summary': {'distance_m': 10000},
      },
    ]);
    final rows = await api.fetchActivitiesBetween(from: from, to: to);
    expect(rows.single.id, 'r1');
    final url = fake.requests.single.url;
    expect(url.path, endsWith('/activities'));
    expect(url.queryParameters['user_id'], 'eq.user-1');
    expect(url.queryParametersAll['started_at'], [
      'gte.${from.toUtc().toIso8601String()}',
      'lt.${to.toUtc().toIso8601String()}',
    ]);
    expect(url.queryParameters['limit'], '$kPostgrestMaxRows',
        reason: 'one page of a walk, not a cap on the day');
  });

  test('the recent read takes the newest entries of any date', () async {
    await api.fetchRecentFoodLog(limit: 200);
    final q = fake.requests.single.url.queryParameters;
    expect(q['user_id'], 'eq.user-1');
    expect(q['limit'], '200');
    expect(q['order'], 'started_at.desc.nullslast,id.desc.nullslast');
    expect(q.containsKey('started_at'), isFalse);
  });

  test('entries asked about by id are the owner\'s, whatever their dates',
      () async {
    await api.fetchFoodLogByIds([for (var i = 0; i < 150; i++) 'f$i']);
    expect(fake.requests, hasLength(2));
    for (final r in fake.requests) {
      final q = r.url.queryParameters;
      expect(q['user_id'], 'eq.user-1');
      expect(q['id'], startsWith('in.('));
      expect(q.containsKey('started_at'), isFalse);
    }
  });

  test('a logged product goes in product_ref, never in external_id', () async {
    final at = DateTime(2026, 6, 1, 20);
    fake.pages.add([
      {
        'id': 'f1',
        'user_id': 'user-1',
        'started_at': at.toUtc().toIso8601String(),
        'item_name': 'Oats',
        'is_public': false,
        'last_modified_at': at.toUtc().toIso8601String(),
        'created_at': at.toUtc().toIso8601String(),
      },
    ]);
    try {
      await api.logFood(startedAt: at, itemName: 'Oats', productRef: 'off:111');
    } catch (_) {
      // The fake answers a list where .single() wants an object.
    }
    final body = jsonDecode((fake.requests.single as http.Request).body) as Map;
    expect(body['product_ref'], 'off:111');
    expect(body.containsKey('external_id'), isFalse);
    expect(body['started_at'], at.toUtc().toIso8601String());
  });

  Future<Map<String, dynamic>> sent(Future<void> Function() write) async {
    try {
      await write();
    } catch (_) {
      // The fake answers a list where .single() wants an object.
    }
    return jsonDecode((fake.requests.last as http.Request).body)
        as Map<String, dynamic>;
  }

  test('a logged food says whether its amounts are an estimate', () async {
    final at = DateTime(2026, 6, 1, 20);
    final marked = await sent(
        () => api.logFood(startedAt: at, itemName: 'Oats', isEstimate: true));
    expect(marked['is_estimate'], isTrue);
    final plain =
        await sent(() => api.logFood(startedAt: at, itemName: 'Oats'));
    expect(plain['is_estimate'], isFalse);
  });

  test('an update sends null only for a cleared amount', () async {
    final body = await sent(() => api.updateFoodLog('f1',
        itemName: 'Oats',
        calories: 100,
        clearCalories: true,
        clearFatG: true,
        proteinG: 0));
    expect(body..remove('last_modified_at'), {
      'item_name': 'Oats',
      'calories': null,
      'fat_g': null,
      'protein_g': 0,
    });
    final all = await sent(() => api.updateFoodLog('f1',
        clearCalories: true,
        clearProteinG: true,
        clearCarbsG: true,
        clearFatG: true));
    expect(all..remove('last_modified_at'),
        {'calories': null, 'protein_g': null, 'carbs_g': null, 'fat_g': null});
    final none = await sent(() => api.updateFoodLog('f1', itemName: 'Oats'));
    expect(none..remove('last_modified_at'), {'item_name': 'Oats'});
  });
}
