import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../lib/widgets/course_line.dart';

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
}
