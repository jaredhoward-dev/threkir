import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/park_course_map_screen.dart';
import '../lib/screens/park_courses_screen.dart' show ParkPickedCourseCard;
import '../lib/walk_in.dart' show DirectionsEnd;
import '../lib/widgets/course_ends_card.dart' show openCourseDirections;

/// Every directions button to a park course goes where its course page's
/// does and says so (issue #1584, decisions § 2937): the park page's
/// picked-course card and the full-screen course map.

const _start = (lat: 37.4, lng: -78.4);

const _fromCarPark = {
  'line': [
    [-78.403, 37.4],
    [-78.4, 37.4],
  ],
  'distance_m': 270,
  'car_park': {'lat': 37.4003, 'lng': -78.4033},
};

const _fromTrail = {
  'line': [
    [-78.403, 37.4],
    [-78.4, 37.4],
  ],
  'distance_m': 270,
};

ParkCourseListing _course({Object? walkIn, String status = 'open'}) =>
    ParkCourseListing(
      course: ParkCourseRow(
        id: 'c1',
        parkId: 'p1',
        globalSegmentId: 's1',
        slug: 'lake-loop',
        courseShape: 'loop',
        status: status,
        geometrySource: 'osm',
        checkpoints: const [],
        seasonalClosures: const [],
        seasonOpenEnded: false,
        trailNames: const [],
        walkIn: walkIn,
        createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
      ),
      segment: GlobalSegmentRow(
        id: 's1',
        name: 'Lake Loop',
        waypoints: const [
          {'lat': 37.4, 'lng': -78.4},
          {'lat': 37.405, 'lng': -78.4},
        ],
        distanceM: 1100,
        elevationM: 45,
        surface: 'trail',
        isActive: true,
        createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
      ),
    );

Future<List<Uri>> _pumpCard(
  WidgetTester tester, {
  Object? walkIn,
  ({double lat, double lng})? start = _start,
}) async {
  final opened = <Uri>[];
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Builder(
        builder: (context) => ParkPickedCourseCard(
          course: _course(walkIn: walkIn),
          title: 'Lake Loop',
          colour: Colors.teal,
          recordLine: null,
          api: null,
          loadingRun: false,
          onRun: (_, _) {},
          start: start,
          onDirections: (to) => openCourseDirections(context, to, (uri) async {
            opened.add(uri);
            return true;
          }),
          onDetails: () {},
          onClose: () {},
        ),
      ),
    ),
  ));
  await tester.pump();
  return opened;
}

final _directions = find.byKey(const Key('park-picked-directions'));

Future<void> _pumpMap(
  WidgetTester tester, {
  DirectionsEnd? end,
}) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: MediaQuery(
      data: const MediaQueryData(size: Size(400, 800), disableAnimations: true),
      child: end == null
          ? ParkCourseMapScreen(
              name: 'Lake Loop',
              meta: '1.1 km · Trail',
              line: const [
                Waypoint(lat: 37.4, lng: -78.4),
                Waypoint(lat: 37.405, lng: -78.4),
              ],
              directionsTo: _start,
            )
          : ParkCourseMapScreen(
              name: 'Lake Loop',
              meta: '1.1 km · Trail',
              line: const [
                Waypoint(lat: 37.4, lng: -78.4),
                Waypoint(lat: 37.405, lng: -78.4),
              ],
              directionsTo: (lat: 37.4003, lng: -78.4033),
              directionsEnd: end,
            ),
    ),
  ));
  await tester.pump();
  await tester.pump();
}

/// The tile layer's timers outlive the frame.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  testWidgets('a walk from a car park: the picked card says so and sends '
      'directions to the car park, not the start line', (tester) async {
    final opened = await _pumpCard(tester, walkIn: _fromCarPark);
    expect(
      find.descendant(
        of: _directions,
        matching: find.text('Get directions to the car park'),
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Get directions to the car park'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Directions to the start'), findsNothing);
    await tester.tap(_directions);
    await tester.pump();
    expect(opened, hasLength(1));
    expect(Uri.decodeFull('${opened.single}'), contains('37.40030,-78.40330'));
  });

  testWidgets('a walk with no car park: the picked card sends directions to '
      'where the trail begins', (tester) async {
    final opened = await _pumpCard(tester, walkIn: _fromTrail);
    expect(
      find.descendant(
        of: _directions,
        matching: find.text('Get directions to the trail'),
      ),
      findsOneWidget,
    );
    await tester.tap(_directions);
    await tester.pump();
    expect(Uri.decodeFull('${opened.single}'), contains('37.40000,-78.40300'));
  });

  testWidgets('no walk, or a stored value that is not one: Directions to the '
      'start line, as before', (tester) async {
    for (final walkIn in [null, '270 m']) {
      final opened = await _pumpCard(tester, walkIn: walkIn);
      expect(
        find.descendant(of: _directions, matching: find.text('Directions')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Directions to the start'), findsOneWidget);
      await tester.tap(_directions);
      await tester.pump();
      expect(
        Uri.decodeFull('${opened.single}'),
        contains('37.40000,-78.40000'),
      );
    }
  });

  testWidgets('a course the park page withholds the start of offers no '
      'directions, stored walk or not', (tester) async {
    await _pumpCard(tester, walkIn: _fromCarPark, start: null);
    expect(_directions, findsNothing);
    // The name is still the way to the course's page (issue #1631 rule 4).
    expect(find.byKey(const Key('park-picked-details')), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.byType(OutlinedButton), findsNothing);
  });

  testWidgets('the full-screen course map names where its Directions go',
      (tester) async {
    final button = find.byKey(const Key('park-course-map-directions'));
    await _pumpMap(tester, end: DirectionsEnd.carPark);
    expect(
      find.descendant(
        of: button,
        matching: find.text('Get directions to the car park'),
      ),
      findsOneWidget,
    );
    await _pumpMap(tester, end: DirectionsEnd.trail);
    expect(
      find.descendant(
        of: button,
        matching: find.text('Get directions to the trail'),
      ),
      findsOneWidget,
    );
    await _pumpMap(tester);
    expect(
      find.descendant(of: button, matching: find.text('Directions')),
      findsOneWidget,
    );
    await _unmount(tester);
  });
}
