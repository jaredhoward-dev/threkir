import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';
import '../lib/widgets/live_run_map.dart';
import 'pump_until.dart';

const _origin = Waypoint(lat: 51.5, lng: -0.1);

Waypoint _east(double metres) =>
    Waypoint(lat: 51.5, lng: -0.1 + metres / 69_000);

Widget _app(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SizedBox(width: 400, height: 600, child: child),
      ),
    );

Future<void> _pumpMap(
  WidgetTester tester, {
  required Waypoint position,
  bool headingUp = true,
  bool followRunner = true,
  ValueChanged<bool>? onHeadingUpChanged,
  bool controlStack = true,
}) async {
  // The recording map's own configuration (run_screen.dart): the shared
  // control stack, whose rotate gesture is off, so every turn here is the
  // heading-up camera's, not a pinch's.
  await tester.pumpWidget(_app(LiveRunMap(
    track: [_origin],
    currentPosition: position,
    followRunner: followRunner,
    headingUp: headingUp,
    onHeadingUpChanged: onHeadingUpChanged,
    controlStack: controlStack,
  )));
  await tester.pump();
  await tester.pump(Duration.zero);
  await tester.pump(const Duration(milliseconds: 1000));
}

double _rotation(WidgetTester tester) => MapCamera.of(
      tester.element(find.byKey(const ValueKey('current-position-marker'))),
    ).rotation;

