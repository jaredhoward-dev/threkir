import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// The round's new reads and writes at the http boundary: Explore's Events
/// layer (issue #1596), the saved place behind the `saved_place` gate
/// (issue #1586 S7) and a park course's line spread (issue #1588). The
/// PostgREST builders and ApiClient are real; the fake answers each path with
/// a canned body, or plays a server capping every page at [_FakeHttp.cap]
/// rows for the walked read.
class _FakeHttp extends http.BaseClient {
  final int cap = kPostgrestMaxRows;
  final List<http.Request> requests = [];
  final Map<String, Object?> bodyByPath = {};
  final Map<String, List<Map<String, dynamic>>> pagedByPath = {};
  final Set<String> failPaths = {};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request as http.Request);
    final path = request.url.path;
    http.StreamedResponse reply(int status, Object? body) =>
        http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode(body))),
          status,
          headers: {'content-type': 'application/json'},
          request: request,
        );
    if (failPaths.any(path.endsWith)) {
      return reply(500, {'message': 'boom'});
    }
    for (final e in pagedByPath.entries) {
      if (!path.endsWith(e.key)) continue;
      final page = to(e.key).length - 1;
      final limit = int.parse(request.url.queryParameters['limit']!);
      return reply(
          200, e.value.skip(page * cap).take(limit < cap ? limit : cap).toList());
    }
    for (final e in bodyByPath.entries) {
      if (path.endsWith(e.key)) return reply(200, e.value);
    }
    return reply(404, {'message': 'no route for $path'});
  }

  List<http.Request> to(String pathSuffix) =>
      requests.where((r) => r.url.path.endsWith(pathSuffix)).toList();
}

const _eventsPath = '/rest/v1/rpc/public_events_in_bbox';
const _gatePath = '/rest/v1/rpc/saved_place_enabled';
const _setPath = '/rest/v1/rpc/set_saved_place';
const _clearPath = '/rest/v1/rpc/clear_saved_place';
const _rowPath = '/rest/v1/user_saved_places';
const _spreadPath = '/rest/v1/rpc/park_course_line_spread';

