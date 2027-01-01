/// The session plans and gym routines a class can attach, the host's payout
/// account and an occurrence's race: a failed read throws, so no screen draws
/// it as "none" (decisions § 3427, § 3442).
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/social_service.dart';

class _FakeHttp extends http.BaseClient {
  /// The table whose read fails, or null for none.
  String? down;

  /// The club's routines, in `id` order.
  List<Map<String, dynamic>> routines = [_routine(1, title: 'One')];

  /// Which request, from 1, is refused.
  int? refused;
  int requests = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final table = request.url.pathSegments.last;
    final failed = ++requests == refused || table == down;
    final Object body = failed
        ? {'code': 'XX000', 'message': 'internal error'}
        : const {
            'club_members',
            'instructor_payout_accounts',
            'race_sessions',
          }.contains(table)
            ? const <Object>[]
            : table == 'gym_routines'
            ? _page(request.url.queryParameters)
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

  List<Object> _page(Map<String, String> query) {
    final after = RegExp(r'id\.gt\."([^"]*)"').firstMatch(query['or'] ?? '');
    return [
      for (final r in routines)
        if (after == null || (r['id'] as String).compareTo(after[1]!) > 0) r,
    ].take(int.parse(query['limit']!)).toList();
  }
}

Map<String, dynamic> _routine(int i, {String? title, int day = 1}) => {
      'id': 'routine-${'$i'.padLeft(5, '0')}',
      'title': title ?? 'Routine $i',
      'last_modified_at': '2026-06-${'$day'.padLeft(2, '0')}T12:00:00+00:00',
    };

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
        [(id: 'routine-00001', title: 'One')]);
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

  test('gym routines past the server\'s cap are all offered, newest first',
      () async {
    fake.routines = [
      for (var i = 0; i < 1250; i++) _routine(i, day: i == 1200 ? 2 : 1),
    ];
    final read = await social.fetchClubGymRoutineOptions('club-1');
    expect(read, hasLength(1250));
    expect(read.first.title, 'Routine 1200');
  });

  test('a later page of gym routines that fails throws', () async {
    fake
      ..routines = [for (var i = 0; i < 1250; i++) _routine(i)]
      ..refused = 2;
    await expectLater(social.fetchClubGymRoutineOptions('club-1'),
        throwsA(isA<PostgrestException>()));
  });

  test('a host with no payout account and an occurrence with no race answer '
      'null', () async {
    expect(await social.fetchPayoutCapability(), isNull);
    expect(await social.fetchRaceSession('e1', DateTime.utc(2026)), isNull);
  });

  test('a payout account that cannot be read throws', () async {
    fake.down = 'instructor_payout_accounts';
    await expectLater(social.fetchPayoutCapability(),
        throwsA(isA<PostgrestException>()));
  });

  test('a race that cannot be read throws', () async {
    fake.down = 'race_sessions';
    await expectLater(social.fetchRaceSession('e1', DateTime.utc(2026)),
        throwsA(isA<PostgrestException>()));
  });
}
