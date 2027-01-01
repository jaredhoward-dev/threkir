import 'dart:collection' show ListBase;

import 'package:core_models/core_models.dart' show Waypoint;
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme;

import '../lib/gate_crossing.dart' show Gate;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/course_walk_tag.dart';
import '../lib/widgets/live_run_map.dart';
import 'app_font.dart';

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

  group('the walk is named on the map', () {
    setUpAll(loadAppFont);

    final tag = find.byKey(const ValueKey('course-walk-tag'));
    const startTag = ValueKey('park-course-box-both');
    const gate = Gate(lat: _lat, lng: _lng, bearingDeg: 90, halfWidthM: 15);

    Future<void> pumpNamed(
      WidgetTester tester, {
      required Size size,
      double scale = 1,
      Locale locale = const Locale('en'),
      bool still = true,
      List<({double lat, double lng})>? walk = _walk,
      List<LiveCheckpointMark> checkpoints = const [],
      double top = 0,
      double foot = 0,
      double lift = 0,
      Waypoint? keep = _start,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: LiveRunMap(
            track: const [],
            currentPosition: _runner,
            plannedRoute: const [
              _start,
              Waypoint(lat: _lat, lng: _lng + 0.002),
              Waypoint(lat: _lat - 0.002, lng: _lng + 0.002),
              _start,
            ],
            courseBoxes: (start: gate, finish: gate),
            courseWalkIn: walk,
            liveCheckpoints: checkpoints,
            keepInView: keep,
            interactive: !still,
            controlStack: !still,
            controlStackTop: top,
            bottomPadding: foot,
            controlStackLift: lift,
            headingUp: false,
            onHeadingUpChanged: still ? null : (_) {},
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    for (final size in const [Size(312, 360), Size(360, 640)]) {
      for (final scale in const [1.0, 1.5, 2.0]) {
        testWidgets(
            'whole, and clear of the start tag and the dot, at ${scale}x on '
            '${size.width.round()}x${size.height.round()} in every language',
            (tester) async {
          for (final locale in AppLocalizations.supportedLocales) {
            await pumpNamed(tester,
                size: size,
                scale: scale,
                locale: locale,
                still: size.width < 350);
            expect(tester.takeException(), isNull);
            expect(tag, findsOneWidget, reason: '$locale');
            final box = tester.getRect(tag);
            expect((Offset.zero & size).intersect(box), box,
                reason: '$locale: inside the map');
            expect(box.overlaps(tester.getRect(find.byKey(startTag))), isFalse,
                reason: '$locale');
            expect(
                box.overlaps(tester.getRect(find.descendant(
                    of: find.byKey(const ValueKey('current-position-marker')),
                    matching: find.byWidgetPredicate((w) =>
                        w.runtimeType.toString() == '_PulsingDot')))),
                isFalse,
                reason: '$locale');
            final label = find.descendant(of: tag, matching: find.byType(Text));
            final text = tester.getRect(label);
            expect(box.intersect(text), text, reason: '$locale: $text in $box');
            final words = tester.renderObject<RenderBox>(label);
            expect(
                words.size.height,
                greaterThanOrEqualTo(
                    words.getMinIntrinsicHeight(words.size.width) - 0.5),
                reason: '$locale: no line cut');
          }
        });
      }
    }

    testWidgets(
        'it stands clear of the map controls, in a column or folded into a row',
        (tester) async {
      final stack = find.byKey(const ValueKey('live-run-map-control-stack'));
      // Past the runner as the recording map follows them, at street zoom.
      const past = [
        (lat: _lat - 0.00115, lng: _lng - 0.0044),
        (lat: _lat - 0.00095, lng: _lng - 0.0038),
        (lat: _lat, lng: _lng),
      ];
      var folded = 0;
      for (final foot in const [0.0, 300.0, 340.0, 380.0]) {
        for (final top in const [0.0, 100.0, 150.0]) {
          for (final scale in const [1.0, 1.5, 2.0]) {
            await pumpNamed(tester,
                size: const Size(360, 780),
                scale: scale,
                still: false,
                walk: past,
                keep: null,
                top: top,
                foot: foot);
            if (tag.evaluate().isEmpty) continue;
            final controls = tester.getRect(stack);
            if (controls.width > controls.height) folded++;
            final box = tester.getRect(tag);
            final why = 'foot $foot, top $top, ${scale}x';
            expect(box.overlaps(controls), isFalse, reason: why);
            expect(box.top, greaterThanOrEqualTo(top), reason: why);
            expect(box.bottom, lessThanOrEqualTo(780 - foot), reason: why);
          }
        }
      }
      expect(folded, greaterThan(0), reason: 'no folded row was met');
    });

    testWidgets('it stands clear of the cards over the panel', (tester) async {
      const size = Size(360, 780);
      // Down the lower half of the map, where the cards are.
      const down = [
        (lat: _lat - 0.0016, lng: _lng - 0.0005),
        (lat: _lat - 0.0008, lng: _lng - 0.0006),
        (lat: _lat - 0.0005, lng: _lng - 0.0005),
      ];
      var met = 0, shown = 0;
      for (final scale in const [1.0, 1.5, 2.0]) {
        for (final line in const [_walk, down]) {
          await pumpNamed(tester,
              size: size, scale: scale, still: false, walk: line, foot: 200);
          if (tag.evaluate().isNotEmpty &&
              tester.getRect(tag).bottom > 780 - 200 - 200) {
            met++;
          }
          await pumpNamed(tester,
              size: size,
              scale: scale,
              still: false,
              walk: line,
              foot: 200,
              lift: 200);
          if (tag.evaluate().isEmpty) continue;
          shown++;
          expect(tester.getRect(tag).bottom, lessThanOrEqualTo(780 - 200 - 200),
              reason: '${scale}x');
        }
      }
      expect(met, greaterThan(0), reason: 'no tag stood where the cards go');
      expect(shown, greaterThan(0), reason: 'no tag was drawn above them');
    });

    testWidgets('a walk off the screen is not gone through on each camera',
        (tester) async {
      final walk = _Counted([
        for (var i = 0; i < 500; i++) LatLng(_lat + 0.00001 * i, _lng),
      ]);
      final course = _Counted([
        for (var i = 0; i < 500; i++) LatLng(_lat, _lng + 0.00001 * i),
      ]);
      final controller = MapController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: FlutterMap(
          mapController: controller,
          options: const MapOptions(
              initialCenter: LatLng(_lat + 0.0025, _lng), initialZoom: 17),
          children: [
            CourseWalkTag(
              walk: walk,
              course: course,
              label: 'Walk to the start',
              darkBasemap: false,
              clear: (_) => EdgeInsets.zero,
              avoid: (_) => const [],
            ),
          ],
        ),
      ));
      await tester.pump();
      expect(tag, findsOneWidget);

      controller.move(const LatLng(_lat + 0.1, _lng), 17);
      await tester.pump();
      expect(tag, findsNothing);
      walk.reads = course.reads = 0;
      for (var i = 1; i <= 10; i++) {
        controller.move(LatLng(_lat + 0.1 + i * 0.0001, _lng), 17);
        await tester.pump();
      }
      expect(walk.reads, 0);
      expect(course.reads, 0);

      controller.move(const LatLng(_lat + 0.0025, _lng), 17);
      await tester.pump();
      expect(tag, findsOneWidget);
    });

    testWidgets('the same walk and course are made ready once', (tester) async {
      CourseWalkTag named() => tester.widget(find.byType(CourseWalkTag));
      await pumpNamed(tester, size: const Size(360, 640), still: false);
      final first = named();
      await pumpNamed(tester,
          size: const Size(360, 640), still: false, foot: 40);
      expect(identical(named(), first), isFalse);
      expect(identical(named().walk, first.walk), isTrue);
      expect(identical(named().course, first.course), isTrue);

      await pumpNamed(tester,
          size: const Size(360, 640),
          still: false,
          walk: [for (final p in _walk.reversed) p]);
      expect(named().walk.first, LatLng(_walk.last.lat, _walk.last.lng));
    });

    testWidgets('it stands clear of a checkpoint on its line', (tester) async {
      await pumpNamed(tester, size: const Size(360, 640), still: false);
      final at = tester.getCenter(tag);
      final camera = MapCamera.of(tester.element(_walkLayer));
      final under = camera.screenOffsetToLatLng(at);
      await pumpNamed(tester,
          size: const Size(360, 640),
          still: false,
          checkpoints: [
            LiveCheckpointMark(
                lat: under.latitude,
                lng: under.longitude,
                number: 1,
                passed: false),
          ]);
      expect(tag, findsOneWidget);
      expect(
          tester
              .getRect(tag)
              .overlaps(tester.getRect(find.byType(LiveCheckpointMarker))),
          isFalse);
    });

    testWidgets('it is a name and not a control', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpNamed(tester, size: const Size(360, 640), still: false);
      expect(tag, findsOneWidget);
      expect(
          find.ancestor(of: tag, matching: find.byType(IgnorePointer)),
          findsWidgets);
      expect(find.semantics.byLabel('Walk to the start'), findsNothing);
      semantics.dispose();
    });

    testWidgets('no stored walk, no name', (tester) async {
      await pumpNamed(tester, size: const Size(360, 640), walk: null);
      expect(tag, findsNothing);
    });
  });
}

/// Counts each read of a point.
class _Counted extends ListBase<LatLng> {
  _Counted(this._points);

  final List<LatLng> _points;
  int reads = 0;

  @override
  int get length => _points.length;

  @override
  set length(int value) => throw UnsupportedError('fixed');

  @override
  LatLng operator [](int index) {
    reads++;
    return _points[index];
  }

  @override
  void operator []=(int index, LatLng value) => throw UnsupportedError('fixed');
}
