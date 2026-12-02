import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// Segments explore reads the whole catalogue and searches, filters and counts
/// it on the device. It used to read every column, full line included, under
/// a 500-row cap: ~15 MB at 500 segments, and the alphabetical tail silently
/// gone past it (decisions § 2728). The fake sits at the http boundary and
/// plays a server capping every response at `db.max-rows`; the PostgREST
/// builders and ApiClient above it are real.
class _FakeHttp extends http.BaseClient {
  final List<http.BaseRequest> requests = [];
  List<Map<String, dynamic>> rows = [];
  bool fail = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final page = requests.length;
    requests.add(request);
    if (fail) {
      return http.StreamedResponse(
        Stream.value(utf8.encode('{"message":"boom"}')),
        500,
        headers: {'content-type': 'application/json'},
        request: request,
      );
    }
    final limit = int.parse(request.url.queryParameters['limit']!);
    final take = limit < kPostgrestMaxRows ? limit : kPostgrestMaxRows;
    final body = rows.skip(page * kPostgrestMaxRows).take(take).toList();
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

Map<String, dynamic> _row(int i) => {
      'id': 's${i.toString().padLeft(5, '0')}',
      'name': 'Segment ${i.toString().padLeft(5, '0')}',
      'surface': 'trail',
      'region': 'Virginia, US',
      'distance_m': '5000.5',
      'elevation_m': 42,
      'preview': {
        'line': [
          [37.0, -77.0],
          [37.1, -77.1],
        ],
        'box': [37.0, -77.1, 37.1, -77.0],
      },
    };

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

  test('every segment arrives, past the old 500 cap and past db.max-rows',
      () async {
    const count = kPostgrestMaxRows + 201;
    fake.rows = [for (var i = 1; i <= count; i++) _row(i)];
    final segments = await api.fetchGlobalSegmentSummaries();
    expect(segments, hasLength(count));
    expect(segments.last.name, 'Segment ${count.toString().padLeft(5, '0')}');
    expect(fake.requests, hasLength(2));
    final first = fake.requests.first.url.queryParameters;
    expect(first['order'], 'name.asc.nullslast,id.asc.nullslast');
    expect(first['is_active'], 'eq.true');
    expect(first.containsKey('or'), isFalse);
    expect(fake.requests[1].url.queryParameters['or'],
        contains('name.gt."Segment 01000"'));
  });

  test('each row is read as its preview, never its line', () async {
    fake.rows = [_row(1)];
    final segments = await api.fetchGlobalSegmentSummaries();
    final select = fake.requests.single.url.queryParameters['select']!;
    expect(select.split(','), unorderedEquals(GlobalSegmentSummary.select.split(', ')));
    expect(select, isNot(contains('waypoints')));
    expect(select, isNot(contains('*')));
    final s = segments.single;
    expect(s.distanceM, 5000.5);
    expect(s.elevationM, 42);
    expect(s.region, 'Virginia, US');
    expect((s.preview as Map)['line'], hasLength(2));
  });

  test('a failed read throws rather than reading as an empty catalogue',
      () async {
    fake.fail = true;
    await expectLater(api.fetchGlobalSegmentSummaries(), throwsA(anything));
  });
}