void main() {
  late _FakeHttp fake;
  late SupabaseClient client;
  late ApiClient api;

  setUp(() {
    fake = _FakeHttp();
    client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
    api = ApiClient.withClient(client);
  });

  tearDown(() => client.dispose());

  group('fetchPublicEventsInBbox', () {
    test('sends the bbox by GET and maps each row to a pin', () async {
      fake.bodyByPath[_eventsPath] = [
        {
          'id': 'e1',
          'title': 'Tuesday tempo',
          'starts_at': '2027-01-05T23:00:00Z',
          'timezone': 'America/New_York',
          'recurrence_freq': 'weekly',
          'recurrence_byday': ['TU', 7],
          'recurrence_until': '2027-06-01T00:00:00Z',
          'recurrence_count': 20,
          'club_id': 'c1',
          'club_name': 'River Runners',
          'club_slug': 'river-runners',
          'lat': 37,
          'lng': -77.5,
        },
        {
          'id': 'e2',
          'title': null,
          'starts_at': '2027-01-09T14:00:00Z',
          'club_id': 'c2',
          'club_name': null,
          'lat': 38.1,
          'lng': -78,
        },
      ];
      final pins = await api.fetchPublicEventsInBbox(
          minLng: -79, minLat: 36, maxLng: -76, maxLat: 39);

      final req = fake.to(_eventsPath).single;
      expect(req.method, 'GET');
      expect(req.url.queryParameters['p_min_lng'], '-79.0');
      expect(req.url.queryParameters['p_min_lat'], '36.0');
      expect(req.url.queryParameters['p_max_lng'], '-76.0');
      expect(req.url.queryParameters['p_max_lat'], '39.0');

      expect(pins, hasLength(2));
      final a = pins.first;
      expect([a.id, a.title, a.timezone, a.recurrenceFreq, a.clubId, a.clubName, a.clubSlug],
          ['e1', 'Tuesday tempo', 'America/New_York', 'weekly', 'c1', 'River Runners', 'river-runners']);
      expect(a.startsAt, DateTime.utc(2027, 1, 5, 23));
      expect(a.recurrenceByday, ['TU']);
      expect(a.recurrenceUntil, DateTime.utc(2027, 6));
      expect(a.recurrenceCount, 20);
      expect([a.lat, a.lng], [37.0, -77.5]);
      final b = pins[1];
      expect([b.title, b.clubName, b.clubSlug, b.recurrenceFreq], ['', '', null, null]);
    });

    test('rethrows a failed read rather than showing no events', () async {
      fake.failPaths.add(_eventsPath);
      await expectLater(
          api.fetchPublicEventsInBbox(minLng: 0, minLat: 0, maxLng: 1, maxLat: 1),
          throwsA(isA<PostgrestException>()));
    });
  });

  group('saved place', () {
    test('savedPlaceEnabled is true only on a literal true', () async {
      fake.bodyByPath[_gatePath] = true;
      expect(await api.savedPlaceEnabled(), isTrue);
      expect(fake.to(_gatePath).single.method, 'GET');
      fake.bodyByPath[_gatePath] = 'true';
      expect(await api.savedPlaceEnabled(), isFalse);
    });

    test('savedPlaceEnabled fails closed on a failed read', () async {
      fake.failPaths.add(_gatePath);
      expect(await api.savedPlaceEnabled(), isFalse);
    });

    test('saveMyPlace sends only p_lat and p_lng and reads the row back',
        () async {
      fake.bodyByPath[_setPath] = {
        'user_id': 'u1',
        'lat': 37.33,
        'lng': -78.2,
        'updated_at': '2026-12-12T12:00:00Z',
      };
      final row = await api.saveMyPlace(37.33412, -78.20367);
      final req = fake.to(_setPath).single;
      expect(req.method, 'POST');
      expect(jsonDecode(req.body), {'p_lat': 37.33412, 'p_lng': -78.20367});
      expect([row.userId, row.lat, row.lng], ['u1', 37.33, -78.2]);
    });

    test('saveMyPlace throws when the server refuses it', () async {
      fake.failPaths.add(_setPath);
      await expectLater(api.saveMyPlace(1, 2), throwsA(isA<PostgrestException>()));
    });

    test('clearMySavedPlace calls clear_saved_place and throws on failure',
        () async {
      fake.bodyByPath[_clearPath] = null;
      await api.clearMySavedPlace();
      expect(fake.to(_clearPath).single.method, 'POST');
      fake.failPaths.add(_clearPath);
      await expectLater(api.clearMySavedPlace(), throwsA(isA<PostgrestException>()));
    });

    test('fetchMySavedPlace is null signed out, before any wire call',
        () async {
      expect(await api.fetchMySavedPlace(), isNull);
      expect(fake.requests, isEmpty);
    });

    group('signed in', () {
      setUp(() async {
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
      });

      test('fetchMySavedPlace reads the owner\'s row and maps it', () async {
        fake.bodyByPath[_rowPath] = [
          {
            'user_id': 'u1',
            'lat': 38.5,
            'lng': '-78.68',
            'updated_at': '2026-12-12T12:00:00Z',
          },
        ];
        final row = await api.fetchMySavedPlace();
        final req = fake.to(_rowPath).single;
        expect(req.method, 'GET');
        expect(req.url.queryParameters['select'], '*');
        expect([row!.userId, row.lat, row.lng, row.updatedAt],
            ['u1', 38.5, -78.68, DateTime.utc(2026, 12, 12, 12)]);
      });

      test('fetchMySavedPlace is null when the runner saved none', () async {
        fake.bodyByPath[_rowPath] = <Object>[];
        expect(await api.fetchMySavedPlace(), isNull);
        expect(fake.to(_rowPath), hasLength(1));
      });

      test('fetchMySavedPlace throws on a failed read rather than reading '
          'as no place', () async {
        fake.failPaths.add(_rowPath);
        await expectLater(
            api.fetchMySavedPlace(), throwsA(isA<PostgrestException>()));
      });
    });
  });

  group('fetchParkCourseLineSpread', () {
    test('walks every station by station_m and skips non-numeric rows',
        () async {
      const n = kPostgrestMaxRows + 3;
      fake.pagedByPath[_spreadPath] = [
        for (var i = 0; i < n; i++)
          if (i == 5)
            {'station_m': i * 10, 'iqr_m': null}
          else if (i == 6)
            {'station_m': '60', 'iqr_m': 4.0}
          else
            {'station_m': i * 10, 'iqr_m': 2.5 + i / 1000},
      ];
      final spread = await api.fetchParkCourseLineSpread('course-1');

      expect(spread, hasLength(n - 2));
      expect(spread.first, (stationM: 0, iqrM: 2.5));
      expect(spread.map((s) => s.stationM), isNot(contains(50)));
      expect(spread.map((s) => s.stationM), isNot(contains(60)));
      expect(spread.last.stationM, (n - 1) * 10);

      final reqs = fake.to(_spreadPath);
      expect(reqs, hasLength(2));
      expect(reqs.first.method, 'GET');
      expect(reqs.first.url.queryParameters['p_course_id'], 'course-1');
      expect(reqs.first.url.queryParameters['order'], 'station_m.asc.nullslast');
      expect(reqs.first.url.queryParameters.containsKey('or'), isFalse);
      expect(reqs[1].url.queryParameters['or'],
          contains('station_m.gt."${(kPostgrestMaxRows - 1) * 10}"'));
    });

    test('a failed page fails the read', () async {
      fake.failPaths.add(_spreadPath);
      await expectLater(api.fetchParkCourseLineSpread('course-1'),
          throwsA(isA<PostgrestException>()));
    });
  });
}