void main() {
  setUpAll(() {
    dotenv.loadFromString(isOptional: true);
  });

  group('LiveRunMap heading-up', () {
    testWidgets('north-up on the first fix, then turns to face the heading',
        (tester) async {
      await _pumpMap(tester, position: _origin);
      expect(_rotation(tester), 0);

      await _pumpMap(tester, position: _east(30));
      expect(_rotation(tester), closeTo(270, 1),
          reason: 'running east puts east at the top of the screen');
    });

    testWidgets('holds the heading while stopped', (tester) async {
      await _pumpMap(tester, position: _origin);
      await _pumpMap(tester, position: _east(30));
      final moving = _rotation(tester);
      await _pumpMap(
        tester,
        position: Waypoint(lat: 51.500005, lng: _east(30).lng, speedMps: 0.2),
      );
      await _pumpMap(
        tester,
        position: Waypoint(lat: 51.499995, lng: _east(30).lng, speedMps: 0.3),
      );
      expect(_rotation(tester), moving);
    });

    testWidgets('stays north-up with heading-up off and on a summary map',
        (tester) async {
      await _pumpMap(tester, position: _origin, headingUp: false);
      await _pumpMap(tester, position: _east(30), headingUp: false);
      expect(_rotation(tester), 0);

      await _pumpMap(tester, position: _east(30), headingUp: true);
      expect(_rotation(tester), closeTo(270, 1),
          reason: 'turning it on applies the heading already known');

      await _pumpMap(tester, position: _east(30), headingUp: false);
      expect(_rotation(tester), 0);

      await tester.pumpWidget(_app(LiveRunMap(
        track: [_origin, _east(30), _east(60)],
        followRunner: false,
        headingUp: true,
      )));
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(
        MapCamera.of(tester.element(find.byType(PolylineLayer).first)).rotation,
        0,
      );
    });

    testWidgets('the compass control shows only when given a callback, as '
        "the stack's top round button", (tester) async {
      await _pumpMap(tester, position: _origin);
      expect(find.byKey(const ValueKey('heading-up-toggle')), findsNothing);

      var flipped = <bool>[];
      await _pumpMap(tester, position: _origin, onHeadingUpChanged: flipped.add);
      final toggle = find.byKey(const ValueKey('heading-up-toggle'));
      expect(toggle, findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('live-run-map-control-stack')),
              matching: toggle),
          findsOneWidget);
      expect(find.byTooltip('Heading up'), findsOneWidget);
      expect(find.byIcon(Icons.navigation), findsOneWidget,
          reason: 'on, it shows the direction-of-travel icon');
      expect(tester.getSemantics(toggle),
          containsSemantics(hasToggledState: true, isToggled: true,
              isButton: true, tooltip: 'Heading up'));
      final top = tester.getTopLeft(toggle).dy;
      for (final key in const [
        'live-run-map-recentre',
        'live-run-map-zoom-in',
        'live-run-map-zoom-out',
      ]) {
        expect(tester.getTopLeft(find.byKey(ValueKey(key))).dy,
            greaterThan(top), reason: '$key sits under the compass');
      }
      await tester.tap(toggle);
      expect(flipped, [false]);

      await _pumpMap(tester,
          position: _origin,
          headingUp: false,
          onHeadingUpChanged: flipped.add);
      expect(find.byIcon(Icons.explore), findsOneWidget);
      expect(tester.getSemantics(toggle),
          containsSemantics(hasToggledState: true, isToggled: false));
    });

    testWidgets('without the stack there is no toggle and no zoom pair',
        (tester) async {
      await _pumpMap(tester,
          position: _origin, onHeadingUpChanged: (_) {}, controlStack: false);
      expect(find.byKey(const ValueKey('heading-up-toggle')), findsNothing);
      expect(find.byKey(const ValueKey('live-run-map-zoom-in')), findsNothing);
    });

    testWidgets('a zoom button keeps the follow at the new zoom, facing the '
        'heading', (tester) async {
      await _pumpMap(tester, position: _origin, onHeadingUpChanged: (_) {});
      await _pumpMap(tester, position: _east(30), onHeadingUpChanged: (_) {});
      expect(_rotation(tester), closeTo(270, 1));

      MapCamera camera() => MapCamera.of(tester
          .element(find.byKey(const ValueKey('current-position-marker'))));
      final before = camera().zoom;
      await tester.tap(find.byKey(const ValueKey('live-run-map-zoom-out')));
      await tester.pump();
      expect(camera().zoom, before - 1);
      final centre = camera().center;
      await _pumpMap(tester, position: _east(60), onHeadingUpChanged: (_) {});
      await tester.pump(const Duration(milliseconds: 1000));
      expect(camera().zoom, before - 1, reason: 'the next fix keeps the zoom');
      expect(camera().center, isNot(centre),
          reason: 'and the camera still follows the runner');
      expect(_rotation(tester), closeTo(270, 1));
    });

    testWidgets('the choice is a device preference that survives a reload',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      expect(prefs.mapHeadingUp, isTrue, reason: 'default heading-up');

      await tester.pumpWidget(_app(ListenableBuilder(
        listenable: prefs,
        builder: (context, _) => LiveRunMap(
          track: const [_origin],
          currentPosition: _origin,
          headingUp: prefs.mapHeadingUp,
          onHeadingUpChanged: prefs.setMapHeadingUp,
          controlStack: true,
        ),
      )));
      await tester.pump();
      await tester.pump(Duration.zero);

      await tester.tap(find.byKey(const ValueKey('heading-up-toggle')));
      await pumpUntil(tester, () => !prefs.mapHeadingUp,
          describe: 'the toggle to turn heading-up off');
      await tester.pump();
      expect(tester.widget<LiveRunMap>(find.byType(LiveRunMap)).headingUp,
          isFalse);

      Preferences? reloaded;
      await tester.runAsync(() async {
        reloaded = Preferences();
        await reloaded!.init();
      });
      expect(reloaded!.mapHeadingUp, isFalse);
    });
  });
  // The recording map with its stats panel up: the dot belongs half way down
  // the 380 px the panel leaves, whatever way the map faces.
  group('LiveRunMap holds the runner above the stats panel', () {
    const seat = Offset(200, 190);

    Widget map({
      required Waypoint position,
      bool headingUp = true,
      double bottomPadding = 420,
      ValueChanged<bool>? onHeadingUpChanged,
    }) =>
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: LiveRunMap(
              track: const [_origin],
              currentPosition: position,
              headingUp: headingUp,
              onHeadingUpChanged: onHeadingUpChanged ?? (_) {},
              bottomPadding: bottomPadding,
              controlStack: true,
            ),
          ),
        );

    void phone(WidgetTester tester) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);
    }

    Offset dot(WidgetTester tester) => tester.getCenter(find.descendant(
          of: find.byKey(const ValueKey('current-position-marker')),
          matching: find.byType(AnimatedBuilder),
        ));

    void expectSeated(WidgetTester tester, String when) =>
        expect((dot(tester) - seat).distance, lessThan(1.5),
            reason: 'the dot is at ${dot(tester)} $when');

    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1000));
    }

    Future<void> runTo(WidgetTester tester, Waypoint position,
        {bool headingUp = true}) async {
      await tester.pumpWidget(map(position: position, headingUp: headingUp));
      await settle(tester);
    }

    /// The map on its first fix, rebuilt once as the recording screen does
    /// every second: the first rebuild snaps, and only later ones glide.
    Future<void> open(WidgetTester tester, Waypoint position,
        {bool headingUp = true}) async {
      await runTo(tester, position, headingUp: headingUp);
      await runTo(tester, position, headingUp: headingUp);
    }

    /// Pumps [position] and checks the dot on every frame of the glide to it.
    Future<void> glideTo(WidgetTester tester, Waypoint position,
        String when) async {
      await tester.pumpWidget(map(position: position));
      for (var ms = 0; ms <= 960; ms += 48) {
        await tester.pump(const Duration(milliseconds: 48));
        expectSeated(tester, '$when, $ms ms in');
      }
    }

    testWidgets('from the first frame after the map opens', (tester) async {
      phone(tester);
      await tester.pumpWidget(map(position: _origin));
      await tester.pump();
      await tester.pump();
      expectSeated(tester, 'before a second fix');
    });

    testWidgets('a map opened on a fix that has a course faces it at once',
        (tester) async {
      phone(tester);
      await tester.pumpWidget(map(
          position: const Waypoint(
              lat: 51.5, lng: -0.1, speedMps: 3, bearingDeg: 90)));
      await tester.pump();
      await tester.pump();
      expect(_rotation(tester), closeTo(270, 1));
      expectSeated(tester, 'facing east');
    });

    testWidgets('on the first heading', (tester) async {
      phone(tester);
      await open(tester, _origin);
      await tester.pumpWidget(map(position: _east(30)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(_rotation(tester), closeTo(315, 5), reason: 'half way round');
      expectSeated(tester, 'half way round');
      await tester.pump(const Duration(milliseconds: 600));
      expect(_rotation(tester), closeTo(270, 1));
      expectSeated(tester, 'facing the first heading');
      await glideTo(tester, _east(60), 'running on');
    });

    testWidgets('when heading-up is turned on and off', (tester) async {
      phone(tester);
      await open(tester, _origin, headingUp: false);
      await runTo(tester, _east(30), headingUp: false);
      expectSeated(tester, 'north-up');

      await tester.pumpWidget(map(position: _east(30)));
      await tester.pump();
      expect(_rotation(tester), closeTo(270, 1));
      expectSeated(tester, 'on the frame heading-up went on');

      await tester.pumpWidget(map(position: _east(30), headingUp: false));
      await tester.pump();
      expect(_rotation(tester), 0);
      expectSeated(tester, 'on the frame heading-up went off');
    });

    testWidgets('a toggle part way through a glide lands on the heading and '
        'stays there', (tester) async {
      phone(tester);
      await open(tester, _origin, headingUp: false);
      await tester.pumpWidget(map(position: _east(30), headingUp: false));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpWidget(map(position: _east(30)));
      for (var ms = 0; ms <= 700; ms += 50) {
        await tester.pump(const Duration(milliseconds: 50));
        expect(_rotation(tester), closeTo(270, 1), reason: '$ms ms in');
        expectSeated(tester, 'after a toggle in the glide, $ms ms in');
      }
    });

    testWidgets('through a 180 degree turn', (tester) async {
      phone(tester);
      Waypoint at(double metres, double course) => Waypoint(
          lat: 51.5, lng: _east(metres).lng, speedMps: 3, bearingDeg: course);
      await open(tester, at(0, 90));
      await runTo(tester, at(30, 90));
      expect(_rotation(tester), closeTo(270, 1));
      for (var i = 1; i <= 10; i++) {
        await glideTo(tester, at(30.0 - i * 3, 270), 'turning back, fix $i');
      }
      expect(_rotation(tester), closeTo(90, 6));
    });

    testWidgets('when the stats panel changes height', (tester) async {
      phone(tester);
      await open(tester, _origin);
      await runTo(tester, _east(30));
      await tester.pumpWidget(map(position: _east(30), bottomPadding: 100));
      await tester.pump();
      expect((dot(tester) - const Offset(200, 350)).distance, lessThan(1.5),
          reason: 'the dot is at ${dot(tester)} with the panel collapsed');
    });

    testWidgets('a turn and a move are the only two camera events of a frame',
        (tester) async {
      phone(tester);
      await open(tester, _origin);
      final events = <MapEvent>[];
      final sub = tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!
          .mapEventStream
          .listen(events.add);
      addTearDown(sub.cancel);
      await tester.pumpWidget(map(position: _east(30)));
      await tester.pump(const Duration(milliseconds: 1));
      events.clear();
      await tester.pump(const Duration(milliseconds: 100));
      expect(events.whereType<MapEventMove>(), hasLength(1));
      expect(events.whereType<MapEventRotate>(), hasLength(1));
      expect(events, hasLength(2));
    });

    group('after the runner drags the map', () {
      const recentreKey = ValueKey('live-run-map-recentre');
      const toggleKey = ValueKey('heading-up-toggle');

      /// The recording screen's wiring: the toggle flips what the map is given.
      Future<ValueNotifier<({Waypoint at, bool up})>> pumpWired(
          WidgetTester tester) async {
        phone(tester);
        final state =
            ValueNotifier<({Waypoint at, bool up})>((at: _origin, up: true));
        addTearDown(state.dispose);
        await tester.pumpWidget(ValueListenableBuilder(
          valueListenable: state,
          builder: (context, now, _) => map(
            position: now.at,
            headingUp: now.up,
            onHeadingUpChanged: (v) => state.value = (at: now.at, up: v),
          ),
        ));
        await settle(tester);
        state.value = (at: _east(30), up: true);
        await settle(tester);
        expectSeated(tester, 'before the drag');
        return state;
      }

      Future<void> drag(WidgetTester tester) async {
        await tester.dragFrom(const Offset(120, 250), const Offset(60, -90));
        await settle(tester);
        expect((dot(tester) - seat).distance, greaterThan(40),
            reason: 'the drag took the map off the runner');
      }

      for (final from in [true, false]) {
        testWidgets('a tap that turns heading-up ${from ? 'off' : 'on'} goes '
            'back to the runner and follows again', (tester) async {
          final state = await pumpWired(tester);
          state.value = (at: _east(30), up: from);
          await settle(tester);
          await drag(tester);

          await tester.tap(find.byKey(toggleKey));
          await tester.pump();
          expect(state.value.up, !from);
          expect(_rotation(tester), closeTo(from ? 0 : 270, 1));
          expectSeated(tester, 'on the frame after the tap');

          state.value = (at: _east(90), up: !from);
          await settle(tester);
          expectSeated(tester, '60 m further on');
        });
      }

      testWidgets('Re-centre says the follow has stopped, in its icon, its '
          'fill and its semantics, until it is tapped', (tester) async {
        await pumpWired(tester);
        final button = find.byKey(recentreKey);
        Color? fill() => tester
            .widget<IconButton>(
                find.descendant(of: button, matching: find.byType(IconButton)))
            .style!
            .backgroundColor!
            .resolve({});
        final scheme = Theme.of(tester.element(button)).colorScheme;
        Finder icon(IconData i) =>
            find.descendant(of: button, matching: find.byIcon(i));

        expect(icon(Icons.my_location), findsOneWidget);
        expect(fill(), scheme.surface);
        expect(
            tester.getSemantics(button),
            matchesSemantics(
              label: 'Re-centre on my location',
              isButton: true,
              hasTapAction: true,
            ));

        await drag(tester);
        expect(icon(Icons.location_searching), findsOneWidget);
        expect(fill(), scheme.primaryContainer);
        expect(
            tester.getSemantics(button),
            matchesSemantics(
              label: 'Re-centre on my location',
              value: 'The map has stopped following',
              isButton: true,
              hasTapAction: true,
            ));

        await tester.tap(button);
        await tester.pump();
        expectSeated(tester, 'after Re-centre');
        expect(icon(Icons.my_location), findsOneWidget);
        expect(fill(), scheme.surface);
      });

      testWidgets('a fix while the follow is stopped leaves the map where the '
          'reader put it', (tester) async {
        final state = await pumpWired(tester);
        await drag(tester);
        final camera = MapCamera.of(tester
            .element(find.byKey(const ValueKey('current-position-marker'))));
        state.value = (at: _east(60), up: true);
        await settle(tester);
        final now = MapCamera.of(tester
            .element(find.byKey(const ValueKey('current-position-marker'))));
        expect(now.center, camera.center);
        expect(now.rotation, camera.rotation);
      });
    });
  });
}
