import 'package:core_models/core_models.dart' show Waypoint;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart'
    show FlutterMap, MarkerLayer, PolygonLayer, PolylineLayer;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../lib/course_jump.dart';
import '../lib/course_line_geometry.dart' show checkpointNumbersZoom;
import '../lib/gate_crossing.dart' show Gate;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/park_courses.dart' show CourseCheckpoint;
import '../lib/widgets/park_course_map.dart';

const _lat = 37.4;
const _lng = -78.4;
const _mPerDegLat = 111320.0;

final _line = [
  const Waypoint(lat: _lat, lng: _lng),
  const Waypoint(lat: _lat + 500 / _mPerDegLat, lng: _lng + 0.002),
  const Waypoint(lat: _lat + 1000 / _mPerDegLat, lng: _lng),
];

Gate _gate(double lat, double bearing) =>
    Gate(lat: lat, lng: _lng, bearingDeg: bearing, halfWidthM: 15);

final _mapKey = GlobalKey<ParkCourseMapState>();

Future<void> _pump(
  WidgetTester tester, {
  required ({Gate start, Gate finish})? zones,
  bool reduceMotion = false,
}) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: MediaQuery(
      data: MediaQueryData(
          size: const Size(400, 800), disableAnimations: reduceMotion),
      child: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(
            width: 400,
            child: Column(
              children: [
                ParkCourseMap(key: _mapKey, line: _line, zones: zones),
                ParkCourseMapLegend(
                  line: _line,
                  checkpointCount: 0,
                  zones: zones,
                  onJump: (t) => _mapKey.currentState?.jumpTo(t),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  ));
  await tester.pump();
}

/// The tile layer's load and retry timers outlive the frame; unmount the map
/// and let them run out so the test ends with none pending.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

Finder _tag(String which) => find.byKey(ValueKey('park-course-box-$which'));
final _wholeCourse = find.byKey(const ValueKey('park-course-jump-course'));

/// Tap a tag above its middle: the start sits at the foot of this map, where
/// the map's credit line overlaps the lower half of its tag.
Future<void> _tapTag(WidgetTester tester, String which) =>
    tester.tapAt(tester.getRect(_tag(which)).center.translate(0, -12));

/// A button named [label]: its Semantics widget, read whether or not the map
/// clips its node.
Finder _named(String label) => find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.button == true && w.properties.label == label);

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  group('tappedCourse', () {
    test('a tap on no line picks nothing', () {
      expect(tappedCourse(const [], null), isNull);
      expect(tappedCourse(const [], 1), isNull);
    });

    test('where courses share a trail the one drawn on top is picked, '
        'whatever order the hits arrive in', () {
      expect(tappedCourse(const [1, 0], null), 0);
      expect(tappedCourse(const [0, 1], null), 0);
      expect(tappedCourse(const [2], null), 2);
    });

    test('a tap on the picked course steps to the next one on that trail '
        'and wraps round', () {
      expect(tappedCourse(const [1, 0, 2], 0), 1);
      expect(tappedCourse(const [1, 0, 2], 1), 2);
      expect(tappedCourse(const [1, 0, 2], 2), 0);
      expect(tappedCourse(const [0], 0), 0);
    });

    test('a tap away from the picked course picks the top line there', () {
      expect(tappedCourse(const [3, 1], 0), 1);
    });
  });

  testWidgets('the start and finish tags on the map, their key entries and '
      'the whole-course control each move the map', (tester) async {
    await _pump(tester, zones: (
      start: _gate(_lat, 0),
      finish: _gate(_lat + 1000 / _mPerDegLat, 0),
    ));
    // No row of buttons under the map any more.
    expect(find.text('Show on the map'), findsNothing);
    expect(find.text('Whole course'), findsNothing);
    // The tags and the key's entries are buttons named for what they do.
    expect(_named('Show the start on the map'), findsNWidgets(2));
    expect(_named('Show the finish on the map'), findsNWidgets(2));
    expect(find.byTooltip('Show the whole course'), findsOneWidget);
    // Big enough to hit, the key's entries without looking bigger.
    expect(tester.getSize(_wholeCourse).height, greaterThanOrEqualTo(48));
    final keyStart = find.byKey(const Key('park-course-legend-start-box'));
    expect(tester.getSize(keyStart).height, greaterThanOrEqualTo(48));

    final state = _mapKey.currentState!;
    final whole = state.camera.zoom;

    await _tapTag(tester, 'start');
    await _settle(tester);
    final atStart = state.camera;
    expect(atStart.zoom, greaterThan(whole));
    expect(atStart.zoom, lessThanOrEqualTo(kCourseJumpMaxZoom));
    expect(atStart.center.latitude, closeTo(_lat, 0.001));

    await tester.tap(_wholeCourse);
    await _settle(tester);
    expect(state.camera.zoom, closeTo(whole, 0.01));

    await _tapTag(tester, 'finish');
    await _settle(tester);
    expect(state.camera.center.latitude,
        closeTo(_lat + 1000 / _mPerDegLat, 0.001));

    await tester.tap(_wholeCourse);
    await _settle(tester);
    await tester.tap(find.byKey(const Key('park-course-legend-finish-box')));
    await _settle(tester);
    expect(state.camera.zoom, greaterThan(whole));
    expect(state.camera.center.latitude,
        closeTo(_lat + 1000 / _mPerDegLat, 0.001));

    await tester.tap(keyStart);
    await _settle(tester);
    expect(state.camera.center.latitude, closeTo(_lat, 0.001));
    await _unmount(tester);
  });

  testWidgets('a start and finish at one spot is one Start and finish tag',
      (tester) async {
    await _pump(tester, zones: (start: _gate(_lat, 0), finish: _gate(_lat, 180)));
    expect(_tag('both'), findsOneWidget);
    expect(_tag('start'), findsNothing);
    expect(_tag('finish'), findsNothing);
    expect(_named('Show the start and finish on the map'),
        findsNWidgets(2));
    final state = _mapKey.currentState!;
    final whole = state.camera.zoom;
    await _tapTag(tester, 'both');
    await _settle(tester);
    expect(state.camera.zoom, greaterThan(whole));
    await _unmount(tester);
  });

  group('courseStartBoxLayers (#1661)', () {
    List<Widget> layers(List<({Gate start, Gate finish})> courses) =>
        courseStartBoxLayers(
          courses: courses,
          darkBasemap: false,
          startLabel: 'Start',
          bothLabel: 'Start and finish',
        );

    test('a start box for every course, and no finish box standing apart',
        () {
      final out = layers([
        (start: _gate(_lat, 0), finish: _gate(_lat + 1000 / _mPerDegLat, 0)),
        (start: _gate(_lat + 0.0002, 0), finish: _gate(_lat + 0.0002, 0)),
      ]);
      final boxes = out.whereType<PolygonLayer>().single;
      expect(boxes.key, const ValueKey('course-start-boxes'));
      expect(boxes.polygons, hasLength(2));
      final tags = out.whereType<MarkerLayer>().single.markers;
      expect([for (final m in tags) ((m.child as Align).child as dynamic).label],
          ['Start', 'Start and finish']);
      expect({for (final m in tags) (m.child as Align).child!.key},
          hasLength(2), reason: 'the tags sit in one Stack');
    });

    test('no course draws no layer', () => expect(layers(const []), isEmpty));
  });

  testWidgets('every mark in the key sits on the map ground', (tester) async {
    await _pump(tester,
        zones: (start: _gate(_lat, 0), finish: _gate(_lat + 0.005, 0)));
    final grounds = tester.widgetList<DecoratedBox>(
        find.byKey(const ValueKey('park-course-legend-ground')));
    expect(grounds, hasLength(3), reason: 'start, finish and direction');
    for (final g in grounds) {
      final d = g.decoration as BoxDecoration;
      expect(d.color, courseSwatchGround(darkBasemap: false));
      expect(d.boxShadow, courseSwatchEdge(darkBasemap: false));
    }
    await _unmount(tester);
  });

  group('the key reads the shared start and finish rule', () {
    // A loop that closes on its start, as the four catalogue loops in
    // fixtures/course_ends_cases.json do.
    final loop = [
      const Waypoint(lat: _lat, lng: _lng),
      const Waypoint(lat: _lat + 500 / _mPerDegLat, lng: _lng + 0.002),
      const Waypoint(lat: _lat + 500 / _mPerDegLat, lng: _lng - 0.002),
      const Waypoint(lat: _lat, lng: _lng),
    ];

    Future<void> pumpKey(WidgetTester tester, double finishBearing) =>
        tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ParkCourseMapLegend(
              line: loop,
              checkpointCount: 0,
              zones: (
                start: _gate(_lat, 153.1),
                finish: _gate(_lat, finishBearing),
              ),
              onJump: (_) {},
            ),
          ),
        ));

    Finder entry(String which) =>
        find.byKey(Key('park-course-legend-$which'));

    testWidgets('lines at one centre facing more than 20 degrees apart are a '
        'start box and a finish box', (tester) async {
      await pumpKey(tester, 191.5);
      expect(entry('start-box'), findsOneWidget);
      expect(entry('finish-box'), findsOneWidget);
      expect(entry('start-finish-box'), findsNothing);
      expect(_named('Show the start on the map'), findsOneWidget);
      expect(_named('Show the finish on the map'), findsOneWidget);
    });

    testWidgets('lines at one centre facing the same way are one box',
        (tester) async {
      await pumpKey(tester, 153.1);
      expect(entry('start-finish-box'), findsOneWidget);
      expect(entry('start-box'), findsNothing);
      expect(entry('finish-box'), findsNothing);
      expect(_named('Show the start and finish on the map'), findsOneWidget);
    });
  });

  testWidgets('with less motion asked for, a jump lands at once',
      (tester) async {
    await _pump(
      tester,
      zones: (start: _gate(_lat, 0), finish: _gate(_lat + 1000 / _mPerDegLat, 0)),
      reduceMotion: true,
    );
    final state = _mapKey.currentState!;
    final whole = state.camera.zoom;
    await _tapTag(tester, 'start');
    await tester.pump();
    expect(state.camera.zoom, greaterThan(whole));
    await _unmount(tester);
  });

  testWidgets('iOS Reduce Motion alone: a jump lands at once', (tester) async {
    final zones =
        (start: _gate(_lat, 0), finish: _gate(_lat + 1000 / _mPerDegLat, 0));
    await _pump(tester, zones: zones);
    var state = _mapKey.currentState!;
    final whole = state.camera.zoom;
    await _tapTag(tester, 'start');
    await tester.pump();
    expect(state.camera.zoom, whole,
        reason: 'with motion allowed the jump is eased, so nothing has moved '
            'on its first frame');
    await _unmount(tester);

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _pump(tester, zones: zones);
    state = _mapKey.currentState!;
    expect(MediaQuery.disableAnimationsOf(state.context), isFalse);
    expect(state.camera.zoom, whole);
    await _tapTag(tester, 'start');
    await tester.pump();
    expect(state.camera.zoom, greaterThan(whole));
    await _unmount(tester);
  });

  group('the course line (issue #1601, decisions § 2920)', () {
    // 2.2 km north in 100 m steps, so the line carries two kilometre marks.
    final longLine = [
      for (var i = 0; i <= 22; i++)
        Waypoint(lat: _lat + 100.0 * i / _mPerDegLat, lng: _lng),
    ];
    // Two checkpoints 150 m apart, 500 m up: too far to share a marker
    // (`checkpointMarks` merges within 110 m here), ~14 px apart at the
    // framed zoom.
    const close = [
      CourseCheckpoint(lat: _lat + 500 / _mPerDegLat, lng: _lng),
      CourseCheckpoint(lat: _lat + 650 / _mPerDegLat, lng: _lng),
    ];
    final zones = (
      start: _gate(_lat, 0),
      finish: _gate(_lat + 2200 / _mPerDegLat, 0),
    );

    Future<void> pumpCourse(
      WidgetTester tester, {
      List<CourseCheckpoint> checkpoints = const [],
      VoidCallback? onLookAround,
    }) async {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaQuery(
          data: const MediaQueryData(
              size: Size(400, 800), disableAnimations: true),
          child: Scaffold(
            body: SizedBox(
              width: 400,
              child: ParkCourseMap(
                key: _mapKey,
                line: longLine,
                checkpoints: checkpoints,
                zones: zones,
                distanceM: 2200,
                onLookAround: onLookAround,
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
    }

    Finder dot(String id) =>
        find.byKey(ValueKey('park-course-checkpoint-dot-$id'));
    Finder tag(String id) => find.byKey(ValueKey('park-course-checkpoint-$id'));

    testWidgets('a narrow cased line, white chevrons with a dark edge and '
        'kilometre marks, with the line 3.5 dp over a 6 dp casing at the '
        'framed zoom', (tester) async {
      await pumpCourse(tester);
      final layer = tester.widget<PolylineLayer>(
          find.byKey(const ValueKey('park-course-line')));
      expect(layer.polylines, hasLength(2));
      expect(layer.polylines[0].strokeWidth, closeTo(6, 1e-9));
      expect(layer.polylines[1].strokeWidth, closeTo(3.5, 1e-9));
      final chevrons = find.byKey(const ValueKey('park-course-chevrons'));
      expect(tester.widget<MarkerLayer>(chevrons).markers, isNotEmpty);
      final glyph = tester.widget<Icon>(
          find.descendant(of: chevrons, matching: find.byType(Icon)).first);
      expect(glyph.color, Colors.white);
      expect(glyph.shadows, isNotEmpty);
      expect(find.text('1 km'), findsOneWidget);
      expect(find.text('2 km'), findsOneWidget);
      // Zoomed in two levels, the line is 6 dp.
      final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
      final camera = map.mapController!.camera;
      map.mapController!.move(camera.center, camera.zoom + 2);
      await tester.pump();
      final closer = tester.widget<PolylineLayer>(
          find.byKey(const ValueKey('park-course-line')));
      expect(closer.polylines[1].strokeWidth, closeTo(6, 1e-9));
      await _unmount(tester);
    });

    testWidgets('checkpoints are dots at the framed zoom and numbered tags '
        'once 24 dp apart, kept until half a zoom level back out',
        (tester) async {
      await pumpCourse(tester, checkpoints: close);
      expect(dot('1'), findsOneWidget);
      expect(dot('2'), findsOneWidget);
      expect(tag('1'), findsNothing);
      final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
      final controller = map.mapController!;
      final numbersAt = checkpointNumbersZoom(
          [for (final c in close) (lat: c.lat, lng: c.lng)]);
      expect(controller.camera.zoom, lessThan(numbersAt));
      final centre = LatLng(_lat + 575 / _mPerDegLat, _lng);
      controller.move(centre, numbersAt + 0.1);
      await tester.pump();
      expect(tag('1'), findsOneWidget);
      expect(tag('2'), findsOneWidget);
      expect(dot('1'), findsNothing);
      // A little back out keeps the numbers.
      controller.move(centre, numbersAt - 0.3);
      await tester.pump();
      expect(tag('1'), findsOneWidget);
      // Half a level out and they are dots again.
      controller.move(centre, numbersAt - 0.6);
      await tester.pump();
      expect(dot('1'), findsOneWidget);
      expect(tag('1'), findsNothing);
      await _unmount(tester);
    });

    testWidgets('the Look around chip and a tap on the map both open the '
        'movable map; without a handler there is no chip', (tester) async {
      var opened = 0;
      await pumpCourse(tester, onLookAround: () => opened++);
      final chip = find.byKey(const ValueKey('park-course-look-around'));
      expect(chip, findsOneWidget);
      expect(find.text('Look around'), findsOneWidget);
      await tester.tap(chip);
      expect(opened, 1);
      // Away from the chip, the tags and the whole-course control. The map
      // reports a tap once its double-tap window (none here) has passed.
      await tester.tapAt(tester.getRect(find.byType(FlutterMap)).center +
          const Offset(-120, 0));
      await tester.pump(const Duration(milliseconds: 100));
      expect(opened, 2);
      await pumpCourse(tester);
      expect(chip, findsNothing);
      await _unmount(tester);
    });
  });

  group('ParkCoursesOverviewMap (issue #1601, decisions § 2919)', () {
    final overviewKey = GlobalKey<ParkCoursesOverviewMapState>();

    /// A short course [northKm] north of the first line.
    List<Waypoint> course(double northKm) => [
          for (var i = 0; i <= 4; i++)
            Waypoint(
              lat: _lat + (northKm * 1000 + (i < 2 ? i : 4 - i) * 150) / _mPerDegLat,
              lng: _lng + (i == 1 || i == 2 ? 0.002 : 0),
            ),
        ];

    Future<void> pumpOverview(
      WidgetTester tester, {
      required List<List<Waypoint>> lines,
      int? selected,
      double covered = 0,
      ValueChanged<int>? onSelect,
      bool reduceMotion = true,
    }) async {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaQuery(
          data: MediaQueryData(
              size: const Size(400, 800), disableAnimations: reduceMotion),
          child: Scaffold(
            body: ParkCoursesOverviewMap(
              key: overviewKey,
              lines: lines,
              selected: selected,
              onSelect: onSelect ?? (_) {},
              coveredBottom: () => covered,
            ),
          ),
        ),
      ));
      // The map is ready a frame after its first, and frames the frame after.
      await tester.pump();
      await tester.pump();
      await tester.pump();
    }

    void phone(WidgetTester tester) {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    /// Where [points] land on the map, with the camera as it stands.
    Iterable<Offset> onScreen(List<Waypoint> points) {
      final camera = overviewKey.currentState!.camera;
      return points.map((w) => camera.latLngToScreenOffset(LatLng(w.lat, w.lng)));
    }

    testWidgets('opens framing every course above what covers its foot',
        (tester) async {
      phone(tester);
      final lines = [course(0), course(3)];
      await pumpOverview(tester, lines: lines, covered: 300);
      final state = overviewKey.currentState!;
      expect(state.readerMoved, isFalse);
      for (final p in onScreen([...lines[0], ...lines[1]])) {
        expect(p.dx, inInclusiveRange(0, 400));
        // Above the sheet's cover, inside the frame's own padding.
        expect(p.dy, inInclusiveRange(0, 800 - 300 - 20));
      }
      await _unmount(tester);
    });

    testWidgets('a pick frames that course alone, and unpicking frames every '
        'course again', (tester) async {
      phone(tester);
      final lines = [course(0), course(3)];
      await pumpOverview(tester, lines: lines, covered: 200);
      final state = overviewKey.currentState!;
      final every = state.camera;

      await pumpOverview(tester, lines: lines, selected: 0, covered: 200);
      final picked = state.camera;
      expect(picked.zoom, greaterThan(every.zoom + 0.5));
      for (final p in onScreen(lines[0])) {
        expect(p.dx, inInclusiveRange(0, 400));
        expect(p.dy, inInclusiveRange(0, 600));
      }
      // The other course is out of the frame.
      expect(onScreen(lines[1]).every((p) => p.dy < 0), isTrue);

      await pumpOverview(tester, lines: lines, covered: 200);
      expect(state.camera.zoom, closeTo(every.zoom, 0.01));
      expect(state.camera.center.latitude, closeTo(every.center.latitude, 1e-6));
      await _unmount(tester);
    });

    testWidgets('after a drag, Whole course frames the courses again',
        (tester) async {
      phone(tester);
      final lines = [course(0), course(3)];
      await pumpOverview(tester, lines: lines, covered: 200);
      final state = overviewKey.currentState!;
      final framed = state.camera;

      await tester.drag(find.byType(FlutterMap), const Offset(120, -90));
      await tester.pump();
      expect(state.readerMoved, isTrue);
      expect(state.camera.center.longitude,
          isNot(closeTo(framed.center.longitude, 1e-5)));

      state.frame();
      await tester.pump();
      expect(state.camera.center.latitude, closeTo(framed.center.latitude, 1e-6));
      expect(state.camera.center.longitude, closeTo(framed.center.longitude, 1e-6));
      expect(state.camera.zoom, closeTo(framed.zoom, 0.01));
      await _unmount(tester);
    });

    testWidgets('a line arriving late frames the map only while the reader '
        'has not moved it', (tester) async {
      phone(tester);
      await pumpOverview(tester, lines: [course(0)], covered: 200);
      final state = overviewKey.currentState!;
      final one = state.camera;
      await pumpOverview(tester, lines: [course(0), course(3)], covered: 200);
      expect(state.camera.zoom, lessThan(one.zoom - 0.5),
          reason: 'untouched, the map frames the course that arrived');

      await pumpOverview(tester, lines: [course(0)], covered: 200);
      await tester.drag(find.byType(FlutterMap), const Offset(80, 60));
      await tester.pump();
      final moved = state.camera;
      await pumpOverview(tester, lines: [course(0), course(3)], covered: 200);
      expect(state.camera.zoom, closeTo(moved.zoom, 1e-9));
      expect(state.camera.center.latitude, closeTo(moved.center.latitude, 1e-9));
      expect(state.camera.center.longitude,
          closeTo(moved.center.longitude, 1e-9),
          reason: 'once moved by hand, late data leaves the camera alone');
      await _unmount(tester);
    });

    testWidgets('the zoom buttons step one level and count as the reader\'s '
        'move; Where I am marks the place and goes there', (tester) async {
      phone(tester);
      await pumpOverview(tester, lines: [course(0)], covered: 200);
      final state = overviewKey.currentState!;
      final framed = state.camera.zoom;
      state.zoomBy(-1);
      await tester.pump();
      expect(state.camera.zoom, closeTo(framed - 1, 1e-9));
      expect(state.readerMoved, isTrue);
      state.zoomBy(1);
      await tester.pump();
      expect(state.camera.zoom, closeTo(framed, 1e-9));

      expect(find.byKey(const ValueKey('park-reader-place')), findsNothing);
      state.showPlace((lat: _lat + 0.02, lng: _lng - 0.02), accuracyM: 30);
      await tester.pump();
      expect(find.byKey(const ValueKey('park-reader-place')), findsOneWidget);
      expect(state.camera.zoom, greaterThanOrEqualTo(15));
      final dot = state.camera.latLngToScreenOffset(LatLng(_lat + 0.02, _lng - 0.02));
      // Centred in the map left above the cover.
      expect(dot.dx, closeTo(200, 1));
      expect(dot.dy, closeTo((800 - 200) / 2, 1));
      await _unmount(tester);
    });

    testWidgets('a tap on a line picks its course', (tester) async {
      phone(tester);
      final lines = [course(0), course(3)];
      int? picked;
      await pumpOverview(
        tester,
        lines: lines,
        covered: 200,
        onSelect: (i) => picked = i,
      );
      final at = overviewKey.currentState!.camera
          .latLngToScreenOffset(LatLng(lines[1][0].lat, lines[1][0].lng));
      // Exactly on the start marker, which lets the tap through to the line.
      await tester.tapAt(at);
      await tester.pump();
      expect(picked, 1);
      await _unmount(tester);
    });
  });
}
