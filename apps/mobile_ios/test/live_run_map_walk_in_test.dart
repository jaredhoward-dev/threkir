import 'package:core_models/core_models.dart' show Waypoint;
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/live_run_map.dart';

const _lat = 37.4;
const _lng = -78.4;

const _runner = Waypoint(lat: _lat - 0.001, lng: _lng - 0.004);
const _start = Waypoint(lat: _lat, lng: _lng);

/// A trail reaching the start from the north-west, outside the frame that
/// holds the runner and the start alone.
const _walk = [
  (lat: _lat + 0.006, lng: _lng - 0.003),
  (lat: _lat, lng: _lng - 0.0015),
  (lat: _lat, lng: _lng),
];

final _walkLayer = find.byKey(const ValueKey('park-course-walk-in'));
final _pointer = find.byKey(const ValueKey('keep-in-view-pointer'));
final _route = find.byKey(const ValueKey('planned-route'));

Future<void> _pump(
  WidgetTester tester, {
  List<({double lat, double lng})>? walk,
  Waypoint? keepInView = _start,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SizedBox(
          width: 400,
          height: 600,
          child: LiveRunMap(
            track: const [],
            currentPosition: _runner,
            plannedRoute: const [
              _start,
              Waypoint(lat: _lat, lng: _lng + 0.002),
            ],
            courseWalkIn: walk,
            keepInView: keepInView,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(Duration.zero);
}

void main() {
  setUpAll(() => dotenv.loadFromString(isOptional: true));

  testWidgets(
      'a stored walk is drawn dashed under the course in place of the '
      'straight pointer, and framed with the runner and the start',
      (tester) async {
    await _pump(tester, walk: _walk);

    expect(_walkLayer, findsOneWidget);
    expect(_pointer, findsNothing);
    final layer = tester.widget<PolylineLayer>(_walkLayer);
    expect(layer.polylines.last.points, [
      for (final p in _walk) LatLng(p.lat, p.lng),
    ]);
    expect(layer.polylines.last.pattern, isNot(const StrokePattern.solid()));

    final layers = tester.widget<FlutterMap>(find.byType(FlutterMap)).children;
    expect(
      layers.indexOf(layer),
      lessThan(layers.indexOf(tester.widget(_route))),
      reason: 'the course line is drawn over the walk',
    );

    final view = MapCamera.of(tester.element(_walkLayer)).visibleBounds;
    expect(view.contains(LatLng(_runner.lat, _runner.lng)), isTrue);
    expect(view.contains(LatLng(_start.lat, _start.lng)), isTrue);
    for (final p in _walk) {
      expect(view.contains(LatLng(p.lat, p.lng)), isTrue,
          reason: 'the walk bends north of both the runner and the start');
    }
  });

  testWidgets('no walk: the straight pointer, as before', (tester) async {
    await _pump(tester);

    expect(_walkLayer, findsNothing);
    expect(_pointer, findsOneWidget);
    final view = MapCamera.of(tester.element(_pointer)).visibleBounds;
    expect(view.contains(LatLng(_walk.first.lat, _walk.first.lng)), isFalse,
        reason: 'the frame is the runner and the start alone');
  });

  testWidgets('a walk of one point is no walk: the straight pointer',
      (tester) async {
    await _pump(tester, walk: [_walk.first]);

    expect(_walkLayer, findsNothing);
    expect(_pointer, findsOneWidget);
  });

  testWidgets(
      'with nothing to keep in view the walk is still drawn and the camera '
      'stays on the runner', (tester) async {
    await _pump(tester, walk: _walk, keepInView: null);

    expect(_walkLayer, findsOneWidget);
    expect(_pointer, findsNothing);
    final camera = MapCamera.of(tester.element(_walkLayer));
    expect(camera.zoom, 19);
    expect(camera.visibleBounds.contains(LatLng(_start.lat, _start.lng)),
        isFalse);
  });
}
