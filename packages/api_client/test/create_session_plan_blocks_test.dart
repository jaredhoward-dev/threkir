import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// `createSessionPlan` writes a block's rounds and both rests, or a circuit
/// saved from this client would come back as one round with no rests
/// (decisions § 3033).
class _FakeHttp extends http.BaseClient {
  final List<(http.BaseRequest, String)> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = request is http.Request ? request.body : '';
    requests.add((request, body));
    final Object reply = request.url.path.endsWith('/session_plans')
        ? {
            'id': 'plan-1',
            'author_id': 'user-1',
            'club_id': null,
            'title': 'Circuit',
            'discipline': null,
            'equipment': null,
            'est_duration_min': null,
            'is_public': false,
            'created_at': '2026-12-18T00:00:00Z',
            'updated_at': '2026-12-18T00:00:00Z',
          }
        : const <dynamic>[];
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(reply))),
      200,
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

  test('createSessionPlan writes each block\'s rounds and rests', () async {
    await api.createSessionPlan(
      id: 'plan-1',
      title: 'Circuit',
      blocks: [
        (
          id: 'b1',
          position: 0,
          name: 'Circuit',
          rounds: 3,
          restBetweenS: 15,
          restBetweenRoundsS: 60,
        ),
        (
          id: 'b2',
          position: 1,
          name: 'Cool-down',
          rounds: 1,
          restBetweenS: null,
          restBetweenRoundsS: null,
        ),
      ],
    );
    final blockWrite = fake.requests
        .where((r) => r.$1.url.path.endsWith('/session_plan_blocks'))
        .single;
    final rows = (jsonDecode(blockWrite.$2) as List).cast<Map<String, dynamic>>();
    expect(rows, [
      {
        'id': 'b1',
        'plan_id': 'plan-1',
        'position': 0,
        'name': 'Circuit',
        'rounds': 3,
        'rest_between_s': 15,
        'rest_between_rounds_s': 60,
      },
      {
        'id': 'b2',
        'plan_id': 'plan-1',
        'position': 1,
        'name': 'Cool-down',
        'rounds': 1,
        'rest_between_s': null,
        'rest_between_rounds_s': null,
      },
    ]);
  });

  test('createSessionPlan writes each item\'s repeats, rest and side order',
      () async {
    await api.createSessionPlan(
      id: 'plan-1',
      title: 'Core',
      items: [
        (
          id: 'i1',
          blockId: null,
          position: 0,
          movementName: 'Bird dog',
          kind: 'hold',
          durationS: 10,
          reps: null,
          perSide: true,
          tempo: null,
          cue: null,
          repeats: 3,
          restS: 15,
          sideOrder: 'halfway',
        ),
      ],
    );
    final write = fake.requests
        .where((r) => r.$1.url.path.endsWith('/session_plan_items'))
        .single;
    final row = (jsonDecode(write.$2) as List).single as Map<String, dynamic>;
    expect((row['repeats'], row['rest_s'], row['side_order']),
        (3, 15, 'halfway'));
  });
}
