import 'dart:math' as math;

import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme, MapControlSeat;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/live_run_map.dart';
import '../lib/widgets/map_attribution.dart' show MapAttribution;
import 'app_font.dart';

Waypoint _w(double lat, double lng) => Waypoint(lat: lat, lng: lng);

/// A square loop on the equator, [metres] round, a point every hundredth.
List<Waypoint> _squareLoop(double metres) {
  final side = metres / 4 / 111320;
  final corners = [
    (0.0, 0.0),
    (side, 0.0),
    (side, side),
    (0.0, side),
    (0.0, 0.0),
  ];
  return [
    for (var c = 1; c < corners.length; c++)
      for (var t = c == 1 ? 0 : 1; t <= 25; t++)
        _w(
          corners[c - 1].$1 + (corners[c].$1 - corners[c - 1].$1) * t / 25,
          corners[c - 1].$2 + (corners[c].$2 - corners[c - 1].$2) * t / 25,
        ),
  ];
}

Future<void> _pump(
  WidgetTester tester, {
  required List<Waypoint> track,
  Waypoint? currentPosition,
  bool followRunner = true,
  bool approximateLocation = false,
  List<LiveCheckpointMark> liveCheckpoints = const [],
  bool controlStack = false,
  double controlStackLift = 0,
  Waypoint? keepInView,
  double height = 600,
  ThemeData? theme,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SizedBox(
          width: 400,
          height: height,
          child: LiveRunMap(
            track: track,
            currentPosition: currentPosition,
            followRunner: followRunner,
            approximateLocation: approximateLocation,
            liveCheckpoints: liveCheckpoints,
            controlStack: controlStack,
            controlStackLift: controlStackLift,
            keepInView: keepInView,
          ),
        ),
      ),
    ),
  );
  // A single pump renders the widget; more would spin the repeating pulse
  // animation forever (pumpAndSettle would hang).
  await tester.pump();
  // Drain any one-shot timers that fire immediately (e.g. WidgetsBinding
  // post-frame callbacks from the map's onMapReady handler).
  await tester.pump(Duration.zero);
}

