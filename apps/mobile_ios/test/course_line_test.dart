import 'package:core_models/core_models.dart' show DistanceUnit;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:ui_kit/ui_kit.dart' show AppTheme;

import '../lib/widgets/course_line.dart';
import 'app_font.dart';

const _lat = 37.4;
const _lng = -78.4;
const _mPerDegLat = 111320.0;

/// A line that leaves the start, turns 500 m north and comes back to end
/// [gapM] north of where it began.
List<LatLng> _lineEnding(double gapM) => [
      const LatLng(_lat, _lng),
      const LatLng(_lat + 250 / _mPerDegLat, _lng + 0.002),
      const LatLng(_lat + 500 / _mPerDegLat, _lng),
      const LatLng(_lat + 250 / _mPerDegLat, _lng - 0.002),
      LatLng(_lat + gapM / _mPerDegLat, _lng),
    ];

Future<void> _pump(
  WidgetTester tester,
  List<LatLng> points, {
  bool drawEnds = true,
}) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: 400,
        height: 400,
        child: FlutterMap(
          options: const MapOptions(
            initialCenter: LatLng(_lat + 250 / _mPerDegLat, _lng),
            initialZoom: 15,
          ),
          children: [
            CourseLine(
              points: points,
              colour: Colors.blue,
              darkBasemap: false,
              drawEnds: drawEnds,
              keyPrefix: 'course',
            ),
          ],
        ),
      ),
    ),
  ));
  await tester.pump();
}

List<IconData> _endIcons(WidgetTester tester) => [
      for (final m
          in tester.widgetList<CourseEndMarker>(find.byType(CourseEndMarker)))
        m.icon,
    ];

