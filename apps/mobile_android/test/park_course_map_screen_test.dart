import 'package:core_models/core_models.dart' show Waypoint;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' show FlutterMap;
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart'
    show PermissionDeniedException, Position;
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:ui_kit/ui_kit.dart' show MapControlSeat, MapRoundButton;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/park_courses.dart' show CourseCheckpoint;
import '../lib/quiet_location.dart' show LocationPermanentlyDeniedException;
import '../lib/screens/park_course_map_screen.dart';
import '../lib/widgets/map_attribution.dart' show MapAttribution;
import 'map_page_actions.dart';
import 'map_page_seat.dart';
import 'worst_case_layout.dart';

const _lat = 37.4;
const _lng = -78.4;
const _mPerDegLat = 111320.0;

/// 2 km north in 100 m steps.
final _line = [
  for (var i = 0; i <= 20; i++)
    Waypoint(lat: _lat + 100.0 * i / _mPerDegLat, lng: _lng),
];

/// Another course, 3 km east, for the late-data cases.
final _other = [
  for (var i = 0; i <= 20; i++)
    Waypoint(lat: _lat + 100.0 * i / _mPerDegLat, lng: _lng + 0.03),
];

Position _fix(double lat, double lng, {double accuracy = 30}) => Position(
      latitude: lat,
      longitude: lng,
      timestamp: DateTime.utc(2026, 1, 1),
      accuracy: accuracy,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

final _map = find.byKey(const ValueKey('park-course-full-map'));
final _whole = find.byKey(const ValueKey('park-course-map-whole'));

Future<void> _pump(
  WidgetTester tester, {
  List<Waypoint>? line,
  VoidCallback? onRun,
  ({double lat, double lng})? directionsTo,
  Future<bool> Function(Uri)? launch,
  Future<Position> Function()? locateFn,
}) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: MediaQuery(
      data: const MediaQueryData(size: Size(400, 800), disableAnimations: true),
      child: ParkCourseMapScreen(
        name: 'Beaver Lake Trail',
        meta: '3.6 km · Trail',
        line: line ?? _line,
        checkpoints: const [
          CourseCheckpoint(lat: _lat + 500 / _mPerDegLat, lng: _lng),
        ],
        distanceM: 2000,
        onRun: onRun,
        directionsTo: directionsTo,
        launch: launch,
        locateFn: locateFn,
      ),
    ),
  ));
  await tester.pump();
  await tester.pump();
}

/// The tile layer's load and retry timers outlive the frame; unmount the map
/// and let them run out so the test ends with none pending.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

MapCameraReading _camera(WidgetTester tester) {
  final c = tester.widget<FlutterMap>(_map).mapController!.camera;
  return (center: c.center, zoom: c.zoom);
}

typedef MapCameraReading = ({LatLng center, double zoom});

