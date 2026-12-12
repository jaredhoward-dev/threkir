import 'package:core_models/core_models.dart' show Waypoint;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart'
    show FlutterMap, PolylineLayer, StrokePattern;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../lib/course_jump.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/park_courses.dart' show CourseEnds;
import '../lib/screens/park_course_map_screen.dart';
import '../lib/walk_in.dart';
import '../lib/widgets/course_ends_card.dart';
import '../lib/widgets/course_line.dart' show CourseLine;
import '../lib/widgets/park_course_map.dart';

const _lat = 37.4;
const _lng = -78.4;
const _mPerDegLat = 111320.0;

/// 1 km north.
final _line = [
  for (var i = 0; i <= 10; i++)
    Waypoint(lat: _lat + 100.0 * i / _mPerDegLat, lng: _lng),
];

/// 270 m of trail reaching the start from the west, outside the course's box.
final _walk = parseWalkIn({
  'line': [
    [_lng - 0.003, _lat],
    [_lng - 0.0015, _lat],
    [_lng, _lat],
  ],
  'distance_m': 270,
  'car_park': {'lat': _lat + 0.0003, 'lng': _lng - 0.0033},
})!;

final _walkNoLot = parseWalkIn({
  'line': [
    [_lng - 0.003, _lat],
    [_lng, _lat],
  ],
  'distance_m': 1700,
})!;

final _mapKey = GlobalKey<ParkCourseMapState>();
final _walkLayer = find.byKey(const ValueKey('park-course-walk-in'));
final _walkKey = find.byKey(const Key('park-course-legend-walk-in'));

Widget _app(Widget home) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: const MediaQueryData(
            size: Size(400, 800), disableAnimations: true),
        child: home,
      ),
    );

Future<void> _pumpPageMap(WidgetTester tester, {CourseWalkIn? walk}) async {
  await tester.pumpWidget(_app(Scaffold(
    body: SingleChildScrollView(
      child: SizedBox(
        width: 400,
        child: Column(
          children: [
            ParkCourseMap(key: _mapKey, line: _line, walkIn: walk?.line),
            ParkCourseMapLegend(
              line: _line,
              checkpointCount: 0,
              hasWalkIn: walk != null,
            ),
          ],
        ),
      ),
    ),
  )));
  await tester.pump();
}

Future<void> _pumpCard(
  WidgetTester tester, {
  CourseWalkIn? walk,
  required List<Uri> opened,
}) async {
  await tester.pumpWidget(_app(Scaffold(
    body: SingleChildScrollView(
      child: CourseEndsCard(
        ends: const CourseEnds((lat: _lat, lng: _lng), null),
        walkIn: walk,
        launch: (uri) async {
          opened.add(uri);
          return true;
        },
      ),
    ),
  )));
  await tester.pump();
}

/// The tile layer's load and retry timers outlive the frame; unmount the map
/// and let them run out so the test ends with none pending.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

String _button(WidgetTester tester) => tester
    .widget<Text>(find.descendant(
      of: find.byKey(const Key('course-ends-get-directions')),
      matching: find.byType(Text),
    ))
    .data!;

