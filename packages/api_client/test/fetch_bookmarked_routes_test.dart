import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// A bookmarked route of someone else's is not readable in the base `routes`
/// table, so its body has to come from `public_routes` (decisions § 160). The
/// fake applies the two SELECT policies at the http boundary: the base table
/// holds the caller's own and club routes, the view the public ones.
class _FakeHttp extends http.BaseClient {
  final List<Uri> reads = [];
  String? failPath;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    reads.add(request.url);
    final table = request.url.pathSegments.last;
    final q = request.url.queryParameters;
    if (table == failPath) return _json({'message': 'refused'}, 400, request);
    final rows = switch (table) {
      'saved_routes' => [
          for (final id in ['public', 'club', 'own', 'hidden'])
            {'route_id': id},
        ],
      'routes' when q['user_id'] == 'eq.user-1' => [
          _row('own', owner: 'user-1', waypoints: true),
        ],
      'routes' => [_row('club', owner: 'mate')],
      'public_routes' => [
          _row('public', owner: 'stranger', official: true),
          _row('own', owner: 'user-1'),
        ],
      _ => const <Map<String, dynamic>>[],
    };
    return _json(rows, 200, request);
  }

  static Map<String, dynamic> _row(String id,
          {required String owner,
          bool waypoints = false,
          bool official = false}) =>
      {
        'id': id,
        'user_id': owner,
        'name': 'Route $id',
        'distance_m': 5000,
        'elevation_m': 40,
        'is_public': true,
        'created_at': '2026-11-01T10:00:00Z',
        'is_official': official,
        if (waypoints)
          'waypoints': [
            {'lat': 10.0, 'lng': 20.0},
            {'lat': 10.1, 'lng': 20.0},
          ],
      };

  static http.StreamedResponse _json(
          Object payload, int status, http.BaseRequest request) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(payload))),
        status,
        headers: {'content-type': 'application/json'},
        request: request,
      );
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

  test("someone else's public route is returned, in bookmark order", () async {
    final routes = await api.fetchBookmarkedRoutes();

    // `hidden` was made private by its owner after it was bookmarked.
    expect(routes.map((r) => r.id), ['public', 'club', 'own']);
    expect(routes.first.name, 'Route public');
    expect(routes.first.official, isTrue);
    expect(routes.last.waypoints, hasLength(2),
        reason: 'the caller\'s own row is the full one');
  });

  test("a route that is not the caller's never asks for its line", () async {
    await api.fetchBookmarkedRoutes();
    for (final uri in fake.reads) {
      final own = uri.queryParameters['user_id'] == 'eq.user-1';
      if (uri.pathSegments.last == 'saved_routes' || own) continue;
      expect(uri.queryParameters['select'], isNot(contains('waypoints')));
      expect(uri.queryParameters['select'], isNot(contains('*')));
    }
  });

  for (final table in ['saved_routes', 'routes', 'public_routes']) {
    test('a failed $table read is thrown, not an empty list', () async {
      fake.failPath = table;
      await expectLater(api.fetchBookmarkedRoutes(),
          throwsA(isA<PostgrestException>()));
    });
  }
}
