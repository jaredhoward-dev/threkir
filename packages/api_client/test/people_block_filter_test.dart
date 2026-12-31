import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// People search and suggestions leave out anyone with a block between them
/// and the viewer, whichever side made it, and show no one when that cannot be
/// read (decisions § 3620, § 3643). The fake
/// plays PostgREST at the http boundary and answers every profile it is asked
/// for, so a person missing from a result was removed by the block read alone.
class _FakePostgrest extends http.BaseClient {
  final requests = <http.BaseRequest>[];
  var searchHits = <String>[];
  var coMembers = <String>[];
  var blocked = <String>[];
  var blocksFail = false;
  var visibleIsEmpty = false;

  static List<String> _inList(http.BaseRequest request, String column) => [
    for (final m in RegExp(r'[\w-]+').allMatches(
      (request.url.queryParameters[column] ?? '').replaceFirst('in.', ''),
    ))
      m.group(0)!,
  ];

  static List<String> _askedIds(http.BaseRequest request) => [
    ...(jsonDecode((request as http.Request).body)
            as Map<String, dynamic>)['p_user_ids']
        as List,
  ].cast<String>();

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
    } else if (path.endsWith('/rpc/visible_people')) {
      if (blocksFail) {
        status = 500;
        reply = {'message': 'boom', 'code': 'XX000'};
      } else {
        final asked = _askedIds(request);
        reply = [
          for (final id in asked)
            if (!visibleIsEmpty && !blocked.contains(id)) {'user_id': id},
        ];
      }
    } else if (path.endsWith('/user_profiles')) {
      final byHandle = request.url.queryParameters.containsKey('handle');
      reply = [
        for (final id in _inList(request, byHandle ? 'handle' : 'id'))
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

  test('search leaves out a person with a block either way', () async {
    fake
      ..searchHits = ['ann', 'bob', 'cat']
      ..blocked = ['bob'];

    final found = await api.searchPeople('a');

    expect({for (final p in found) p.id}, {'ann', 'cat'});
    final blockRead = reads('rpc/visible_people').single;
    expect(blockRead.method, 'POST');
    expect(_FakePostgrest._askedIds(blockRead), ['ann', 'bob', 'cat']);
    expect(
      reads('user_blocks'),
      isEmpty,
      reason: "the table shows only the viewer's own blocks",
    );
    expect(
      reads('user_profiles').single.url.queryParameters['id'],
      isNot(contains('bob')),
    );
  });

  test('a pasted profile id with a block either way finds no one', () async {
    fake.blocked = [_direct];

    expect(await api.searchPeople(_direct), isEmpty);
    expect(reads('user_profiles'), isEmpty);
  });

  test('suggestions leave out a person with a block either way', () async {
    fake
      ..coMembers = ['ann', 'bob']
      ..blocked = ['bob'];

    final suggested = await api.fetchSuggestedPeople();

    expect([for (final p in suggested) p.id], ['ann']);
  });

  test('suggestions are empty, not a failed read, when a block hides everyone',
      () async {
    fake
      ..coMembers = ['ann']
      ..blocked = ['ann'];

    expect(await api.fetchSuggestedPeople(), isEmpty);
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

  test('more candidates than the server takes in one call are asked in parts',
      () async {
    fake
      ..coMembers = [for (var i = 0; i < 501; i++) 'u$i']
      ..blocked = ['u500'];

    final suggested = await api.fetchSuggestedPeople(limit: 600);

    final asks = reads('rpc/visible_people');
    expect([for (final r in asks) _FakePostgrest._askedIds(r).length], [500, 1]);
    expect({for (final p in suggested) p.id}, isNot(contains('u500')));
  });

  test('a mentioned handle with a block either way resolves like one nobody has',
      () async {
    fake.blocked = ['ann'];

    expect(await api.resolveMentionHandles(['ann', 'bob']), {'bob': 'bob'});
    expect(_FakePostgrest._askedIds(reads('rpc/visible_people').single), [
      'ann',
      'bob',
    ]);
    expect(reads('user_blocks'), isEmpty);
  });

  test('no mentioned handle resolves when the blocks cannot be read', () async {
    fake.blocksFail = true;

    await expectLater(
      api.resolveMentionHandles(['ann']),
      throwsA(isA<PostgrestException>()),
    );
  });

  test('a person the server does not name is not shown', () async {
    fake
      ..searchHits = ['ann']
      ..visibleIsEmpty = true;

    expect(await api.searchPeople('a'), isEmpty);
    expect(await api.resolveMentionHandles(['ann']), isEmpty);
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
