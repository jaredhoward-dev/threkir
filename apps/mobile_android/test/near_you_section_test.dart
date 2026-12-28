import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart'
    show PermissionDeniedException, Position;

import '../lib/geocoding.dart' show GeocodedPlace, PlaceLookup;
import '../lib/known_place.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/club_detail_screen.dart';
import '../lib/screens/event_detail_screen.dart';
import '../lib/screens/group_run_screen.dart';
import '../lib/screens/public_route_screen.dart';
import '../lib/screens/race_detail_screen.dart';
import '../lib/social_service.dart';
import '../lib/widgets/near_you_section.dart';

class _Api extends ApiClient {
  final courseReads = <String>[];

  @override
  String? get userId => 'u1';

  @override
  Future<({ParkListing park, ParkCourseListing course})?> fetchParkCourseById(
      String courseId) async {
    courseReads.add(courseId);
    throw Exception('offline');
  }
}

/// Answers the posted run's page reads: the run is gone, so the page stays
/// itself and reads nothing more.
class _Social extends SocialService {
  @override
  Future<({String slug, String kind, String name})?> fetchEventClubRef(
          String eventId) async =>
      null;
}

HappeningNearRow _row(String kind, String id, double distanceM,
        {Map<String, dynamic> details = const {}, DateTime? startsAt}) =>
    HappeningNearRow(
      kind: kind,
      id: id,
      name: 'Name $id',
      distanceM: distanceM,
      details: details,
      startsAt: startsAt,
    );