void main() {
  testWidgets('ends 45 m apart are two places: a start marker and a finish '
      'marker', (tester) async {
    await _pump(tester, _lineEnding(45));
    expect(_endIcons(tester),
        unorderedEquals([Icons.play_arrow, Icons.flag_outlined]));
  });

  testWidgets('ends 20 m apart are one spot: one marker for both',
      (tester) async {
    await _pump(tester, _lineEnding(20));
    expect(_endIcons(tester), [Icons.flag_outlined]);
  });

  testWidgets('without drawEnds the line draws no end markers',
      (tester) async {
    await _pump(tester, _lineEnding(45), drawEnds: false);
    expect(find.byKey(const ValueKey('course-line')), findsOneWidget);
    expect(find.byType(CourseEndMarker), findsNothing);
  });

  group('the distance marks at the reader\'s text size', () {
    // A 6 km square loop, 1.5 km a side.
    const side = 1500 / _mPerDegLat;
    const east = side / 0.7944;
    const loop = [
      LatLng(_lat, _lng),
      LatLng(_lat + side, _lng),
      LatLng(_lat + side, _lng + east),
      LatLng(_lat, _lng + east),
      LatLng(_lat, _lng),
    ];

    Future<MapController> pumpLoop(WidgetTester tester, double scale,
        [MapController? open]) async {
      final controller = open ?? MapController();
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: SizedBox(
              width: 360,
              height: 360,
              child: FlutterMap(
                mapController: controller,
                options: MapOptions(
                  initialCameraFit: CameraFit.coordinates(
                    coordinates: loop,
                    padding: const EdgeInsets.all(28),
                  ),
                ),
                children: const [
                  CourseLine(
                    points: loop,
                    colour: Colors.blue,
                    darkBasemap: false,
                    unit: DistanceUnit.km,
                    keyPrefix: 'course',
                  ),
                ],
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      return controller;
    }

    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets('at ${scale}x every figure is whole and no pill covers '
          'another${scale > 1 ? ' or the line' : ''}', (tester) async {
        final controller = await pumpLoop(tester, scale);
        final pills = find.byType(CourseDistancePill);
        expect(pills, findsAtLeastNWidgets(2));
        final map = tester.getRect(find.byType(FlutterMap));
        final rects = <Rect>[];
        for (final e in pills.evaluate()) {
          final pill = find.byWidget(e.widget);
          final rect = tester.getRect(pill);
          rects.add(rect);
          final text = tester.renderObject<RenderParagraph>(
              find.descendant(of: pill, matching: find.byType(RichText)));
          expect(text.size.width,
              greaterThanOrEqualTo(text.getMaxIntrinsicWidth(double.infinity)),
              reason: 'the figure has its width');
          expect(text.size.height,
              greaterThanOrEqualTo(text.getMaxIntrinsicHeight(text.size.width)),
              reason: 'the figure has its height');
          expect(rect.height, greaterThanOrEqualTo(text.size.height));
          expect(map.expandToInclude(rect), map, reason: 'the map cuts $rect');
        }
        for (var i = 0; i < rects.length; i++) {
          for (var j = i + 1; j < rects.length; j++) {
            expect(rects[i].overlaps(rects[j]), isFalse);
          }
        }
        final corners = [
          for (final p in loop)
            controller.camera.latLngToScreenOffset(p) + map.topLeft,
        ];
        final onLine = [
          for (final rect in rects)
            for (var i = 1; i < corners.length; i++)
              for (var t = 0; t <= 400; t++)
                if (rect.contains(
                    Offset.lerp(corners[i - 1], corners[i], t / 400)!))
                  rect,
        ];
        if (scale > 1) {
          expect(onLine, isEmpty, reason: 'a pill covers the line');
        } else {
          expect(onLine.toSet(), hasLength(rects.length),
              reason: 'at ordinary text a pill sits on the line');
        }
      });
    }

    testWidgets('a text size changed while the map is open re-seats them',
        (tester) async {
      final open = await pumpLoop(tester, 1);
      final before = tester.getSize(find.byType(CourseDistancePill).first);
      await pumpLoop(tester, 2, open);
      final after = tester.getSize(find.byType(CourseDistancePill).first);
      expect(after.height, greaterThan(before.height * 1.7));
    });
  });

  group('the checkpoint numbers at the reader\'s text size', () {
    // 120 m and 180 m apart up the line.
    const checkpoints = [
      CourseLineCheckpoint(
          point: LatLng(_lat + 400 / _mPerDegLat, _lng), label: '1', id: '1'),
      CourseLineCheckpoint(
          point: LatLng(_lat + 520 / _mPerDegLat, _lng),
          label: '2, 13',
          id: '2'),
      CourseLineCheckpoint(
          point: LatLng(_lat + 700 / _mPerDegLat, _lng), label: '3', id: '3'),
    ];

    Future<MapController> pumpTags(WidgetTester tester, double scale,
        {required double zoom}) async {
      await tester.runAsync(loadAppFont);
      final controller = MapController();
      await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        theme: AppTheme.light,
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: FlutterMap(
              mapController: controller,
              options: MapOptions(
                initialCenter: const LatLng(_lat + 520 / _mPerDegLat, _lng),
                initialZoom: zoom,
              ),
              children: const [
                CourseLine(
                  points: [
                    LatLng(_lat, _lng),
                    LatLng(_lat + 1000 / _mPerDegLat, _lng),
                  ],
                  colour: Colors.blue,
                  darkBasemap: false,
                  checkpoints: checkpoints,
                  keyPrefix: 'course',
                ),
              ],
            ),
          ),
        ),
      ));
      await tester.pump();
      return controller;
    }

    Rect tag(WidgetTester tester, String id) =>
        tester.getRect(find.byKey(ValueKey('course-checkpoint-$id')));

    testWidgets('grow with it where there is room, and stay on their points',
        (tester) async {
      final drawn = <double, double>{};
      for (final scale in [1.0, 1.5, 2.0]) {
        final controller = await pumpTags(tester, scale, zoom: 17);
        final origin = tester.getTopLeft(find.byType(FlutterMap));
        for (final c in checkpoints) {
          final rect = tag(tester, c.id);
          final at = controller.camera.latLngToScreenOffset(c.point) + origin;
          expect((rect.center - at).distance, lessThan(1), reason: c.label);
          final number = tester.getRect(find.text(c.label));
          expect(rect.expandToInclude(number), rect, reason: c.label);
          if (scale == 1) {
            expect(rect.width, closeTo(14 + 8 * c.label.length, 0.01));
            expect(rect.height, closeTo(22, 0.01));
          }
        }
        drawn[scale] = tester.getRect(find.text('2, 13')).height;
      }
      expect(drawn[1.5]! / drawn[1]!, closeTo(1.5, 0.1));
      expect(drawn[2]! / drawn[1]!, closeTo(2, 0.1));
    });

    testWidgets('never cover each other more than they do at ordinary text',
        (tester) async {
      Size shared(Rect a, Rect b) => a.overlaps(b)
          ? a.intersect(b).size
          : Size.zero;
      var tight = 0;
      for (var zoom = 13.5; zoom <= 17; zoom += 0.25) {
        await pumpTags(tester, 1, zoom: zoom);
        final numbered =
            find.byType(CourseCheckpointTag).evaluate().isNotEmpty;
        final before = numbered
            ? shared(tag(tester, '1'), tag(tester, '2'))
            : Size.zero;
        await pumpTags(tester, 2, zoom: zoom);
        expect(find.byType(CourseCheckpointTag).evaluate().isNotEmpty, numbered,
            reason: 'numbers at the same zoom as at ordinary text ($zoom)');
        if (!numbered) continue;
        tight++;
        final after = shared(tag(tester, '1'), tag(tester, '2'));
        expect(after.width, lessThanOrEqualTo(before.width + 0.01),
            reason: 'zoom $zoom');
        expect(after.height, lessThanOrEqualTo(before.height + 0.01),
            reason: 'zoom $zoom');
      }
      expect(tight, greaterThan(5));
    });
  });
}
