import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// `fetchHappeningNear` asks `happening_near` for what is around a point
/// (issue #1596): the point and radius reach the RPC under their names, a row
/// becomes a typed row with its details, the fallback row is flagged, and a
/// failed read is thrown rather than read as "nothing near". The fake sits at the http boundary; the PostgREST builders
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

  test('sends the point and a null radius, and types the rows', () async {
    fake.body = [
      {
        'kind': 'event',
        'id': 'ev1',
        'name': 'Saturday long run',
        'lat': 37.52,
        'lng': -77.45,
        'distance_m': 640,
        'starts_at': '2026-12-19T13:00:00+00:00',
        'details': {'club_name': 'Riverside Runners', 'club_slug': 'riverside'},
        'search_radius_m': 50000,
        'widened': false,
        'fallback': false,
      },
      {
        'kind': 'route',
        'id': 'r1',
        'name': 'River loop',
        'lat': 37.5,
        'lng': -77.4,
        'distance_m': 1234.5,
        'starts_at': null,
        'details': {'distance_m': 5000},
        'search_radius_m': 200000,
        'widened': true,
        'fallback': false,
      },
    ];
    final rows = await api.fetchHappeningNear(lat: 37.5, lng: -77.5);
    expect(rows.map((r) => r.kind), ['event', 'route']);
    expect(rows.first.id, 'ev1');
    expect(rows.first.name, 'Saturday long run');
    expect(rows.first.distanceM, 640);
    expect(rows.first.startsAt, DateTime.utc(2026, 12, 19, 13));
    expect(rows.first.details['club_slug'], 'riverside');
    expect(rows.first.widened, isFalse);
    expect(rows.last.startsAt, isNull);
    expect(rows.last.widened, isTrue);
    expect(rows.last.searchRadiusM, 200000);

    final req = fake.requests.single;
    expect(req.url.path, endsWith('/rest/v1/rpc/happening_near'));
    final sent = jsonDecode(fake.bodies.single) as Map<String, dynamic>;
    expect(sent['p_lat'], 37.5);
    expect(sent['p_lng'], -77.5);
    expect(sent.containsKey('p_radius_m'), isTrue);
    expect(sent['p_radius_m'], isNull);
  });

  test('types the fallback row, which has no id, point or details', () async {
    fake.body = [
      {
        'kind': 'fallback',
        'id': null,
        'name': null,
        'lat': null,
        'lng': null,
        'distance_m': null,
        'starts_at': null,
        'details': null,
        'search_radius_m': 200000,
        'widened': true,
        'fallback': true,
      },
    ];
    final row = (await api.fetchHappeningNear(lat: 1, lng: 2, radiusM: 25000))
        .single;
    expect(row.fallback, isTrue);
    expect(row.id, isNull);
    expect(row.name, '');
    expect(row.details, isEmpty);
    final sent = jsonDecode(fake.bodies.single) as Map<String, dynamic>;
    expect(sent['p_radius_m'], 25000);
  });

  test('a failed read throws', () async {
    fake.status = 500;
    fake.body = {'message': 'boom'};
    expect(api.fetchHappeningNear(lat: 1, lng: 2), throwsA(anything));
  });
}
