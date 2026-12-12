import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// `fetchExploreNearest` asks `explore_nearest` for the closest route, race
/// and club event to a point (issues #1558, #1596): every argument reaches the RPC under its name, a
/// row becomes a typed hit, and a failed read is thrown rather than read as
/// "nothing near". The fake sits at the http boundary; the PostgREST builders
/// and ApiClient above it are real.
class _FakeHttp extends http.BaseClient {
  final List<http.BaseRequest> requests = [];
  final List<String> bodies = [];
  int status = 200;
  Object? body;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    if (request is http.Request) bodies.add(request.body);
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      status,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

void main() {
  late _FakeHttp fake;
  late SupabaseClient client;
  late ApiClient api;

  setUp(() {
    fake = _FakeHttp();
    client = SupabaseClient(
      'http://127.0.0.1:24321',
      'test-anon-key',
      httpClient: fake,
    );
    api = ApiClient.withClient(client);
  });

  tearDown(() => client.dispose());

  test('sends the point, layers, lens and length range, and types the rows',
      () async {
    fake.body = [
      {
        'layer': 'routes',
        'id': 'r1',
        'name': 'River loop',
        'lng': -77.4,
        'lat': 37.5,
        'distance_m': 1234.5,
      },
      {
        'layer': 'races',
        'id': 'e1',
        'name': null,
        'lng': -77.6,
        'lat': 37.6,
        'distance_m': 9000,
      },
    ];
    final hits = await api.fetchExploreNearest(
      lat: 37.5,
      lng: -77.5,
      layers: const ['routes', 'races'],
      filter: 'official',
      distMin: 5000,
      distMax: 10000,
    );
    expect(hits.map((h) => h.layer), ['routes', 'races']);
    expect(hits.first.name, 'River loop');
    expect(hits.first.distanceM, 1234.5);
    expect(hits.last.name, '');
    expect(hits.last.lat, 37.6);

    final req = fake.requests.single;
    expect(req.method, 'POST');
    expect(req.url.path, endsWith('/rest/v1/rpc/explore_nearest'));
    final sent = jsonDecode(fake.bodies.single) as Map<String, dynamic>;
    expect(sent['p_lat'], 37.5);
    expect(sent['p_lng'], -77.5);
    expect(sent['p_layers'], ['routes', 'races']);
    expect(sent['p_filter'], 'official');
    expect(sent['p_dist_min'], 5000);
    expect(sent['p_dist_max'], 10000);
  });

  test('asks for club events alongside routes and races, and types an events '
      'row (#1596)', () async {
    fake.body = [
      {
        'layer': 'events',
        'id': 'ev1',
        'name': 'Saturday long run',
        'lng': -77.45,
        'lat': 37.52,
        'distance_m': 640,
      },
    ];
    final hits = await api.fetchExploreNearest(
      lat: 37.5,
      lng: -77.5,
      layers: const ['routes', 'races', 'events'],
    );
    final sent = jsonDecode(fake.bodies.single) as Map<String, dynamic>;
    expect(sent['p_layers'], ['routes', 'races', 'events']);
    final hit = hits.single;
    expect(hit.layer, 'events');
    expect(hit.id, 'ev1');
    expect(hit.name, 'Saturday long run');
    expect(hit.lat, 37.52);
    expect(hit.lng, -77.45);
    expect(hit.distanceM, 640);
  });

  test('defaults to both layers, the Popular lens and no length range',
      () async {
    fake.body = const [];
    final hits = await api.fetchExploreNearest(lat: 1, lng: 2);
    expect(hits, isEmpty);
    final sent = jsonDecode(fake.bodies.single) as Map<String, dynamic>;
    expect(sent['p_layers'], ['routes', 'races']);
    expect(sent['p_filter'], 'popular');
    expect(sent['p_dist_min'], isNull);
    expect(sent['p_dist_max'], isNull);
  });

  test('a failed read throws', () async {
    fake.status = 500;
    fake.body = {'message': 'boom'};
    expect(api.fetchExploreNearest(lat: 1, lng: 2), throwsA(anything));
  });
}