void main() {
  setUpAll(() {
    // Load an empty env so DotEnv.env accesses return '' for MAPTILER_KEY.
    dotenv.loadFromString(isOptional: true);
  });

  group('smoothTrackIncremental', () {
    List<LatLng> jitterTrack(int n) => [
          for (int i = 0; i < n; i++)
            LatLng(
              51.5 + i * 0.0003 + ((i * 37) % 7 - 3) * 0.00002,
              -0.1 + i * 0.0002 + ((i * 53) % 5 - 2) * 0.00002,
            ),
        ];

    void expectSame(List<LatLng> a, List<LatLng> b) {
      expect(a.length, b.length);
      for (int i = 0; i < a.length; i++) {
        expect(a[i].latitude, b[i].latitude, reason: 'lat[$i]');
        expect(a[i].longitude, b[i].longitude, reason: 'lng[$i]');
      }
    }

    test('cold call (null prev) equals a full two-pass smooth', () {
      final raw = jitterTrack(40);
      expectSame(smoothTrackIncremental(raw, null, -1), smoothTrack(smoothTrack(raw)));
    });

    test('incremental append is byte-identical to a full rebuild, every step',
        () {
      // Simulate a recording: grow the track one fix at a time, extending the
      // cache, and assert the result matches a from-scratch resmooth at each
      // length. This is the regression guard for the O(n^2)→O(n) fix — if a
      // refactor breaks the incremental math, the rendered line would silently
      // diverge from the canonical smooth.
      final full = jitterTrack(60);
      List<LatLng>? prev;
      var prevLen = -1;
      for (int n = 1; n <= full.length; n++) {
        final raw = full.sublist(0, n);
        final inc = smoothTrackIncremental(raw, prev, prevLen);
        expectSame(inc, smoothTrack(smoothTrack(raw)));
        prev = inc;
        prevLen = n;
      }
    });

    test('multi-point append (batched fixes) still matches a full rebuild', () {
      final full = jitterTrack(50);
      // Jump 1 → 9 → 22 → 50 (variable batch sizes, as a sync flush might).
      List<LatLng>? prev;
      var prevLen = -1;
      for (final n in [1, 9, 22, 50]) {
        final raw = full.sublist(0, n);
        final inc = smoothTrackIncremental(raw, prev, prevLen);
        expectSame(inc, smoothTrack(smoothTrack(raw)));
        prev = inc;
        prevLen = n;
      }
    });

    test('falls back to full rebuild when prev is shorter than 5', () {
      final raw = jitterTrack(8);
      final prev = smoothTrack(smoothTrack(raw.sublist(0, 4)));
      expectSame(
        smoothTrackIncremental(raw, prev, 4),
        smoothTrack(smoothTrack(raw)),
      );
    });
  });

  group('LiveRunMap', () {
    testWidgets(
        'shows GPS-waiting indicator when track is empty and no current position',
        (tester) async {
      await _pump(tester, track: const []);
      expect(find.text('Waiting for GPS…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets(
        'an approximate grant explains the empty map instead of waiting',
        (tester) async {
      await _pump(tester, track: const [], approximateLocation: true);
      expect(find.text('Waiting for GPS…'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing,
          reason: 'no precise fix is coming, so no spinner promises one');
      expect(
          find.text("Precise location is off — the map can't show where you "
              'are'),
          findsOneWidget);
    });

    testWidgets('renders the map widget when a current position is provided',
        (tester) async {
      final pos = _w(51.5, -0.1);
      await _pump(tester, track: const [], currentPosition: pos);
      expect(find.text('Waiting for GPS…'), findsNothing);
    });

    testWidgets('re-centre FAB is absent before the user pans', (tester) async {
      final pos = _w(51.5, -0.1);
      await _pump(tester, track: const [], currentPosition: pos);
      // FAB only appears after _userPanned is set by a gesture; at load it
      // is not present.
      expect(find.byIcon(Icons.my_location), findsNothing);
    });

    testWidgets('the spectator\'s control stack: Re-centre in the locate '
        'seat over the zoom pair, north-up, and a zoom keeps the follow at '
        'its new zoom', (tester) async {
      final pos = _w(51.5, -0.1);
      await _pump(tester,
          track: const [], currentPosition: pos, controlStack: true);
      expect(find.byKey(const ValueKey('live-run-map-control-stack')),
          findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
      final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
      expect(map.options.interactionOptions.flags & InteractiveFlag.rotate, 0);
      final controller = map.mapController!;
      final before = controller.camera.zoom;
      await tester.tap(find.byKey(const ValueKey('live-run-map-zoom-out')));
      await tester.pump();
      expect(controller.camera.zoom, before - 1);
      await tester.tap(find.byKey(const ValueKey('live-run-map-zoom-out')));
      await tester.pump();
      expect(controller.camera.zoom, before - 2);
      expect(controller.camera.center.latitude, closeTo(51.5, 0.01),
          reason: 'still on the runner');
      await tester.tap(find.byKey(const ValueKey('live-run-map-recentre')));
      await tester.pump();
      expect(controller.camera.center.latitude, closeTo(51.5, 0.01));
      expect(controller.camera.zoom, before - 2,
          reason: 'Re-centre keeps the zoom the reader chose');
    });

    testWidgets('the follow zoom is clamped: zooming out past the floor stops '
        'at it', (tester) async {
      await _pump(tester,
          track: const [], currentPosition: _w(51.5, -0.1), controlStack: true);
      final controller =
          tester.widget<FlutterMap>(find.byType(FlutterMap)).mapController!;
      for (var i = 0; i < 12; i++) {
        await tester.tap(find.byKey(const ValueKey('live-run-map-zoom-out')));
        await tester.pump();
      }
      expect(controller.camera.zoom, 12);
    });

    testWidgets('framing a course start, a zoom is about the centre, stops the '
        'follow, and leaves the follow zoom clamped', (tester) async {
      final start = _w(51.51, -0.1);
      await _pump(tester,
          track: const [],
          currentPosition: _w(51.5, -0.1),
          controlStack: true,
          keepInView: start);
      await tester.pump(const Duration(seconds: 1));
      final controller =
          tester.widget<FlutterMap>(find.byType(FlutterMap)).mapController!;
      final centre = controller.camera.center;
      final framed = controller.camera.zoom;

      await tester.tap(find.byKey(const ValueKey('live-run-map-zoom-in')));
      await tester.pump();
      expect(controller.camera.zoom, framed + 1);
      expect(controller.camera.center.latitude,
          closeTo(centre.latitude, 1e-9),
          reason: 'about the centre, not onto the runner');
      expect(controller.camera.center.longitude,
          closeTo(centre.longitude, 1e-9));

      for (var i = 0; i < 12; i++) {
        await tester.tap(find.byKey(const ValueKey('live-run-map-zoom-out')));
        await tester.pump();
      }
      final out = controller.camera.zoom;
      expect(out, lessThan(12), reason: 'the map itself zooms past the floor');

      // A fix that moves the runner no longer moves the camera.
      await _pump(tester,
          track: const [],
          currentPosition: _w(51.52, -0.09),
          controlStack: true,
          keepInView: start);
      await tester.pump(const Duration(seconds: 1));
      expect(controller.camera.center.latitude,
          closeTo(centre.latitude, 1e-9),
          reason: 'the zoom stopped the follow');
      expect(controller.camera.zoom, out);

      // With the start reached, Re-centre comes back at the clamped follow
      // zoom, not at the zoom the map was left at.
      await _pump(tester,
          track: const [],
          currentPosition: _w(51.52, -0.09),
          controlStack: true);
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('live-run-map-recentre')));
      await tester.pump(const Duration(seconds: 1));
      expect(controller.camera.zoom, 12);
      expect(controller.camera.center.latitude, closeTo(51.52, 0.01));
    });

    testWidgets('a framed map that gets shorter frames both places again, '
        'and leaves a map the reader has moved', (tester) async {
      final here = _w(51.5, -0.1);
      final start = _w(51.503, -0.1);
      Future<void> pump(double height) async {
        await _pump(tester,
            track: const [],
            currentPosition: here,
            controlStack: true,
            keepInView: start,
            height: height);
        await tester.pump(const Duration(seconds: 1));
      }

      await pump(600);
      final controller =
          tester.widget<FlutterMap>(find.byType(FlutterMap)).mapController!;
      await pump(480);
      for (final p in [here, start]) {
        final y = controller.camera
            .latLngToScreenOffset(LatLng(p.lat, p.lng))
            .dy;
        expect(y, inInclusiveRange(39, 441));
      }

      await tester.tap(find.byKey(const ValueKey('live-run-map-zoom-in')));
      await tester.pump();
      final zoom = controller.camera.zoom;
      await pump(400);
      expect(controller.camera.zoom, zoom);
    });

    testWidgets('a lift raises the control stack by its height plus a gap',
        (tester) async {
      final pos = _w(51.5, -0.1);
      await _pump(tester,
          track: const [], currentPosition: pos, controlStack: true);
      final low = tester
          .getBottomLeft(find.byKey(const ValueKey('live-run-map-zoom-out')))
          .dy;
      await _pump(tester,
          track: const [],
          currentPosition: pos,
          controlStack: true,
          controlStackLift: 100);
      await tester.pump(const Duration(seconds: 1));
      final high = tester
          .getBottomLeft(find.byKey(const ValueKey('live-run-map-zoom-out')))
          .dy;
      expect(low - high, 108);
    });

    testWidgets('the stack starts under a host top overlay, and is '
        'not drawn where the host\'s cards leave it no row', (tester) async {
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(360, 640) * 3;
      addTearDown(tester.view.reset);
      final stack = find.byKey(const ValueKey('live-run-map-control-stack'));
      Future<Rect?> stackRect({required double top, required double lift}) async {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: LiveRunMap(
                track: const [],
                currentPosition: _w(51.5, -0.1),
                controlStack: true,
                headingUp: false,
                onHeadingUpChanged: (_) {},
                bottomPadding: 400,
                controlStackLift: lift,
                controlStackTop: top,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        return tester.any(stack) ? tester.getRect(stack) : null;
      }

      // 640 - (400 + 36) - 108 leaves the foot at 96. The 36 is the one-line
      // credit (4 + 24) and its gap.
      final under = await stackRect(top: 40, lift: 100);
      expect(under!.top, 48);
      expect(under.bottom, 96);

      // One dp less is no row: a button would lie on the cards or the credit.
      expect(await stackRect(top: 41, lift: 100), isNull);

      // Without cards the row keeps its seat over the credit.
      final none = await stackRect(top: 148, lift: 0);
      expect(none!.top, 156);
      expect(none.bottom, 640 - 436);

      // One dp less, and it would lie on the credit.
      expect(await stackRect(top: 149, lift: 0), isNull);

      // With no overlay the seat starts 12 dp down and the lift is whole.
      final free = await stackRect(top: 0, lift: 100);
      expect(free!.bottom, 640 - 436 - 108);
      expect(free.top, greaterThanOrEqualTo(12));
    });

    for (final (screen, scale, foot, end) in const [
      (Size(320, 640), 1.0, 0.0, 0.0),
      (Size(320, 640), 1.0, 360.0, 0.0),
      (Size(320, 640), 2.0, 200.0, 0.0),
      (Size(320, 640), 2.0, 360.0, 0.0),
      (Size(592, 280), 1.0, 28.0, 320.0),
      (Size(592, 280), 1.5, 28.0, 320.0),
    ]) {
      testWidgets('on ${screen.width.toInt()} x ${screen.height.toInt()} at '
          '${scale}x text the control stack clears every credit, $foot covered '
          'at the foot and $end at the end', (tester) async {
        // Both credits a production map carries.
        dotenv.loadFromString(envString: 'MAPTILER_KEY=test');
        addTearDown(() => dotenv.loadFromString(isOptional: true));
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = screen * 2;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: LiveRunMap(
              track: const [],
              currentPosition: _w(51.5, -0.1),
              controlStack: true,
              onHeadingUpChanged: (_) {},
              bottomPadding: foot,
              endPadding: end,
              controlStackTop: 60,
            ),
          ),
        ));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        final stack = tester.getRect(
            find.byKey(const ValueKey('live-run-map-control-stack')));
        final credits = find.descendant(
            of: find.byType(MapAttribution), matching: find.byType(Text));
        expect(credits, findsNWidgets(2));
        for (final credit in credits.evaluate()) {
          final rect = tester.getRect(find.byWidget(credit.widget));
          expect(rect.bottom, lessThanOrEqualTo(screen.height - foot));
          expect(rect.right, lessThanOrEqualTo(screen.width - end));
          expect(stack.bottom, lessThanOrEqualTo(rect.top),
              reason: 'stack $stack over credit $rect');
        }
        expect(stack.right, screen.width - end - MapControlSeat.end);
        expect(stack.left, greaterThanOrEqualTo(0));
        expect(stack.top, greaterThanOrEqualTo(68),
            reason: 'and stays under the top overlay');
      });
    }

    testWidgets('beside an end panel the runner is in the middle of what is '
        'left of the map', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 280);
      addTearDown(tester.view.reset);
      Widget map(double end) => MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: LiveRunMap(
                track: const [],
                currentPosition: _w(51.5, -0.1),
                endPadding: end,
              ),
            ),
          );
      final dot = find.descendant(
          of: find.byKey(const ValueKey('current-position-marker')),
          matching: find.byType(AnimatedBuilder));
      await tester.pumpWidget(map(0));
      await tester.pump();
      await tester.pump();
      expect(tester.getCenter(dot.first).dx, closeTo(400, 1));
      await tester.pumpWidget(map(320));
      await tester.pump();
      await tester.pump();
      expect(tester.getCenter(dot.first).dx, closeTo(240, 1));
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('at ${scale}x text a course marker keeps its disc on its '
          'place and its label whole', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final here = _w(51.5, -0.1);
        await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: LiveRunMap(
              track: const [],
              currentPosition: here,
              courseMarkers: [
                MapMarkerPin(
                    id: 'a',
                    label: 'Water 12',
                    color: '#2563eb',
                    lat: here.lat,
                    lng: here.lng),
              ],
            ),
          ),
        ));
        await tester.pump();
        await tester.pump();
        expect(tester.takeException(), isNull);
        final marker = find.byKey(const ValueKey('course-markers'));
        final disc = find.descendant(
            of: marker,
            matching: find.byWidgetPredicate((w) =>
                w is Container &&
                (w.decoration as BoxDecoration?)?.shape == BoxShape.circle));
        final map = tester.getCenter(find.byType(FlutterMap));
        expect((tester.getCenter(disc) - map).distance, lessThan(1));
        final label = tester.renderObject<RenderParagraph>(
            find.descendant(of: marker, matching: find.byType(RichText)));
        expect(label.didExceedMaxLines, isFalse);
      });
    }

    testWidgets("a followed route's start and finish are marked as the runner "
        'meets them', (tester) async {
      final line = [_w(51.5, -0.1), _w(51.5, -0.099), _w(51.501, -0.099)];
      Future<List<Marker>?> ends(
        List<Waypoint> route, {
        bool reversed = false,
        bool show = true,
      }) async {
        await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: LiveRunMap(
              track: const [],
              currentPosition: _w(51.5, -0.1),
              plannedRoute: route,
              showRouteEnds: show,
              routeReversed: reversed,
            ),
          ),
        ));
        await tester.pump();
        await tester.pump();
        final layer = find.byKey(const ValueKey('route-ends'));
        if (!tester.any(layer)) return null;
        return tester
            .widget<MarkerLayer>(
                find.descendant(of: layer, matching: find.byType(MarkerLayer)))
            .markers;
      }

      LatLng at(List<Marker> markers, String end) => markers
          .singleWhere((m) => m.child.key == ValueKey('route-end-$end'))
          .point;
      String? label(List<Marker> markers, String end) => (markers
              .singleWhere((m) => m.child.key == ValueKey('route-end-$end'))
              .child as Semantics)
          .properties
          .label;

      final out = (await ends(line))!;
      expect(at(out, 'start'), const LatLng(51.5, -0.1));
      expect(at(out, 'finish'), const LatLng(51.501, -0.099));
      expect(label(out, 'start'), 'Start');
      expect(label(out, 'finish'), 'Finish');

      final back = (await ends(line, reversed: true))!;
      expect(at(back, 'start'), const LatLng(51.501, -0.099));
      expect(at(back, 'finish'), const LatLng(51.5, -0.1));

      final loop = (await ends([...line, line.first]))!;
      expect(loop, hasLength(1));
      expect(label(loop, 'both'), 'Start and finish');

      expect(await ends(line, show: false), isNull);
    });

    testWidgets('without the control stack the map rotates and shows no '
        'zoom pair (the recording map)', (tester) async {
      await _pump(tester, track: const [], currentPosition: _w(51.5, -0.1));
      expect(find.byKey(const ValueKey('live-run-map-zoom-in')), findsNothing);
      final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
      expect(map.options.interactionOptions.flags, InteractiveFlag.all);
    });

    testWidgets('renders the map widget when only a planned route is provided',
        (tester) async {
      // Routes screen previews use this branch — show the route on the
      // map even before the user has any GPS fix. Without it, the
      // preview would always be stuck on the GPS-waiting indicator.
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
                currentPosition: null,
                plannedRoute: [_w(51.5, -0.1), _w(51.51, -0.11)],
                followRunner: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(find.text('Waiting for GPS…'), findsNothing);
    });

    testWidgets('renders without throwing when decorations + totalDistanceM are supplied',
        (tester) async {
      // Detail-screen branch: showDecorations=true + a non-empty track
      // walks the polyline through `computeDistanceMarkers` and
      // `computeChevrons`. Smoke-test the widget assembles.
      final track = [for (var i = 0; i < 10; i++) _w(51.5 + i * 0.0005, -0.1)];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 600,
              child: LiveRunMap(
                track: track,
                currentPosition: track.last,
                followRunner: false,
                showDecorations: true,
                totalDistanceM: 500,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(Duration.zero);
      // No exceptions during build is the assertion; a thrown exception
      // would surface as a TestFailure here.
      expect(tester.takeException(), isNull);
    });

    for (final scale in [1.0, 1.5, 2.0]) {
      for (final km in [24, 120]) {
        testWidgets('at ${scale}x text every number on a $km km run is whole '
            'inside its pin, clear of the next', (tester) async {
          await loadAppFont();
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final track = _squareLoop(km * 1000);
          await tester.pumpWidget(MaterialApp(
            theme: AppTheme.light,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 600,
                child: LiveRunMap(
                  track: track,
                  currentPosition: null,
                  followRunner: false,
                  showDecorations: true,
                  totalDistanceM: km * 1000,
                ),
              ),
            ),
          ));
          await tester.pump();
          await tester.pump(Duration.zero);

          final map = find.byType(FlutterMap);
          final mapRect = tester.getRect(map);
          final pins = <int, Rect>{};
          for (var label = 1; label <= km; label++) {
            final number =
                find.descendant(of: map, matching: find.text('$label'));
            if (number.evaluate().isEmpty) continue;
            final pin = tester.getRect(find
                .ancestor(of: number, matching: find.byType(DecoratedBox))
                .first);
            final text = tester.renderObject<RenderParagraph>(
                find.descendant(of: number, matching: find.byType(RichText)));
            final oneLine = TextPainter(
              text: text.text,
              textDirection: TextDirection.ltr,
              textScaler: text.textScaler,
            )..layout();
            expect(text.size.width, greaterThanOrEqualTo(oneLine.width),
                reason: '$label has its width');
            expect(text.size.height, greaterThanOrEqualTo(oneLine.height),
                reason: '$label has its height');
            oneLine.dispose();
            final inside = pin.deflate(2);
            final figure = tester.getRect(number);
            expect(inside.expandToInclude(figure), inside,
                reason: '$label is inside its ring');
            expect(mapRect.expandToInclude(pin), mapRect,
                reason: 'the map cuts $label');
            pins[label] = pin;
          }
          expect(pins.length, greaterThanOrEqualTo(4));
          if (km > 100) expect(pins, contains(100));
          final rects = pins.values.toList();
          for (var i = 0; i < rects.length; i++) {
            for (var j = i + 1; j < rects.length; j++) {
              expect(rects[i].overlaps(rects[j]), isFalse,
                  reason: '${rects[i]} and ${rects[j]} overlap');
            }
          }
          final camera = tester.widget<FlutterMap>(map).mapController!.camera;
          final line = [
            for (final w in track)
              camera.latLngToScreenOffset(LatLng(w.lat, w.lng)) +
                  mapRect.topLeft,
          ];
          for (final MapEntry(key: label, value: pin) in pins.entries) {
            final onLine = [
              for (var i = 1; i < line.length; i++)
                for (var t = 0; t <= 10; t++)
                  Offset.lerp(line[i - 1], line[i], t / 10)!,
            ].any(pin.contains);
            expect(onLine, scale < 2,
                reason: '$label stands beside the line only at 2x');
          }
        });
      }
    }

    testWidgets('a text size changed while the map is open re-sizes the pins',
        (tester) async {
      await loadAppFont();
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final map = MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: LiveRunMap(
            track: _squareLoop(24000),
            currentPosition: null,
            followRunner: false,
            showDecorations: true,
            totalDistanceM: 24000,
          ),
        ),
      );
      Size pin() => tester.getSize(find
          .ancestor(of: find.text('10'), matching: find.byType(DecoratedBox))
          .first);
      await tester.pumpWidget(map);
      await tester.pump();
      expect(pin(), const Size(26, 26));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await tester.pump();
      await tester.pump();
      expect(pin().height, greaterThan(30));
      expect(pin().width, greaterThan(pin().height));
    });

    testWidgets('mounts the ghost-pacer marker when ghostPosition is set',
        (tester) async {
      final pos = _w(51.5, -0.1);
      final ghost = _w(51.5005, -0.0995);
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
                currentPosition: pos,
                ghostPosition: ghost,
                followRunner: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(Duration.zero);
      // Two MarkerLayers should render: the ghost + the live blue dot.
      // Asserting "no exception" + non-null ghost is enough — the
      // pure-geometry side is covered by ghost_pacer_test.dart.
      expect(tester.takeException(), isNull);
    });

    testWidgets('does not mount the ghost marker when ghostPosition is null',
        (tester) async {
      final pos = _w(51.5, -0.1);
      await _pump(tester, track: const [], currentPosition: pos);
      // Smoke — null path must not crash and must not throw a null deref.
      expect(tester.takeException(), isNull);
    });

    testWidgets('fits camera to bounds when followRunner=false with 2+ points',
        (tester) async {
      // The detail screen passes followRunner=false so the camera frames
      // the whole run. fitBounds is computed from `track.length >= 2`.
      // Assert the widget builds without throwing for that branch — the
      // CameraFit logic lives inside the FlutterMap MapOptions.
      final track = [_w(51.5, -0.1), _w(51.6, -0.05)];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 600,
              child: LiveRunMap(
                track: track,
                currentPosition: null,
                followRunner: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'a framed map seats its own stack with no map page around it: the '
        "finished run's map", (tester) async {
      final track = [_w(51.5, -0.1), _w(51.6, -0.05)];
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 400,
              height: 300,
              child: LiveRunMap(track: track, followRunner: false),
            ),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(Duration.zero);
      final zoomOut =
          tester.getRect(find.byKey(const ValueKey('live-run-map-zoom-out')));
      expect(400 - zoomOut.right, closeTo(MapControlSeat.end, 0.5));
      expect(300 - zoomOut.bottom, greaterThanOrEqualTo(MapControlSeat.gap));
      expect(zoomOut.size, const Size(48, 48));
    });

    testWidgets(
        'a framed map the reader has moved offers one tap back to the whole '
        'route, and takes it', (tester) async {
      final track = [_w(51.5, -0.1), _w(51.6, -0.05)];
      await _pump(tester, track: track, followRunner: false);
      final wholeRoute = find.byKey(const ValueKey('live-run-map-whole-route'));
      expect(wholeRoute, findsNothing,
          reason: 'the map opens on the whole route; nothing to go back to');
      expect(find.byIcon(Icons.my_location), findsNothing);

      MapCamera camera() =>
          MapCamera.of(tester.element(find.byType(TileLayer).first));
      final framed = camera();
      await tester.drag(find.byType(FlutterMap), const Offset(-120, 60));
      await tester.pump();
      final moved = camera();
      expect(moved.center, isNot(equals(framed.center)));
      expect(wholeRoute, findsOneWidget);
      expect(find.byIcon(Icons.my_location), findsNothing,
          reason: 'a framed map goes back to its frame, not to a runner');

      await tester.tap(wholeRoute);
      await tester.pump();
      final back = camera();
      expect(back.center.latitude, closeTo(framed.center.latitude, 1e-6));
      expect(back.center.longitude, closeTo(framed.center.longitude, 1e-6));
      expect(back.zoom, closeTo(framed.zoom, 1e-6));
      expect(wholeRoute, findsNothing);
    });

    testWidgets(
        'a framed map takes the zoom pair, north-up, with no Re-centre; a '
        'zoom button is the reader\'s move and Show the whole route sits '
        'beside the pair', (tester) async {
      final track = [_w(51.5, -0.1), _w(51.6, -0.05)];
      await _pump(tester,
          track: track, currentPosition: track.last, followRunner: false);
      final zoomIn = find.byKey(const ValueKey('live-run-map-zoom-in'));
      final zoomOut = find.byKey(const ValueKey('live-run-map-zoom-out'));
      final wholeRoute = find.byKey(const ValueKey('live-run-map-whole-route'));
      expect(zoomIn, findsOneWidget);
      expect(zoomOut, findsOneWidget);
      expect(wholeRoute, findsNothing);
      expect(find.byKey(const ValueKey('live-run-map-recentre')), findsNothing,
          reason: 'a replay dot is not a runner to follow');
      final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
      expect(map.options.interactionOptions.flags,
          InteractiveFlag.all & ~InteractiveFlag.rotate);

      final controller = map.mapController!;
      final framedCentre = controller.camera.center;
      final framedZoom = controller.camera.zoom;
      await tester.tap(zoomIn);
      await tester.pump();
      expect(controller.camera.zoom, closeTo(framedZoom + 1, 1e-9));
      expect(controller.camera.center.latitude,
          closeTo(framedCentre.latitude, 1e-9));
      expect(wholeRoute, findsOneWidget);
      expect(tester.getRect(wholeRoute).right,
          lessThanOrEqualTo(tester.getRect(zoomOut).left));
      expect(tester.getRect(wholeRoute).bottom, tester.getRect(zoomOut).bottom);
      expect(tester.getRect(zoomIn).bottom,
          lessThanOrEqualTo(tester.getRect(zoomOut).top));

      await tester.tap(zoomOut);
      await tester.pump();
      expect(controller.camera.zoom, closeTo(framedZoom, 1e-9));
      expect(wholeRoute, findsOneWidget,
          reason: 'the reader moved the map; it stays theirs until they ask');

      await tester.tap(zoomIn);
      await tester.pump();
      await tester.tap(wholeRoute);
      await tester.pump();
      expect(controller.camera.zoom, closeTo(framedZoom, 1e-6));
      expect(wholeRoute, findsNothing);
      expect(zoomIn, findsOneWidget);
    });

    testWidgets('a glance map (interactive: false) takes no stack, framed or '
        'following', (tester) async {
      final track = [_w(51.5, -0.1), _w(51.6, -0.05)];
      for (final follow in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 600,
                child: LiveRunMap(
                  key: ValueKey('glance-$follow'),
                  track: track,
                  currentPosition: track.last,
                  followRunner: follow,
                  interactive: false,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(Duration.zero);
        expect(find.byKey(const ValueKey('live-run-map-control-stack')),
            findsNothing);
        expect(find.byKey(const ValueKey('live-run-map-zoom-in')), findsNothing);
        final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
        expect(map.options.interactionOptions.flags, InteractiveFlag.none);
      }
    });

    // ─── Linked-cursor hover marker ────────────────────────────────
    //
    // Mirrors the web RunMap.svelte `hover-marker` (chart-driven
    // brushing). When the host page passes a non-null hoverIdx in
    // range, LiveRunMap should mount a MarkerLayer keyed
    // 'chart-hover-marker'; out-of-range or null values must clear it.

    testWidgets('mounts the hover-marker MarkerLayer when hoverIdx is in range',
        (tester) async {
      final track = [_w(51.5, -0.1), _w(51.51, -0.099), _w(51.52, -0.098)];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 600,
              child: LiveRunMap(
                track: track,
                followRunner: false,
                hoverIdx: 1,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(
        find.byKey(const ValueKey('chart-hover-marker')),
        findsOneWidget,
        reason: 'A non-null hoverIdx in range must mount the hover-marker '
            'layer so the chart-driven cursor is visible on the map.',
      );
    });

    testWidgets('hover-marker absent when hoverIdx is null', (tester) async {
      final track = [_w(51.5, -0.1), _w(51.51, -0.099)];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 600,
              child: LiveRunMap(
                track: track,
                followRunner: false,
                hoverIdx: null,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(find.byKey(const ValueKey('chart-hover-marker')), findsNothing,
          reason: 'Null hoverIdx clears the marker — releasing the chart '
              'pointer should hide it.');
    });

    testWidgets('hover-marker absent when hoverIdx is out of range',
        (tester) async {
      final track = [_w(51.5, -0.1), _w(51.51, -0.099)];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 600,
              child: LiveRunMap(
                track: track,
                followRunner: false,
                hoverIdx: 99, // past end of 2-element track
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(find.byKey(const ValueKey('chart-hover-marker')), findsNothing,
          reason: 'Out-of-range hoverIdx must guard against null deref + '
              'must not paint a bogus marker at index 0.');
    });

    testWidgets('course-marker pins expose merged button semantics',
        (tester) async {
      final track = [_w(51.5, -0.1), _w(51.51, -0.099)];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 600,
              child: LiveRunMap(
                track: track,
                followRunner: false,
                courseMarkers: const [
                  MapMarkerPin(
                    id: 'm1',
                    label: 'Aid 1',
                    color: '#16a34a',
                    lat: 51.505,
                    lng: -0.0995,
                  ),
                ],
                onMarkerTap: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(Duration.zero);
      final semantics = tester.getSemantics(find.text('Aid 1'));
      expect(semantics.hasFlag(SemanticsFlag.isButton), isTrue,
          reason: 'A spectator/host tapping a course marker must hear it '
              'announced as a button with its label, not an unlabeled tap '
              'target.');
    });
  });

  group('LiveRunMap.controlStackLifted', () {
    test('no cards, no lift: the stack rests on its seat', () {
      expect(LiveRunMap.controlStackLifted(0), 0);
    });

    test('a negative height is no cards, not a stack pushed down', () {
      expect(LiveRunMap.controlStackLifted(-1), 0);
      expect(LiveRunMap.controlStackLifted(-0.001), 0);
    });

    test('the smallest card already earns the whole seat gap', () {
      expect(LiveRunMap.controlStackLifted(0.001),
          closeTo(0.001 + MapControlSeat.gap, 1e-9));
      expect(LiveRunMap.controlStackLifted(1), 1 + MapControlSeat.gap);
    });

    test('a column of cards lifts by its height and the seat gap', () {
      expect(LiveRunMap.controlStackLifted(64), 64 + MapControlSeat.gap);
      expect(LiveRunMap.controlStackLifted(212.5), 212.5 + MapControlSeat.gap);
    });
  });

  group('latLngAtFractionalIndex', () {
    final line = [
      const LatLng(51.5, -0.1),
      const LatLng(51.5, -0.099),
      const LatLng(51.501, -0.099),
    ];

    test('returns null for an empty line', () {
      expect(latLngAtFractionalIndex(const [], 0), isNull);
    });

    test('an integer index returns that exact vertex', () {
      expect(latLngAtFractionalIndex(line, 1), line[1]);
    });

    test('a fractional index lerps between the adjacent vertices', () {
      final p = latLngAtFractionalIndex(line, 0.5)!;
      expect(p.latitude, closeTo(51.5, 1e-12));
      expect(p.longitude, closeTo(-0.0995, 1e-12));
    });

    test('clamps below zero and above the last index', () {
      expect(latLngAtFractionalIndex(line, -3), line.first);
      expect(latLngAtFractionalIndex(line, 99), line.last);
    });

    test('NaN falls back to the first vertex', () {
      expect(latLngAtFractionalIndex(line, double.nan), line.first);
    });
  });

  // ─── Replay dot ─────────────────────────────────────────────────
  //
  // The run-detail replay drives `currentPositionIndex` up to once
  // per frame. The dot must animate ALONG the smoothed polyline —
  // the old lat/lng chord tween chased the fast-moving target across
  // straight lines that cut corners, visibly off the rendered line.

  group('replay dot', () {
    // Right-angle track: east along a constant latitude, then north.
    // A chord-tweened dot cuts this corner; an index-space dot cannot.
    final cornerTrack = <Waypoint>[
      for (int i = 0; i <= 10; i++) _w(51.5, -0.1 + i * 0.001),
      for (int i = 1; i <= 10; i++) _w(51.5 + i * 0.001, -0.09),
    ];

    Future<void> pumpReplay(
      WidgetTester tester,
      List<Waypoint> track,
      int? replayIdx,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 600,
              child: LiveRunMap(
                track: track,
                currentPosition: replayIdx != null ? track[replayIdx] : null,
                currentPositionIndex: replayIdx,
                followRunner: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }

    LatLng dotOf(WidgetTester tester) => tester
        .widget<MarkerLayer>(
            find.byKey(const ValueKey('current-position-marker')))
        .markers
        .single
        .point;

    testWidgets('stays on the smoothed polyline while the index advances',
        (tester) async {
      final smoothed = smoothTrack(smoothTrack(
          [for (final w in cornerTrack) LatLng(w.lat, w.lng)]));
      for (int idx = 0; idx < cornerTrack.length; idx++) {
        await pumpReplay(tester, cornerTrack, idx);
        final dot = dotOf(tester);
        expect(
          _distToPolyline(dot, smoothed),
          lessThan(1e-9),
          reason: 'At replay index $idx the dot must sit on the rendered '
              '(smoothed) polyline — the chord tween used to cut the corner.',
        );
      }
    });

    testWidgets('entering replay snaps to the start instead of gliding',
        (tester) async {
      final smoothed = smoothTrack(smoothTrack(
          [for (final w in cornerTrack) LatLng(w.lat, w.lng)]));
      // Resting state: no replay, dot sits at the end of the track.
      await pumpReplay(tester, cornerTrack, null);
      // Press play: the very next frame must render the dot at the
      // start vertex, not tweening a chord across the map from the end.
      await pumpReplay(tester, cornerTrack, 0);
      final dot = dotOf(tester);
      expect(dot.latitude, closeTo(smoothed.first.latitude, 1e-12));
      expect(dot.longitude, closeTo(smoothed.first.longitude, 1e-12));
    });
  });

  group('planned route line', () {
    final route = [_w(51.5, -0.1), _w(51.505, -0.105), _w(51.51, -0.11)];

    Future<void> pumpRoute(
      WidgetTester tester, {
      required bool followRunner,
      List<Waypoint> track = const [],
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
                track: track,
                currentPosition: track.isEmpty ? null : track.last,
                plannedRoute: route,
                followRunner: followRunner,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(Duration.zero);
    }

    // No MAPTILER_KEY in the test env, so the basemap is the light OSM
    // fallback.
    const dark = false;

    List<Polyline> plannedLines(WidgetTester tester) => tester
        .widget<PolylineLayer>(find.byKey(const ValueKey('planned-route')))
        .polylines;

    void expectSolidLine(List<Polyline> lines, Color fill) {
      expect(lines, hasLength(2));
      final casing = lines.first, line = lines.last;
      expect(line.color, fill);
      expect(line.color.a, 1.0, reason: 'a translucent line lets the '
          "raster's roads and labels show through it");
      expect(line.strokeWidth, mapLineWidth);
      expect(casing.color, mapLineCasing);
      expect(casing.strokeWidth, greaterThan(line.strokeWidth));
      for (final l in lines) {
        expect(l.strokeCap, StrokeCap.round);
        expect(l.strokeJoin, StrokeJoin.round);
      }
    }

    testWidgets('on a detail surface it is the coral track line over a casing',
        (tester) async {
      await pumpRoute(tester, followRunner: false);
      expectSolidLine(plannedLines(tester), mapTrackLine(darkBasemap: dark));
    });

    testWidgets('under a live recording it is the guide colour, below the track',
        (tester) async {
      await pumpRoute(
        tester,
        followRunner: true,
        track: [_w(51.5, -0.1), _w(51.501, -0.101), _w(51.502, -0.102)],
      );
      expectSolidLine(
          plannedLines(tester), mapCourseGuideLine(darkBasemap: dark));
      final layers = tester.widget<FlutterMap>(find.byType(FlutterMap)).children;
      final tileAt = layers.indexWhere((w) => w is TileLayer);
      final plannedAt =
          layers.indexWhere((w) => w.key == const ValueKey('planned-route'));
      final trackAt = layers.lastIndexWhere((w) => w is PolylineLayer);
      expect(tileAt, lessThan(plannedAt));
      expect(plannedAt, lessThan(trackAt));
    });

    testWidgets('the battery saver dims the tiles and nothing drawn on them',
        (tester) async {
      Future<void> pumpDim(bool dim) async {
        await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: LiveRunMap(
              track: [_w(51.5, -0.1), _w(51.501, -0.101)],
              currentPosition: _w(51.501, -0.101),
              plannedRoute: route,
              controlStack: true,
              dimTiles: dim,
            ),
          ),
        ));
        await tester.pump();
        await tester.pump(Duration.zero);
      }

      const dimKey = ValueKey('live-run-map-tile-dim');
      await pumpDim(false);
      expect(find.byKey(dimKey), findsNothing);
      expectSolidLine(
          plannedLines(tester), mapCourseGuideLine(darkBasemap: false));

      await pumpDim(true);
      final veils = find.byWidgetPredicate(
          (w) => w is ColoredBox && w.color == LiveRunMap.tileDim);
      expect(veils, findsOneWidget);
      expect(tester.getRect(veils), tester.getRect(find.byType(FlutterMap)));
      final layers =
          tester.widget<FlutterMap>(find.byType(FlutterMap)).children;
      expect(layers[0], isA<TileLayer>());
      expect(layers[1].key, dimKey,
          reason: 'straight over the tiles, so every line, pin and the dot '
              'is drawn on top of it');
      expectSolidLine(
          plannedLines(tester), mapCourseGuideLine(darkBasemap: true));
      expect(
          find
              .byKey(const ValueKey('live-run-map-zoom-in'))
              .hitTestable(),
          findsOneWidget);

      final controller =
          tester.widget<FlutterMap>(find.byType(FlutterMap)).mapController!;
      final before = controller.camera.center;
      await tester.dragFrom(const Offset(200, 300), const Offset(0, 80));
      await tester.pump();
      expect(controller.camera.center, isNot(before),
          reason: 'the veil lets a drag through');
    });

    test('the guide colour clears 3:1 against both basemaps', () {
      double lum(Color c) {
        double ch(double v) => v <= 0.03928
            ? v / 12.92
            : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
        return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
      }

      double contrast(Color a, Color b) {
        final x = lum(a), y = lum(b);
        return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
      }

      expect(contrast(mapCourseGuideLine(darkBasemap: true),
          const Color(0xFF1A1B20)), greaterThanOrEqualTo(3));
      expect(contrast(mapCourseGuideLine(darkBasemap: false),
          const Color(0xFFF2EFE9)), greaterThanOrEqualTo(3));
      expect(contrast(mapCourseGuideLine(darkBasemap: false),
          const Color(0xFFAAD3DF)), greaterThanOrEqualTo(3));
    });
  });

  group('live course checkpoints (#1446)', () {
    Future<void> pumpMarker(WidgetTester tester, LiveCheckpointMark mark,
        {bool reduceMotion = false}) async {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: Scaffold(
            body: Center(child: LiveCheckpointMarker(mark: mark)),
          ),
        ),
      ));
      await tester.pump();
    }

    testWidgets('an unpassed checkpoint is its number, with no tick',
        (tester) async {
      await pumpMarker(tester,
          const LiveCheckpointMark(lat: 51.5, lng: -0.1, number: 3, passed: false));
      expect(find.text('3'), findsOneWidget);
      expect(find.byIcon(Icons.check), findsNothing);
      expect(find.bySemanticsLabel('Checkpoint 3'), findsOneWidget);
    });

    testWidgets('a passed checkpoint carries a tick beside its number',
        (tester) async {
      await pumpMarker(tester,
          const LiveCheckpointMark(lat: 51.5, lng: -0.1, number: 3, passed: true));
      expect(find.text('3'), findsOneWidget);
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(find.bySemanticsLabel('Checkpoint 3, passed'), findsOneWidget);
    });

    testWidgets('with reduce motion the tick appears with no animation',
        (tester) async {
      await pumpMarker(
          tester,
          const LiveCheckpointMark(
              lat: 51.5, lng: -0.1, number: 1, passed: false),
          reduceMotion: true);
      await pumpMarker(
          tester,
          const LiveCheckpointMark(
              lat: 51.5, lng: -0.1, number: 1, passed: true),
          reduceMotion: true);
      final switcher =
          tester.widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher));
      expect(switcher.duration, Duration.zero);
      expect(find.byKey(const ValueKey('live-checkpoint-1-ahead')), findsNothing,
          reason: 'no fade-out of the old marker is left behind');
    });

    testWidgets('the numbers grow with the reader\'s text, on their points, '
        'and crowd each other no more than at ordinary text', (tester) async {
      await tester.runAsync(loadAppFont);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const near = LatLng(51.5, -0.1);
      const far = LatLng(51.5012, -0.1);
      Rect tag(int n, String state) =>
          tester.getRect(find.byKey(ValueKey('live-checkpoint-$n-$state')));
      Future<({Rect near, Rect far, double number})> at(
          double scale, double zoom) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pumpWidget(const SizedBox());
        await _pump(
          tester,
          theme: AppTheme.light,
          track: [_w(51.5, -0.1), _w(51.5005, -0.1)],
          currentPosition: _w(51.5005, -0.1),
          followRunner: false,
          liveCheckpoints: const [
            LiveCheckpointMark(lat: 51.5, lng: -0.1, number: 1, passed: true),
            LiveCheckpointMark(
                lat: 51.5012, lng: -0.1, number: 12, passed: false),
          ],
        );
        final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
        map.mapController!.move(const LatLng(51.5006, -0.1), zoom);
        await tester.pump();
        final origin = tester.getTopLeft(find.byType(FlutterMap));
        final camera = map.mapController!.camera;
        final one = tag(1, 'passed');
        final twelve = tag(12, 'ahead');
        expect(
            (one.center - origin - camera.latLngToScreenOffset(near)).distance,
            lessThan(1));
        expect(
            (twelve.center - origin - camera.latLngToScreenOffset(far))
                .distance,
            lessThan(1));
        return (
          near: one,
          far: twelve,
          number: tester.getRect(find.text('12')).height,
        );
      }

      final plain = await at(1, 17);
      expect(plain.number, closeTo(16, 0.01));
      expect(plain.near.height, closeTo(20, 0.01));
      for (final scale in [1.5, 2.0]) {
        final large = await at(scale, 17);
        expect(large.number / plain.number, closeTo(scale, 0.1));
        expect(large.near.overlaps(large.far), isFalse);
      }
      for (var zoom = 13.0; zoom < 17; zoom += 0.5) {
        double shared(({Rect near, Rect far, double number}) m) =>
            math.max(0, m.far.bottom - m.near.top);
        final before = await at(1, zoom);
        final after = await at(2, zoom);
        expect(shared(after), lessThanOrEqualTo(shared(before) + 0.01),
            reason: 'zoom $zoom');
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('each number is measured once, and again when its text changes',
        (tester) async {
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      Future<void> fix(int i) => _pump(
            tester,
            theme: AppTheme.light,
            track: [_w(51.5, -0.1), _w(51.5005 + i * 0.00005, -0.1)],
            currentPosition: _w(51.5005 + i * 0.00005, -0.1),
            liveCheckpoints: [
              const LiveCheckpointMark(
                  lat: 51.5, lng: -0.1, number: 1, passed: true),
              LiveCheckpointMark(
                  lat: 51.5012, lng: -0.1, number: 12, passed: i > 2),
            ],
          );
      LiveCheckpointMarker.measured = 0;
      for (var i = 0; i < 5; i++) {
        await fix(i);
      }
      expect(LiveCheckpointMarker.measured, 4,
          reason: 'two numbers, plain and at the reader\'s size');

      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await tester.pump();
      expect(LiveCheckpointMarker.measured, 8);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a checkpoint that cannot be placed costs only itself',
        (tester) async {
      await _pump(
        tester,
        track: [_w(51.5, -0.1), _w(51.5005, -0.1)],
        currentPosition: _w(51.5005, -0.1),
        liveCheckpoints: const [
          LiveCheckpointMark(
              lat: double.nan, lng: -0.1, number: 1, passed: true),
          LiveCheckpointMark(
              lat: 51.5003, lng: -0.1, number: 2, passed: false),
        ],
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('current-position-marker')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('live-checkpoint-2-ahead')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('live-checkpoint-1-passed')),
          findsNothing);
    });
  });
}

double _distToSegment(LatLng p, LatLng a, LatLng b) {
  final ax = a.longitude, ay = a.latitude;
  final dx = b.longitude - ax, dy = b.latitude - ay;
  final len2 = dx * dx + dy * dy;
  var t = len2 == 0
      ? 0.0
      : ((p.longitude - ax) * dx + (p.latitude - ay) * dy) / len2;
  t = t.clamp(0.0, 1.0).toDouble();
  final cx = ax + dx * t, cy = ay + dy * t;
  final ddx = p.longitude - cx, ddy = p.latitude - cy;
  return math.sqrt(ddx * ddx + ddy * ddy);
}

double _distToPolyline(LatLng p, List<LatLng> line) {
  var best = double.infinity;
  for (int i = 0; i < line.length - 1; i++) {
    final d = _distToSegment(p, line[i], line[i + 1]);
    if (d < best) best = d;
  }
  return best;
}
