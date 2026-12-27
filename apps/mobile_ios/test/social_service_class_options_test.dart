/// The session plans and gym routines a class can attach: a failed read throws,
/// so no picker offers "none" for it (decisions § 3427).
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/social_service.dart';

class _FakeHttp extends http.BaseClient {
  /// The table whose read fails, or null for none.
  String? down;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final table = request.url.pathSegments.last;
    final failed = table == down;
    final Object body = failed
        ? {'code': 'XX000', 'message': 'internal error'}
        : table == 'club_members'
            ? const <Object>[]
            : [
                {'id': '$table-1', 'title': 'One'},
              ];
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      failed ? 500 : 200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

void main() {
  late _FakeHttp fake;
  late SupabaseClient client;
  late SocialService social;

  setUp(() async {
    fake = _FakeHttp();
    client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
    await client.auth.setInitialSession(jsonEncode({
      'access_token': 'fake-token',
      'token_type': 'bearer',
      'user': {
        'id': 'u1',
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    }));
    social = SocialService.withClient(client);
  });

  tearDown(() => client.dispose());

  test('both lists answer their rows', () async {
    expect(await social.fetchSessionPlanOptions(),
        [(id: 'session_plans-1', title: 'One')]);
    expect(await social.fetchClubGymRoutineOptions('club-1'),
        [(id: 'gym_routines-1', title: 'One')]);
  });

  for (final table in ['session_plans', 'club_members']) {
    test('session plans throw when $table cannot be read', () async {
      fake.down = table;
      await expectLater(social.fetchSessionPlanOptions(),
          throwsA(isA<PostgrestException>()));
    });
  }

  test('gym routines throw when they cannot be read', () async {
    fake.down = 'gym_routines';
    await expectLater(social.fetchClubGymRoutineOptions('club-1'),
        throwsA(isA<PostgrestException>()));
  });
}