void main() {
  group('the course page map', () {
    testWidgets('draws the walk dashed under the course, names it in the key '
        'and opens with the walk in view', (tester) async {
      await _pumpPageMap(tester, walk: _walk);
      final layer = tester.widget<PolylineLayer>(_walkLayer);
      expect(layer.polylines, hasLength(2));
      expect(layer.polylines.last.pattern,
          StrokePattern.dashed(segments: const [5, 5]));
      expect(layer.polylines.last.points.first, LatLng(_lat, _lng - 0.003));
      final layers = tester.widget<FlutterMap>(find.byType(FlutterMap)).children;
      expect(
        layers.indexOf(layer),
        lessThan(layers.indexWhere((w) => w is CourseLine)),
      );
      expect(
        find.descendant(of: _walkKey, matching: find.text('Walk to the start')),
        findsOneWidget,
      );
      expect(_mapKey.currentState!.camera.center.longitude,
          closeTo(_lng - 0.0015, 1e-6));
      await _unmount(tester);
    });

    testWidgets('Whole course keeps the walk in view after a jump to the start',
        (tester) async {
      await _pumpPageMap(tester, walk: _walk);
      final state = _mapKey.currentState!;
      state.jumpTo(CourseJumpTarget.start);
      await tester.pump();
      expect(state.camera.center.longitude, closeTo(_lng, 1e-6));
      state.jumpTo(CourseJumpTarget.course);
      await tester.pump();
      expect(state.camera.center.longitude, closeTo(_lng - 0.0015, 1e-6));
      await _unmount(tester);
    });

    testWidgets('a course with no walk draws none and its key has no entry',
        (tester) async {
      await _pumpPageMap(tester);
      expect(_walkLayer, findsNothing);
      expect(_walkKey, findsNothing);
      expect(_mapKey.currentState!.camera.center.longitude,
          closeTo(_lng, 1e-6));
      await _unmount(tester);
    });
  });

  group('the full-screen course map', () {
    Future<void> pump(WidgetTester tester, {CourseWalkIn? walk}) async {
      await tester.pumpWidget(_app(ParkCourseMapScreen(
        name: 'Beaver Lake Trail',
        meta: '1.0 km · Trail',
        line: _line,
        walkIn: walk?.line,
      )));
      await tester.pump();
      await tester.pump();
    }

    double centreLng(WidgetTester tester) => tester
        .widget<FlutterMap>(
            find.byKey(const ValueKey('park-course-full-map')))
        .mapController!
        .camera
        .center
        .longitude;

    testWidgets('draws the walk dashed and frames it with the course',
        (tester) async {
      await pump(tester, walk: _walk);
      expect(
        tester.widget<PolylineLayer>(_walkLayer).polylines.last.pattern,
        StrokePattern.dashed(segments: const [5, 5]),
      );
      expect(centreLng(tester), closeTo(_lng - 0.0015, 1e-6));
      await _unmount(tester);
    });

    testWidgets('a course with no walk draws none', (tester) async {
      await pump(tester);
      expect(_walkLayer, findsNothing);
      expect(centreLng(tester), closeTo(_lng, 1e-6));
      await _unmount(tester);
    });
  });

  group('Getting there', () {
    testWidgets('from a car park: the sentence, and directions to the car park',
        (tester) async {
      final opened = <Uri>[];
      await _pumpCard(tester, walk: _walk, opened: opened);
      expect(
        tester.widget<Text>(find.byKey(const Key('course-ends-walk-in'))).data,
        'Park in the car park, then walk 270 m along the trail from where it '
        'begins to the start.',
      );
      expect(_button(tester), 'Get directions to the car park');
      await tester.tap(find.byKey(const Key('course-ends-get-directions')));
      await tester.pump();
      expect(opened, hasLength(1));
      expect(Uri.decodeFull('${opened.single}'), contains('37.40030,-78.40330'));
    });

    testWidgets('no car park known: the sentence from the trail, and '
        'directions to where the walk begins', (tester) async {
      final opened = <Uri>[];
      await _pumpCard(tester, walk: _walkNoLot, opened: opened);
      expect(
        tester.widget<Text>(find.byKey(const Key('course-ends-walk-in'))).data,
        'From where the trail begins, walk 1.70 km along it to the start.',
      );
      expect(_button(tester), 'Get directions to the trail');
      await tester.tap(find.byKey(const Key('course-ends-get-directions')));
      await tester.pump();
      expect(Uri.decodeFull('${opened.single}'), contains('37.40000,-78.40300'));
    });

    testWidgets('a course with no walk says nothing more and sends directions '
        'to the start', (tester) async {
      final opened = <Uri>[];
      await _pumpCard(tester, opened: opened);
      expect(find.byKey(const Key('course-ends-walk-in')), findsNothing);
      expect(_button(tester), 'Get directions to the start');
      await tester.tap(find.byKey(const Key('course-ends-get-directions')));
      await tester.pump();
      expect(Uri.decodeFull('${opened.single}'), contains('37.40000,-78.40000'));
    });
  });
}
