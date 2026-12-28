import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// `saveRoute` inserts and `updateRouteFields` updates, against a `routes`
/// table played at the http boundary: a map of id to owner.
class _FakeRoutes extends http.BaseClient {
  final Map<String, String> owners = {};
  final List<http.Request> writes = [];
  Map<String, dynamic>? insertError;

  Future<void> Function()? duringOwnerRead;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final req = request as http.Request;
    if (!req.url.path.endsWith('/rest/v1/routes')) {
      return _json(const <dynamic>[], 200, request);
    }
    if (req.method == 'GET') {
      await duringOwnerRead?.call();
      return _json([
        for (final e in owners.entries)
          if (req.url.queryParameters['id']!.contains(e.key))
            {'id': e.key, 'user_id': e.value},
      ], 200, request);
    }
    writes.add(req);
    if (req.method == 'POST') {
      if (insertError != null) return _json(insertError!, 400, request);
      final row = jsonDecode(req.body) as Map;
      if (owners.containsKey(row['id'])) {
        return _json({
          'code': '23505',
          'details': 'Key (id)=(${row['id']}) already exists.',
          'hint': null,
          'message': 'duplicate key value violates unique constraint '
              '"routes_pkey"',
        }, 409, request);
      }
      owners[row['id'] as String] = row['user_id'] as String;
      return _json(const <dynamic>[], 201, request);
    }
    final id = req.url.queryParameters['id']!.replaceFirst('eq.', '');
    final user = req.url.queryParameters['user_id']!.replaceFirst('eq.', '');
    return _json([
      if (owners[id] == user) {'id': id},
    ], 200, request);
  }

  static http.StreamedResponse _json(
          Object payload, int status, http.BaseRequest request) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(payload))),
        status,
        headers: {'content-type': 'application/json'},
        request: request,
      );
}

const _route = Route(
  id: 'r-1',
  name: 'Loop',
  waypoints: [Waypoint(lat: 10, lng: 20), Waypoint(lat: 10.1, lng: 20)],
  distanceMetres: 1000,
  isStarred: true,
  isPublic: false,
  tags: ['hill'],
);

void main() {
  late _FakeRoutes fake;
  late SupabaseClient client;
  late ApiClient api;

  setUp(() async {
    fake = _FakeRoutes();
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

  test('a route already saved under this account says so, and is not touched',
      () async {
    await api.saveRoute(_route);
    await expectLater(
        api.saveRoute(_route), throwsA(isA<RouteAlreadySavedException>()));
    expect(fake.writes.map((r) => r.method), ['POST', 'POST']);
  });

  test("another account's row under the id says so", () async {
    fake.owners['r-1'] = 'user-2';
    await expectLater(
        api.saveRoute(_route), throwsA(isA<RouteIdTakenException>()));
  });

  test('a sign-out before the owner is read says nothing about it', () async {
    fake.owners['r-1'] = 'user-2';
    fake.duringOwnerRead = () => client.auth.signOut(scope: SignOutScope.local);
    await expectLater(
        api.saveRoute(_route),
        throwsA(
            isA<PostgrestException>().having((e) => e.code, 'code', '23505')));
  });

  test('any other refusal propagates', () async {
    fake.insertError = {'code': '23514', 'message': 'check'};
    await expectLater(
        api.saveRoute(_route),
        throwsA(
            isA<PostgrestException>().having((e) => e.code, 'code', '23514')));
  });

  test('an edit updates only its own columns, on the caller\'s own row',
      () async {
    fake.owners['r-1'] = 'user-1';

    expect(
        await api.updateRouteFields(
            _route, {RouteRow.colIsStarred, RouteRow.colIsPublic}),
        isTrue);

    final req = fake.writes.single;
    expect(req.method, 'PATCH');
    expect((jsonDecode(req.body) as Map).keys.toSet(),
        {'is_starred', 'is_public', 'updated_at'});
    expect(jsonDecode(req.body), containsPair('is_starred', true));
    expect(jsonDecode(req.body), containsPair('is_public', false));
  });

  test('an edit to a route that is gone, or not the caller\'s, matches nothing',
      () async {
    expect(
        await api.updateRouteFields(_route, {RouteRow.colIsStarred}), isFalse);
    fake.owners['r-1'] = 'user-2';
    expect(
        await api.updateRouteFields(_route, {RouteRow.colIsStarred}), isFalse);
  });
}