void main() {
  worstCaseTestWidgets('The full-screen course map, its stack in the seat',
      (tester, locale) async {
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: ParkCourseMapScreen(
        name: 'Beaver Lake Trail',
        meta: '3.6 km · Trail',
        line: _line,
        checkpoints: const [
          CourseCheckpoint(lat: _lat + 500 / _mPerDegLat, lng: _lng),
        ],
        distanceM: 2000,
        onRun: () {},
        directionsTo: (lat: _lat, lng: _lng),
        launch: (_) async => true,
        locateFn: () async => _fix(_lat, _lng),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    expectMapPageSeat(tester);
  });

  testWidgets('opens framed on the whole course, named, with Run this course '
      'and Directions below the map, each running the page\'s handler',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var ran = 0;
    final opened = <Uri>[];
    await _pump(
      tester,
      onRun: () => ran++,
      directionsTo: (lat: _lat, lng: _lng),
      launch: (u) async {
        opened.add(u);
        return true;
      },
    );
    expect(find.text('Beaver Lake Trail'), findsOneWidget);
    expect(find.byKey(const Key('park-course-map-meta')), findsOneWidget);
    expect(find.byKey(const ValueKey('park-course-full-line')), findsOneWidget);
    expect(find.byKey(const ValueKey('park-course-full-ends')), findsOneWidget);
    // The course's middle is in the middle of the map, zoomed to it.
    final camera = _camera(tester);
    expect(camera.center.latitude, closeTo(_lat + 1000 / _mPerDegLat, 0.001));
    expect(camera.zoom, greaterThan(13));
    // Framed, there is nothing to go back to: Whole course waits for a move
    // (issue #1631 rule 3), and the stack holds round buttons alone.
    expect(_whole, findsNothing);
    expect(find.byTooltip('Locate me'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('map-first-controls')),
        matching: find.byWidgetPredicate((w) =>
            w is FilledButton || w is OutlinedButton || w is TextButton),
      ),
      findsNothing,
    );
    // The seat (rule 7): the gutter in from the end edge, the small gap
    // above the credit, which stands on the panel.
    final zoomOut = tester.getRect(find.byTooltip('Zoom out'));
    expect(tester.getTopLeft(find.byType(MapAttribution)).dy - zoomOut.bottom,
        closeTo(MapControlSeat.gap, 0.5));
    expect(400 - zoomOut.right, closeTo(MapControlSeat.end, 0.5));
    expect(tester.getBottomLeft(find.byType(MapAttribution)).dy,
        closeTo(tester.getTopLeft(find.byKey(const ValueKey('map-first-panel'))).dy, 0.5));
    expect(find.byTooltip('Zoom in'), findsOneWidget);
    expect(find.byTooltip('Zoom out'), findsOneWidget);
    await tester.tap(find.byKey(const Key('park-course-map-run')));
    expect(ran, 1);
    await tester.tap(find.byKey(const Key('park-course-map-directions')));
    await tester.pump();
    expect(opened, hasLength(1));
    expect(opened.single.toString(), contains('37.4'));
    await _unmount(tester);
  });

  testWidgets('Run this course is the one filled button and Directions is '
      'outlined beside it, both in the panel; the bar has no action and '
      'nothing labelled floats (rules 4 to 6)', (tester) async {
    await _pump(
      tester,
      onRun: () {},
      directionsTo: (lat: _lat, lng: _lng),
      launch: (_) async => true,
    );
    final run = find.byKey(const Key('park-course-map-run'));
    expectMapPageActions(tester, filled: run);
    expect(tester.widget(find.byKey(const Key('park-course-map-directions'))),
        isA<OutlinedButton>());
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('map-first-panel')),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ),
      findsNWidgets(2),
    );
    expect(tester.widget<AppBar>(find.byType(AppBar)).actions ?? const [],
        isEmpty);
    await _unmount(tester);
  });

  testWidgets('with nothing to run the page has no filled button: Directions '
      'stays outlined, and a refused location\'s Open settings is a text '
      'button in the panel (rule 6)', (tester) async {
    await _pump(
      tester,
      directionsTo: (lat: _lat, lng: _lng),
      launch: (_) async => true,
      locateFn: () async => throw const LocationPermanentlyDeniedException(),
    );
    await tester.tap(find.byKey(const ValueKey('park-course-map-locate')));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('park-course-map-locate-note')),
        findsOneWidget);
    expectMapPageActions(tester, filled: null);
    expect(tester.widget(find.byKey(const Key('park-course-map-directions'))),
        isA<OutlinedButton>());
    await _unmount(tester);
  });

  testWidgets('a course without wayfinding has no Directions, and with no '
      'run either the map has nothing under it', (tester) async {
    await _pump(tester, onRun: () {});
    expect(find.byKey(const Key('park-course-map-run')), findsOneWidget);
    expect(find.byKey(const Key('park-course-map-directions')), findsNothing);
    await _pump(tester);
    expect(find.byKey(const ValueKey('map-first-panel')), findsNothing);
    await _unmount(tester);
  });

  testWidgets('a drag moves the map and Whole course frames it again; the '
      'zoom buttons zoom', (tester) async {
    await _pump(tester);
    final framed = _camera(tester);
    await tester.drag(_map, const Offset(-120, 60));
    await tester.pump();
    final moved = _camera(tester);
    expect(moved.center.longitude, isNot(closeTo(framed.center.longitude, 1e-6)));
    expect(tester.widget(_whole), isA<MapRoundButton>());
    await tester.tap(_whole);
    await tester.pump();
    expect(_whole, findsNothing);
    final again = _camera(tester);
    expect(again.center.latitude, closeTo(framed.center.latitude, 1e-6));
    expect(again.center.longitude, closeTo(framed.center.longitude, 1e-6));
    expect(again.zoom, closeTo(framed.zoom, 1e-6));
    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pump();
    expect(_camera(tester).zoom, closeTo(framed.zoom + 1, 1e-6));
    await tester.tap(find.byTooltip('Zoom out'));
    await tester.pump();
    expect(_camera(tester).zoom, closeTo(framed.zoom, 1e-6));
    await _unmount(tester);
  });

  testWidgets('once the reader has moved the map, a line arriving later '
      'never moves the camera; untouched, it frames the new line',
      (tester) async {
    await _pump(tester);
    await _pump(tester, line: _other);
    // Untouched: the new line is framed.
    expect(_camera(tester).center.longitude, closeTo(_lng + 0.03, 0.001));
    await tester.drag(_map, const Offset(-120, 60));
    await tester.pump();
    final moved = _camera(tester);
    await _pump(tester, line: _line);
    final after = _camera(tester);
    expect(after.center.latitude, closeTo(moved.center.latitude, 1e-9));
    expect(after.center.longitude, closeTo(moved.center.longitude, 1e-9));
    expect(after.zoom, closeTo(moved.zoom, 1e-9));
    // Whole course lifts the latch and frames the line now shown.
    await tester.tap(_whole);
    await tester.pump();
    expect(_camera(tester).center.longitude, closeTo(_lng, 0.001));
    await _unmount(tester);
  });

  testWidgets('Locate me marks the reader\'s place and centres on it without '
      'zooming out', (tester) async {
    await _pump(
      tester,
      locateFn: () async => _fix(_lat + 1500 / _mPerDegLat, _lng + 0.002),
    );
    final framed = _camera(tester);
    await tester.tap(find.byKey(const ValueKey('park-course-map-locate')));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('park-course-reader-place')),
        findsOneWidget);
    final at = _camera(tester);
    expect(at.center.latitude, closeTo(_lat + 1500 / _mPerDegLat, 1e-6));
    expect(at.zoom, greaterThanOrEqualTo(framed.zoom));
    expect(find.byKey(const Key('park-course-map-locate-note')), findsNothing);
    await _unmount(tester);
  });

  testWidgets('a refused location is a note under the map, not a toast, and '
      'marks nothing', (tester) async {
    await _pump(
      tester,
      locateFn: () async =>
          throw const PermissionDeniedException('Location permission denied'),
    );
    final framed = _camera(tester);
    await tester.tap(find.byKey(const ValueKey('park-course-map-locate')));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('park-course-map-locate-note')),
        findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byKey(const ValueKey('park-course-reader-place')),
        findsNothing);
    expect(_camera(tester).zoom, closeTo(framed.zoom, 1e-9));
    await _unmount(tester);
  });
}
