import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/geocoding.dart';
import '../lib/race_service.dart';

/// A failed race search throws rather than answering with no races: Races &
/// courses reads the throw as "Couldn't search races" with a retry, and an
/// empty list as "No races match these filters", so swallowing the failure
/// told an offline runner their filters matched nothing.
void main() {
  late SupabaseClient unreachable;

  setUp(() {
    // Port 9 (discard) is never listening, so the read fails on the wire.
    unreachable = SupabaseClient('http://127.0.0.1:9', 'eyJ.local.test');
  });

  tearDown(() {
    unreachable.dispose();
  });

  test('searchRaceListings throws when the read fails', () async {
    final service = RaceService.withClient(unreachable);
    await expectLater(service.searchRaceListings(query: '10K'), throwsA(anything));
  });

  test('a place sends its own radius, a position leaves it to the server',
      () async {
    final asked = <Map<String, String>>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      asked.add(req.uri.queryParameters);
      req.response
        ..headers.contentType = ContentType.json
        ..write('[]');
      await req.response.close();
    });
    final client =
        SupabaseClient('http://127.0.0.1:${server.port}', 'eyJ.local.test');
    addTearDown(() async {
      client.dispose();
      await server.close(force: true);
    });
    final service = RaceService.withClient(client);

    for (final radiusM in [20000.0, null]) {
      await service.searchRaceListings(
          near: GeocodedPlace(
              name: 'x', lng: -77.4, lat: 37.5, radiusM: radiusM, placeType: null));
    }

    expect(asked, hasLength(2));
    expect(asked.first['p_radius_m'], isNotNull);
    expect(asked.last['p_center_lat'], '37.5');
    expect(asked.last.containsKey('p_radius_m'), isFalse);
  });
}
