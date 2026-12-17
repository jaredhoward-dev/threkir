import 'dart:collection';

import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/run_stats.dart' show haversineMetres;
import '../lib/widgets/live_run_map.dart';
import '../lib/widgets/route_ahead_layer.dart';

// On the equator, so a degree is the same length both ways.
const _mPerDeg = 111194.93;
Waypoint _at(double east, double north) =>
    Waypoint(lat: north / _mPerDeg, lng: 10 + east / _mPerDeg);

List<double> _cumulative(List<Waypoint> r) {
  var m = 0.0;
  return [
    0,
    for (var i = 1; i < r.length; i++)
      m += haversineMetres(r[i - 1].lat, r[i - 1].lng, r[i].lat, r[i].lng),
  ];
}

double _east(LatLng p) => (p.longitude - 10) * _mPerDeg;
double _north(LatLng p) => p.latitude * _mPerDeg;

void main() {
  setUpAll(() => dotenv.loadFromString(isOptional: true));

  // 500 m out east and back over the same road.
  final outAndBack = [_at(0, 0), _at(250, 0), _at(500, 0), _at(0, 0)];

  group('routeStretch', () {
    List<LatLng> stretch(double from, double to) =>
        routeStretch(outAndBack, _cumulative(outAndBack), from, to);

    test('runs from one distance to the other, through the vertices between',
        () {
      final s = stretch(100, 400);
      expect(s.map(_east), [
        closeTo(100, 0.1),
        closeTo(250, 0.1),
        closeTo(400, 0.1),
      ]);
    });

    test('a return leg is taken by distance along, not by place', () {
      final s = stretch(700, 1000);
      expect(s.map(_east), [closeTo(300, 0.1), closeTo(0, 0.1)]);
    });

    test('stops at the route end, and is empty past it', () {
      expect(stretch(900, 1200).map(_east),
          [closeTo(100, 0.1), closeTo(0, 0.1)]);
      expect(stretch(1000, 1300), isEmpty);
      expect(stretch(-50, 100).map(_east),
          [closeTo(0, 0.1), closeTo(100, 0.1)]);
    });

    test('a route or distance that is not a number draws nothing', () {
      expect(stretch(double.nan, 100), isEmpty);
      final broken = [_at(0, 0), const Waypoint(lat: double.nan, lng: 10)];
      expect(routeStretch(broken, _cumulative(broken), 0, 100), isEmpty);
      expect(routeStretch(const [], const [0], 0, 100), isEmpty);
    });
  });

  group('routeAheadArrows', () {
    test('points the way the route runs, every step', () {
      final line = [_at(0, 0), _at(100, 0), _at(100, 100)]
          .map((w) => LatLng(w.lat, w.lng))
          .toList();
      final arrows = routeAheadArrows(line, stepM: 40);
      expect(arrows.map((a) => _east(a.at)), [
        closeTo(40, 0.5),
        closeTo(80, 0.5),
        closeTo(100, 0.5),
        closeTo(100, 0.5),
      ]);
      expect(arrows.map((a) => _north(a.at)).last, closeTo(60, 0.5));
      expect(arrows.map((a) => a.bearingDeg.round()), [90, 90, 0, 0]);
    });

    test('none face each other where the stretch turns back on itself', () {
      final s = routeStretch(
          outAndBack, _cumulative(outAndBack), 400, 400 + kRouteAheadM);
      final arrows = routeAheadArrows(s, stepM: 30);
      expect(arrows, isNotEmpty);
      for (final a in arrows) {
        // The 100 m to the turn points out; the way back is bare until it
        // passes where the stretch began.
        if (a.bearingDeg.round() == 90) {
          expect(_east(a.at), inInclusiveRange(400, 500));
        } else {
          expect(_east(a.at), lessThan(400));
        }
      }
      expect(arrows.where((a) => a.bearingDeg.round() == 90), hasLength(3));
    });

    test('a step that is no distance gives none', () {
      final line = [const LatLng(0, 10), const LatLng(0, 10.01)];
      expect(routeAheadArrows(line, stepM: 0), isEmpty);
      expect(routeAheadArrows(line, stepM: double.nan), isEmpty);
      expect(routeAheadArrows(const [], stepM: 30), isEmpty);
    });
  });

  group('on the recording map', () {
    // The runner is on the way back, 600 m along, over the track laid going
    // out.
    final track = [for (var e = 0.0; e <= 500; e += 10) _at(e, 0)];

    Widget map({
      double? along = 600,
      List<Waypoint>? route,
      Waypoint? at,
      bool followRunner = true,
      bool reversed = false,
    }) =>
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: LiveRunMap(
              track: track,
              currentPosition: at ?? _at(400, 0),
              plannedRoute: route ?? outAndBack,
              routeAlongM: along,
              routeReversed: reversed,
              activity: ActivityType.run,
              followRunner: followRunner,
            ),
          ),
        );

    Future<void> pumpMap(WidgetTester tester, Widget w) async {
      await tester.pumpWidget(w);
      await tester.pump();
      await tester.pump(Duration.zero);
    }

    final ahead = find.byKey(const ValueKey('route-ahead'));
    List<Polyline> lines(WidgetTester tester) => tester
        .widget<PolylineLayer>(
            find.descendant(of: ahead, matching: find.byType(PolylineLayer)))
        .polylines;
    List<Marker> arrows(WidgetTester tester) => tester
        .widget<MarkerLayer>(
            find.descendant(of: ahead, matching: find.byType(MarkerLayer)))
        .markers;

    testWidgets('the way back is drawn over the track already laid, in the '
        "planned route's colour, with arrows", (tester) async {
      await pumpMap(tester, map());
      final layers =
          tester.widget<FlutterMap>(find.byType(FlutterMap)).children;
      final at = layers.indexWhere((w) => w.key == const ValueKey('route-ahead'));
      expect(at, greaterThan(layers.lastIndexWhere((w) => w is PolylineLayer)),
          reason: 'over every track line');
      expect(
          at,
          lessThan(layers.indexWhere(
              (w) => w.key == const ValueKey('current-position-marker'))),
          reason: 'under the runner');

      final line = lines(tester).last;
      expect(line.color, mapCourseGuideLine(darkBasemap: false));
      expect(_east(line.points.first), closeTo(400, 3));
      expect(_east(line.points.last), closeTo(100, 3));
      expect(lines(tester).first.strokeWidth, greaterThan(8),
          reason: "wider than the track's 8 px casing");
      expect(arrows(tester), isNotEmpty);
    });

    testWidgets('none without a match, past the end, or on a finished map',
        (tester) async {
      await pumpMap(tester, map(along: null));
      expect(ahead, findsNothing);
      await pumpMap(tester, map(along: double.nan));
      expect(ahead, findsNothing);
      await pumpMap(tester, map(followRunner: false));
      expect(ahead, findsNothing);
      await pumpMap(tester, map(along: 1000));
      expect(find.descendant(of: ahead, matching: find.byType(PolylineLayer)),
          findsNothing);
    });

    testWidgets('the glide does not rebuild it, a few metres along do',
        (tester) async {
      await pumpMap(tester, map());
      final line = lines(tester);
      final marks = arrows(tester);
      await tester.pumpWidget(map(along: 601, at: _at(399, 0)));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 22));
        expect(identical(lines(tester), line), isTrue);
        expect(identical(arrows(tester), marks), isTrue);
      }
      await tester.pumpWidget(map(along: 620, at: _at(380, 0)));
      await tester.pump(const Duration(milliseconds: 22));
      expect(identical(lines(tester), line), isFalse);
      expect(_east(lines(tester).last.points.first), closeTo(380, 3));
    });

    testWidgets('run in reverse, the way ahead is the stretch towards the '
        "line's first point, arrows and all", (tester) async {
      final line = [_at(0, 0), _at(500, 0)];
      await pumpMap(tester, map(along: 400, route: line));
      expect(_east(lines(tester).last.points.last), closeTo(500, 3));
      final outward = arrows(tester).first.child as Transform;

      await pumpMap(tester, map(along: 400, route: line, reversed: true));
      final points = lines(tester).last.points;
      expect(_east(points.first), closeTo(400, 3));
      expect(_east(points.last), closeTo(100, 3));
      final homeward = arrows(tester).first.child as Transform;
      // Half a turn apart: the arrow's x axis flips sign.
      expect(homeward.transform.getRotation().entry(0, 0),
          closeTo(-outward.transform.getRotation().entry(0, 0), 1e-3));
    });

    testWidgets('a new route is measured again', (tester) async {
      await pumpMap(tester, map(along: 0));
      expect(_east(lines(tester).last.points.last), closeTo(300, 3));
      await pumpMap(
          tester, map(along: 0, route: [_at(0, 0), _at(0, 800)]));
      expect(_north(lines(tester).last.points.last), closeTo(300, 3));
    });

    testWidgets('a route it cannot measure costs this layer alone',
        (tester) async {
      await pumpMap(tester, map(route: _Broken(outAndBack)));
      expect(find.byType(FlutterMap), findsOneWidget);
      expect(find.byKey(const ValueKey('current-position-marker')),
          findsOneWidget);
      expect(find.descendant(of: ahead, matching: find.byType(PolylineLayer)),
          findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}

/// A route the map can draw and the layer cannot index.
class _Broken extends ListBase<Waypoint> {
  _Broken(this._points);
  final List<Waypoint> _points;

  @override
  int get length => _points.length;
  @override
  set length(int value) => throw UnsupportedError('fixed');

  @override
  Iterable<T> map<T>(T Function(Waypoint) f) => _points.map(f);

  @override
  Waypoint operator [](int index) => throw StateError('broken route');
  @override
  void operator []=(int index, Waypoint value) => throw UnsupportedError('fixed');
}
