/// The Dart half of `apps/web/src/lib/social/club_place.test.ts`, and what the
/// phone then sends for `clubs.location_point` (decisions § 3445).
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/backend_timeout.dart';
import '../lib/club_place.dart';
import '../lib/geocoding.dart';
import '../lib/social_service.dart';

const _found = PlaceLookup.found(GeocodedPlace(
  name: 'Richmond',
  lng: -77.43,
  lat: 37.54,
  radiusM: 20000,
  placeType: 'place',
));
const _noMatch = PlaceLookup.noMatch();
const _outage = PlaceLookup.unavailable();
const _point = 'SRID=4326;POINT(-77.43 37.54)';

class _SilentHttp extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      Completer<http.StreamedResponse>().future;
}

Future<({ClubPlaceAnswer answer, List<String> lookups})> _placeFields(
  String typed,
  String? saved,
  PlaceLookup lookup, {
  bool withoutPlace = false,
  bool lacksPoint = false,
}) async {
  final lookups = <String>[];
  final answer = await clubPlaceFields(
    typed: typed,
    saved: saved,
    withoutPlace: withoutPlace,
    lacksPoint: () async => lacksPoint,
    lookup: (label) async {
      lookups.add(label);
      return lookup;
    },
  );
  return (answer: answer, lookups: lookups);
}

Matcher _sets(String? label, String? point) => isA<ClubPlaceSet>()
    .having((a) => a.place, 'place', (label: label, point: point));

void main() {
  test('a club is stored at the place found, longitude first', () {
    expect(clubPointFrom(_found), _point);
    expect(clubPointFrom(_noMatch), isNull);
  });

  test(
      'a new or changed place is looked up by its trimmed name and written with its point',
      () async {
    for (final saved in [null, 'Leeds']) {
      final r = await _placeFields(' Richmond ', saved, _found);
      expect(r.answer, _sets('Richmond', _point));
      expect(r.lookups, ['Richmond']);
    }
  });

  test('a changed place with no match drops the old point', () async {
    final r = await _placeFields('Nowhere', 'Leeds', _noMatch);
    expect(r.answer, _sets('Nowhere', null));
  });

  test('a cleared place drops the old point without a lookup', () async {
    final r = await _placeFields('  ', 'Leeds', _found);
    expect(r.answer, _sets(null, null));
    expect(r.lookups, isEmpty);
  });

  test(
      'an outage on a new or changed place asks, and going on anyway drops the old point',
      () async {
    for (final saved in [null, 'Leeds']) {
      final asked = await _placeFields('Richmond', saved, _outage);
      expect(asked.answer, isA<ClubPlaceUnavailable>());
      final skipped =
          await _placeFields('Richmond', saved, _outage, withoutPlace: true);
      expect(skipped.answer, _sets('Richmond', null));
      expect(skipped.lookups, isEmpty);
    }
  });

  test(
      'a place left alone is neither looked up nor written when the club has its point',
      () async {
    final kept = await _placeFields(' Leeds ', 'Leeds', _found);
    expect(kept.answer, isA<ClubPlaceKept>());
    expect(kept.lookups, isEmpty);
    final none = await _placeFields('', null, _found, lacksPoint: true);
    expect(none.answer, isA<ClubPlaceKept>());
    expect(none.lookups, isEmpty);
  });

  test('a place left alone on a club with no point gets one, and never asks',
      () async {
    final got =
        await _placeFields('Richmond', 'Richmond', _found, lacksPoint: true);
    expect(got.answer, _sets('Richmond', _point));
    expect(got.lookups, ['Richmond']);
    for (final lookup in [_noMatch, _outage]) {
      final r =
          await _placeFields('Richmond', 'Richmond', lookup, lacksPoint: true);
      expect(r.answer, isA<ClubPlaceKept>());
    }
  });

  test('a point check that never answers does not hold up the save', () async {
    final client = SupabaseClient('http://127.0.0.1:1', 'eyJ.local.test',
        httpClient: _SilentHttp());
    addTearDown(client.dispose);
    final social = SocialService.withClient(client);
    // The read's own time limit runs out at once.
    final answer = await runZoned(
      () => clubPlaceFields(
        typed: 'Leeds',
        saved: 'Leeds',
        withoutPlace: false,
        lacksPoint: () => social.clubLacksPoint('c1', 'Leeds'),
        lookup: (_) async => _found,
      ),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, d, f) => parent.createTimer(
            zone, d == kBackendLoadTimeout ? Duration.zero : d, f),
      ),
    ).timeout(const Duration(seconds: 5));
    expect(answer, isA<ClubPlaceKept>());
  });

  group('what the phone sends', () {
    late HttpServer server;
    late SupabaseClient client;
    final requests = <({String method, Uri uri, String body})>[];
    var status = 200;
    var reply = '[]';

    setUp(() async {
      requests.clear();
      status = 200;
      reply = '[]';
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final body = await utf8.decodeStream(req);
        requests.add((method: req.method, uri: req.uri, body: body));
        req.response
          ..statusCode = status
          ..headers.contentType = ContentType.json
          ..write(reply);
        await req.response.close();
      });
      client =
          SupabaseClient('http://127.0.0.1:${server.port}', 'eyJ.local.test');
    });

    tearDown(() async {
      client.dispose();
      await server.close(force: true);
    });

    Map<String, dynamic> sent() =>
        jsonDecode(requests.single.body) as Map<String, dynamic>;

    test('an edit that keeps the place sends neither column', () async {
      await SocialService.withClient(client).updateClub('c1', name: 'New name');
      expect(sent(), {'name': 'New name'});
    });

    test('an edit that changes the place sends both, a null point included',
        () async {
      await SocialService.withClient(client)
          .updateClub('c1', place: (label: 'Nowhere', point: null));
      expect(sent(), {'location_label': 'Nowhere', 'location_point': null});
    });

    test('a new club carries its point', () {
      final body = SocialService.buildCreateClubBody(
        ownerId: 'o1',
        name: 'C',
        slug: 'c',
        locationLabel: 'Richmond',
        locationPoint: _point,
        isPublic: true,
        joinPolicy: 'open',
      );
      expect(body['location_point'], _point);
    });

    test('the point check asks for this club, still at this place, off the map',
        () async {
      final social = SocialService.withClient(client);
      expect(await social.clubLacksPoint('c1', 'Richmond, VA'), isFalse);
      final q = requests.single.uri.queryParameters;
      expect(q['id'], 'eq.c1');
      expect(q['location_label'], 'eq.Richmond, VA');
      expect(q['location_point'], 'is.null');

      reply = '[{"id":"c1"}]';
      expect(await social.clubLacksPoint('c1', 'Richmond, VA'), isTrue);
    });

    test('a failed point check is a no', () async {
      status = 400;
      reply = '{"message":"refused","code":"42501"}';
      expect(
          await SocialService.withClient(client).clubLacksPoint('c1', 'Leeds'),
          isFalse);
    });
  });
}
