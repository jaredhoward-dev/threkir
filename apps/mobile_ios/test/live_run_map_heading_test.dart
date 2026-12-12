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

    testWidgets('a zoom button stops the follow, and Re-centre resumes it '
        'facing the heading', (tester) async {
      await _pumpMap(tester, position: _origin, onHeadingUpChanged: (_) {});
      await _pumpMap(tester, position: _east(30), onHeadingUpChanged: (_) {});
      expect(_rotation(tester), closeTo(270, 1));

      await tester.tap(find.byKey(const ValueKey('live-run-map-zoom-out')));
      await tester.pump();
      final camera = MapCamera.of(tester
          .element(find.byKey(const ValueKey('current-position-marker'))));
      final zoomed = camera.zoom;
      final centre = camera.center;
      await _pumpMap(tester, position: _east(60), onHeadingUpChanged: (_) {});
      final after = MapCamera.of(tester
          .element(find.byKey(const ValueKey('current-position-marker'))));
      expect(after.zoom, zoomed, reason: 'the next fix keeps the zoom');
      expect(after.center, centre, reason: 'and does not move the camera');

      await tester.tap(find.byKey(const ValueKey('live-run-map-recentre')));
      await tester.pump(const Duration(milliseconds: 1000));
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
}
