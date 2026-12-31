import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// People search and suggestions leave out anyone the viewer has blocked, and
/// show no one when the block list cannot be read (decisions § 3620). The fake
/// plays PostgREST at the http boundary and answers every profile it is asked
/// for, so a person missing from a result was removed by the block read alone.
class _FakePostgrest extends http.BaseClient {
  final requests = <http.BaseRequest>[];
  var searchHits = <String>[];
  var coMembers = <String>[];
  var blocked = <String>[];
  var blocksFail = false;

  static List<String> _inList(http.BaseRequest request, String column) => [
    for (final m in RegExp(r'[\w-]+').allMatches(
      (request.url.queryParameters[column] ?? '').replaceFirst('in.', ''),
    ))
      m.group(0)!,
  ];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    final path = request.url.path;
    Object reply = const <dynamic>[];
    var status = 200;
    if (path.endsWith('/rpc/search_user_profiles')) {
      reply = [
        for (final id in searchHits) {'id': id},
      ];
    } else if (path.endsWith('/club_members')) {
      reply = request.url.queryParameters.containsKey('club_id')
          ? [
              for (final id in coMembers) {'user_id': id, 'club_id': 'c1'},
            ]
          : [
              {'club_id': 'c1'},
            ];
    } else if (path.endsWith('/user_blocks')) {
      if (blocksFail) {
        status = 500;
        reply = {'message': 'boom', 'code': 'XX000'};
      } else {
        final asked = _inList(request, 'blocked_id');
        reply = [
          for (final id in blocked)
            if (asked.contains(id)) {'blocked_id': id},
        ];
      }
    } else if (path.endsWith('/user_profiles')) {
      reply = [
        for (final id in _inList(request, 'id'))
          {'id': id, 'display_name': id, 'avatar_url': null, 'handle': id},
      ];
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(reply))),
      status,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

const _direct = '11111111-1111-4111-8111-111111111111';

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
          'id': 'me',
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

  List<http.BaseRequest> reads(String table) => [
    for (final r in fake.requests)
      if (r.url.path.endsWith('/$table')) r,
  ];

  test('search leaves out a person the viewer blocked', () async {
    fake
      ..searchHits = ['ann', 'bob', 'cat']
      ..blocked = ['bob'];

    final found = await api.searchPeople('a');

    expect({for (final p in found) p.id}, {'ann', 'cat'});
    final blockRead = reads('user_blocks').single;
    expect(blockRead.url.queryParameters['blocker_id'], 'eq.me');
    expect(blockRead.url.queryParameters['select'], 'blocked_id');
    expect(
      reads('user_profiles').single.url.queryParameters['id'],
      isNot(contains('bob')),
    );
  });

  test('a pasted profile id of a blocked person finds no one', () async {
    fake.blocked = [_direct];

    expect(await api.searchPeople(_direct), isEmpty);
    expect(reads('user_profiles'), isEmpty);
  });

  test('suggestions leave out a person the viewer blocked', () async {
    fake
      ..coMembers = ['ann', 'bob']
      ..blocked = ['bob'];

    final suggested = await api.fetchSuggestedPeople();

    expect([for (final p in suggested) p.id], ['ann']);
  });

  test('search throws and reads no profile when the blocks cannot be read',
      () async {
    fake
      ..searchHits = ['ann', 'bob']
      ..blocksFail = true;

    await expectLater(
      api.searchPeople('a'),
      throwsA(isA<PostgrestException>()),
    );
    expect(reads('user_profiles'), isEmpty);
  });

  test('suggestions throw and read no profile when the blocks cannot be read',
      () async {
    fake
      ..coMembers = ['ann', 'bob']
      ..blocksFail = true;

    await expectLater(
      api.fetchSuggestedPeople(),
      throwsA(isA<PostgrestException>()),
    );
    expect(reads('user_profiles'), isEmpty);
  });

  test('search works again once the blocks can be read', () async {
    fake
      ..searchHits = ['ann', 'bob']
      ..blocked = ['bob']
      ..blocksFail = true;
    await expectLater(api.searchPeople('a'), throwsA(anything));

    fake.blocksFail = false;
    final found = await api.searchPeople('a');

    expect([for (final p in found) p.id], ['ann']);
  });
}