Position _fix(double lat, double lng) => Position(
      latitude: lat,
      longitude: lng,
      timestamp: DateTime.utc(2026, 12, 13),
      accuracy: 5,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

Future<void> _pump(
  WidgetTester tester, {
  KnownPlace? place = (lat: 37.5, lng: -77.5),
  KnownPlaceSource source = KnownPlaceSource.fix,
  ApiClient? api,
  SocialService? social,
  required Future<List<HappeningNearRow>> Function(KnownPlace) fetch,
  Future<Position> Function()? locate,
  Future<PlaceLookup> Function(String)? geocoder,
}) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: SingleChildScrollView(
        child: NearYouSection(
          api: api ?? _Api(),
          social: social,
          knownPlace: () async =>
              place == null ? null : (place: place, source: source),
          locate: locate ?? () async => throw StateError('no fix'),
          geocoder: geocoder,
          fetch: fetch,
        ),
      ),
    ),
  ));
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('with no known place it asks, and never reads', (tester) async {
    var reads = 0;
    await _pump(tester, place: null, fetch: (_) async {
      reads++;
      return const [];
    });
    expect(find.byKey(const ValueKey('near-you')), findsOneWidget);
    expect(find.byKey(const ValueKey('near-you-ask')), findsOneWidget);
    expect(
        find.text('See runs, clubs, races and courses close to you. '
            'Your location is used to look and is not saved.'),
        findsOneWidget);
    expect(find.byKey(const ValueKey('near-you-use-location')), findsOneWidget);
    expect(find.byKey(const ValueKey('near-you-type-place')), findsOneWidget);
    expect(reads, 0);
  });

  testWidgets('Use my location reads around the fix', (tester) async {
    final asked = <KnownPlace>[];
    await _pump(
      tester,
      place: null,
      locate: () async => _fix(51.5, -0.1),
      fetch: (p) async {
        asked.add(p);
        return [_row('route', 'r1', 1200, details: const {'distance_m': 5000})];
      },
    );
    await tester.tap(find.byKey(const ValueKey('near-you-use-location')));
    await tester.pump();
    await tester.pump();
    expect(asked.single, (lat: 51.5, lng: -0.1));
    expect(find.byKey(const ValueKey('near-you-row-route-r1')), findsOneWidget);
    expect(find.text('Near your location'), findsOneWidget);
  });

  testWidgets('a refused location says so with Open settings, no fix offers '
      'another try, and the ask card stays', (tester) async {
    Object? error = const PermissionDeniedException('denied');
    await _pump(tester,
        place: null,
        fetch: (_) async => const [],
        locate: () async => error == null ? _fix(51.5, -0.1) : throw error);
    final use = find.byKey(const ValueKey('near-you-use-location'));
    await tester.tap(use);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('near-you-ask')), findsOneWidget);
    expect(find.text('Location is off for this app. Turn it on in Settings.'),
        findsOneWidget);
    expect(find.byKey(const Key('locate-open-settings')), findsOneWidget);

    error = StateError('no fix');
    await tester.tap(use);
    await tester.pump();
    await tester.pump();
    expect(find.text("Couldn't get your location."), findsOneWidget);
    error = null;
    await tester.tap(find.byKey(const Key('locate-try-again')));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('near-you-ask')), findsNothing);
  });

  testWidgets('a typed place is looked up and named', (tester) async {
    await _pump(
      tester,
      place: null,
      geocoder: (q) async => const PlaceLookup.found(GeocodedPlace(
          name: 'Richmond', lng: -77.4, lat: 37.5, radiusM: 9000, placeType: null)),
      fetch: (_) async => [_row('club', 'c1', 800)],
    );
    await tester.tap(find.byKey(const ValueKey('near-you-type-place')));
    await tester.pump();
    await tester.enterText(
        find.byKey(const ValueKey('near-you-place-field')), 'richmond');
    await tester.tap(find.byKey(const ValueKey('near-you-place-submit')));
    await tester.pump();
    await tester.pump();
    expect(find.text('Near Richmond'), findsOneWidget);
    expect(find.byKey(const ValueKey('near-you-row-club-c1')), findsOneWidget);
    expect(find.byKey(const ValueKey('near-you-place-field')), findsNothing);
  });

  testWidgets('a place nobody can find says so and keeps the field',
      (tester) async {
    await _pump(tester,
        place: null,
        geocoder: (_) async => const PlaceLookup.noMatch(),
        fetch: (_) async => const []);
    await tester.tap(find.byKey(const ValueKey('near-you-type-place')));
    await tester.pump();
    await tester.enterText(
        find.byKey(const ValueKey('near-you-place-field')), 'zzzz');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.pump();
    expect(find.text("Couldn't find that place."), findsOneWidget);
    expect(find.byKey(const ValueKey('near-you-place-field')), findsOneWidget);
  });

  testWidgets('a place lookup outage reads differently from no match',
      (tester) async {
    await _pump(tester,
        place: null,
        geocoder: (_) async => const PlaceLookup.unavailable(),
        fetch: (_) async => const []);
    await tester.tap(find.byKey(const ValueKey('near-you-type-place')));
    await tester.pump();
    await tester.enterText(
        find.byKey(const ValueKey('near-you-place-field')), 'richmond');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.pump();
    expect(find.text('Place search is unavailable right now.'), findsOneWidget);
    expect(find.text("Couldn't find that place."), findsNothing);
    expect(find.byKey(const ValueKey('near-you-place-field')), findsOneWidget);
  });

  testWidgets('Change opens the place field over the rows', (tester) async {
    await _pump(tester, fetch: (_) async => [_row('route', 'r1', 10)]);
    await tester.tap(find.byKey(const ValueKey('near-you-change')));
    await tester.pump();
    expect(find.byKey(const ValueKey('near-you-place-field')), findsOneWidget);
    expect(find.byKey(const ValueKey('near-you-row-route-r1')), findsOneWidget);
  });

  testWidgets('rows come one per kind in order, each with its meta line',
      (tester) async {
    await _pump(tester, fetch: (_) async => [
          _row('route', 'r1', 1500, details: const {'distance_m': 8000}),
          _row('park_course', 'p1', 2500),
          _row('race', 'x1', 12000,
              details: const {'race_date': '2027-03-06', 'distance_m': 10000}),
          _row('club', 'c1', 900, details: const {'member_count': 12}),
          _row('event', 'e1', 900,
              startsAt: DateTime.utc(2026, 12, 19, 13),
              details: const {
                'club_name': 'Riverside Runners',
                'timezone': 'America/New_York',
              }),
          _row('event', 'e2', 100),
        ]);
    final keys = [
      'near-you-row-event-e1',
      'near-you-row-club-c1',
      'near-you-row-race-x1',
      'near-you-row-park_course-p1',
      'near-you-row-route-r1',
    ];
    double? last;
    for (final k in keys) {
      final y = tester.getTopLeft(find.byKey(ValueKey(k))).dy;
      if (last != null) expect(y, greaterThan(last), reason: k);
      last = y;
    }
    expect(find.byKey(const ValueKey('near-you-row-event-e2')), findsNothing);
    expect(find.text('Riverside Runners · Sat 8:00 AM · 0.9 km away'),
        findsOneWidget);
    expect(find.text('Club · 12 members · 0.9 km away'), findsOneWidget);
    expect(find.text('Race · Mar 6, 2027 · 10 km · 12 km away'), findsOneWidget);
    expect(
        find.text('Park course · run any time · 2.5 km away'), findsOneWidget);
    expect(find.text('Route · 8 km · 1.5 km away'), findsOneWidget);
    expect(find.byIcon(Icons.event), findsOneWidget);
    expect(find.byIcon(Icons.groups_outlined), findsOneWidget);
    expect(find.byIcon(Icons.flag_outlined), findsOneWidget);
    expect(find.byIcon(Icons.park_outlined), findsOneWidget);
    expect(find.byIcon(Icons.route), findsOneWidget);
  });

  testWidgets('an event on a park course names the course (issue #1627)',
      (tester) async {
    await _pump(tester, fetch: (_) async => [
          _row('event', 'e1', 900,
              startsAt: DateTime.utc(2026, 12, 19, 13),
              details: const {
                'club_name': 'Riverside Runners',
                'timezone': 'America/New_York',
                'park_course': {
                  'id': 'pc1',
                  'slug': 'lake-loop',
                  'status': 'open',
                  'season_reopens_on': null,
                  'global_segments': {
                    'name': 'Lake Loop 5 km',
                    'distance_m': 5000,
                  },
                  'parks': {
                    'name': 'Pocahontas State Park',
                    'slug': 'pocahontas',
                    'region_code': 'US-VA',
                  },
                },
              }),
        ]);
    // The course follows the club and comes before the start time.
    expect(find.textContaining('Riverside Runners · Runs Lake Loop 5 km · Sat'),
        findsOneWidget);
  });

  testWidgets('a failed read shows the error, and Retry reads again',
      (tester) async {
    var reads = 0;
    await _pump(tester, fetch: (_) async {
      if (reads++ == 0) throw Exception('offline');
      return [_row('route', 'r1', 10)];
    });
    expect(find.byKey(const ValueKey('near-you-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('near-you-loading')), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('near-you-error')), findsNothing);
    expect(find.byKey(const ValueKey('near-you-row-route-r1')), findsOneWidget);
  });

  testWidgets('a read that never answers ends in the error state',
      (tester) async {
    await _pump(tester,
        fetch: (_) => Completer<List<HappeningNearRow>>().future);
    expect(find.byKey(const ValueKey('near-you-loading')), findsOneWidget);
    await tester.pump(const Duration(seconds: 21));
    expect(find.byKey(const ValueKey('near-you-error')), findsOneWidget);
  });

  testWidgets('the fallback row shows what can be joined from anywhere',
      (tester) async {
    await _pump(tester,
        fetch: (_) async =>
            const [HappeningNearRow(kind: 'fallback', fallback: true)]);
    expect(find.byKey(const ValueKey('near-you-fallback')), findsOneWidget);
    expect(
        find.text('Nothing near you yet. '
            'Here is what you can join from anywhere.'),
        findsOneWidget);
    expect(find.text('Challenges'), findsOneWidget);
    expect(find.text('Start a club'), findsOneWidget);
    expect(find.text('Add a race'), findsOneWidget);
  });

  testWidgets('the place line says where the place came from', (tester) async {
    const lines = {
      KnownPlaceSource.fix: 'Near your location',
      KnownPlaceSource.mapView: 'Near where you last looked on the map',
      KnownPlaceSource.runStart: 'Near where your last run started',
    };
    for (final MapEntry(key: source, value: line) in lines.entries) {
      await _pump(tester,
          source: source, fetch: (_) async => [_row('route', 'r1', 10)]);
      expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('near-you-place')))
              .data,
          line,
          reason: '$source');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('Use my location after Type a place drops the place field',
      (tester) async {
    await _pump(
      tester,
      place: null,
      locate: () async => _fix(51.5, -0.1),
      fetch: (_) async => [_row('route', 'r1', 1200)],
    );
    await tester.tap(find.byKey(const ValueKey('near-you-type-place')));
    await tester.pump();
    await tester.enterText(
        find.byKey(const ValueKey('near-you-place-field')), 'rich');
    await tester.tap(find.byKey(const ValueKey('near-you-use-location')));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('near-you-row-route-r1')), findsOneWidget);
    expect(find.byKey(const ValueKey('near-you-place-field')), findsNothing);
    expect(find.text('Near your location'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('near-you-change')));
    await tester.pump();
    expect(
        tester
            .widget<TextField>(
                find.byKey(const ValueKey('near-you-place-field')))
            .controller
            ?.text,
        isEmpty);
  });

  testWidgets('a park course whose read fails says so and stays put',
      (tester) async {
    final api = _Api();
    await _pump(tester, api: api, fetch: (_) async => [
          _row('park_course', 'p1', 2500, details: const {
            'park_id': 'park1',
            'park_name': 'Pocahontas State Park',
            'park_slug': 'pocahontas',
            'park_region_code': 'US-VA',
            'course_slug': 'lake-loop',
          }),
        ]);
    await tester.tap(find.byKey(const ValueKey('near-you-row-park_course-p1')));
    await tester.pump();
    await tester.pump();
    expect(api.courseReads, ['p1']);
    expect(find.text("Couldn't open this course."), findsOneWidget);
    expect(
        find.byKey(const ValueKey('near-you-row-park_course-p1')), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  group('pressing a row lands on its screen', () {
    final cases = <(String, String, Map<String, dynamic>, Type)>[
      ('club', 'c1', {'slug': 'rrr'}, ClubDetailScreen),
      ('route', 'r1', {}, PublicRouteScreen),
      ('event', 'e1', {'club_slug': 'rrr'}, EventDetailScreen),
      ('race', 'x1', {}, RaceDetailScreen),
    ];
    for (final (kind, id, details, screen) in cases) {
      testWidgets('$kind row opens $screen', (tester) async {
        await _pump(tester,
            fetch: (_) async => [_row(kind, id, 900, details: details)]);
        expect(find.byType(screen), findsNothing);
        await tester.tap(find.byKey(ValueKey('near-you-row-$kind-$id')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(screen), findsOneWidget);
      });
    }

    // Issue #1623: a posted run is an event whose club is a hidden host
    // club, so it must open its own page and never the club event page.
    testWidgets('a posted run opens its own page', (tester) async {
      await _pump(tester,
          social: _Social(),
          fetch: (_) async => [
                _row('event', 'e1', 900, details: {
                  'club_slug': 'host-0123456789ab',
                  'host_run': true,
                }),
              ]);
      await tester.tap(find.byKey(const ValueKey('near-you-row-event-e1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
          tester.widget<GroupRunScreen>(find.byType(GroupRunScreen)).eventId,
          'e1');
      expect(find.byType(EventDetailScreen), findsNothing);
    });

    testWidgets('a club event still opens the club event page',
        (tester) async {
      await _pump(tester,
          social: _Social(),
          fetch: (_) async => [
                _row('event', 'e2', 900,
                    details: {'club_slug': 'rrr', 'host_run': false}),
              ]);
      await tester.tap(find.byKey(const ValueKey('near-you-row-event-e2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
          tester
              .widget<EventDetailScreen>(find.byType(EventDetailScreen))
              .clubSlug,
          'rrr');
      expect(find.byType(GroupRunScreen), findsNothing);
    });

    testWidgets('a club row without a slug stays on the section',
        (tester) async {
      await _pump(tester, fetch: (_) async => [_row('club', 'c1', 900)]);
      await tester.tap(find.byKey(const ValueKey('near-you-row-club-c1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ClubDetailScreen), findsNothing);
      expect(find.byKey(const ValueKey('near-you-row-club-c1')), findsOneWidget);
    });
  });

  group('This week near you row', () {
    final now = DateTime.parse('2026-12-13T10:30:00Z');
    final tempo = _row('event', 'e7', 1800,
        details: const {'club_slug': 'rrr', 'timezone': 'UTC'},
        startsAt: DateTime.parse('2026-12-15T18:00:00Z'));

    Future<void> pumpWeek(
      WidgetTester tester, {
      KnownPlace? place = (lat: 37.5, lng: -77.5),
      SocialService? social,
      required Future<List<HappeningNearRow>> Function(KnownPlace) fetch,
    }) async {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                const SizedBox(key: ValueKey('above'), height: 40),
                NearYouWeekRow(
                  api: _Api(),
                  social: social,
                  margin: const EdgeInsets.only(top: 16),
                  knownPlace: () async => place == null
                      ? null
                      : (place: place, source: KnownPlaceSource.fix),
                  fetch: fetch,
                  now: () => now,
                ),
                const SizedBox(key: ValueKey('below'), height: 40),
              ],
            ),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
    }

    void expectHidden(WidgetTester tester) {
      expect(find.byKey(const ValueKey('near-you-week')), findsNothing);
      expect(find.text('This week near you'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.getTopLeft(find.byKey(const ValueKey('below'))).dy,
          tester.getBottomLeft(find.byKey(const ValueKey('above'))).dy);
      expect(tester.takeException(), isNull);
    }

    testWidgets('shows the one dated item under its heading', (tester) async {
      await pumpWeek(tester,
          fetch: (_) async => [
                _row('club', 'c1', 100, details: const {'slug': 'rrr'}),
                _row('park_course', 'p1', 200),
                tempo,
                _row('race', 'x1', 50,
                    details: const {'race_date': '2026-12-18'}),
              ]);
      expect(find.byKey(const ValueKey('near-you-week')), findsOneWidget);
      expect(find.text('This week near you'), findsOneWidget);
      expect(find.byKey(const ValueKey('near-you-week-row')), findsOneWidget);
      expect(find.text('Name e7'), findsOneWidget);
      expect(find.text('Name x1'), findsNothing);
      expect(find.text('Name c1'), findsNothing);
    });

    testWidgets('pressing an event opens its page', (tester) async {
      await pumpWeek(tester, fetch: (_) async => [tempo]);
      await tester.tap(find.byKey(const ValueKey('near-you-week-row')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(EventDetailScreen), findsOneWidget);
    });

    testWidgets('pressing a posted run opens its own page', (tester) async {
      await pumpWeek(tester,
          social: _Social(),
          fetch: (_) async => [
                _row('event', 'e8', 1800,
                    details: const {
                      'club_slug': 'host-0123456789ab',
                      'host_run': true,
                      'timezone': 'UTC',
                    },
                    startsAt: DateTime.parse('2026-12-15T18:00:00Z')),
              ]);
      await tester.tap(find.byKey(const ValueKey('near-you-week-row')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
          tester.widget<GroupRunScreen>(find.byType(GroupRunScreen)).eventId,
          'e8');
      expect(find.byType(EventDetailScreen), findsNothing);
    });

    testWidgets('pressing a race opens its page', (tester) async {
      await pumpWeek(tester,
          fetch: (_) async => [
                _row('race', 'x1', 900,
                    details: const {'race_date': '2026-12-16'}),
              ]);
      expect(find.text('Name x1'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('near-you-week-row')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(RaceDetailScreen), findsOneWidget);
    });

    testWidgets('builds nothing when nothing dated falls in the week',
        (tester) async {
      await pumpWeek(tester,
          fetch: (_) async => [
                _row('club', 'c1', 100, details: const {'slug': 'rrr'}),
                _row('park_course', 'p1', 200),
                _row('route', 'r1', 300),
                _row('event', 'e9', 400,
                    details: const {'club_slug': 'rrr', 'timezone': 'UTC'},
                    startsAt: DateTime.parse('2026-12-22T18:00:00Z')),
                _row('race', 'x9', 500,
                    details: const {'race_date': '2027-01-20'}),
              ]);
      expectHidden(tester);
    });

    testWidgets('builds nothing when the read fails', (tester) async {
      await pumpWeek(tester, fetch: (_) async => throw Exception('offline'));
      expectHidden(tester);
    });

    testWidgets('with no known place it never reads and builds nothing',
        (tester) async {
      var reads = 0;
      await pumpWeek(tester, place: null, fetch: (_) async {
        reads++;
        return [tempo];
      });
      expect(reads, 0);
      expectHidden(tester);
    });

    testWidgets('builds nothing while the read is still in flight',
        (tester) async {
      final pending = Completer<List<HappeningNearRow>>();
      await pumpWeek(tester, fetch: (_) => pending.future);
      expectHidden(tester);
      pending.complete([tempo]);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('near-you-week-row')), findsOneWidget);
    });
  });
}
