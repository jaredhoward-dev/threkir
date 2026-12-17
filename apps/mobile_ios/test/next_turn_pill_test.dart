// ignore_for_file: avoid_relative_lib_imports
import 'dart:math' as math;

import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_recorder/run_recorder.dart';
import 'package:ui_kit/ui_kit.dart' show AppSemanticColors, AppTheme;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/run_screen.dart';
import '../lib/turn_cues.dart';
import '../lib/turn_guide.dart';
import '../lib/widgets/next_turn_pill.dart';
import '../lib/widgets/run_side_panel.dart';
import '../lib/widgets/workout_execution_band.dart';
import 'worst_case_layout.dart';

const _pill = ValueKey('next-turn-pill');
const _offPill = ValueKey('next-turn-pill-off-route');

UpcomingTurn _turn(
  double distanceM, {
  TurnDirection direction = TurnDirection.left,
  TurnDirection? then,
  bool returning = false,
}) =>
    UpcomingTurn(
      positionM: 400,
      direction: direction,
      distanceM: distanceM,
      then: then,
      thenDistanceM: then == null ? null : 20,
      returning: returning,
      lap: 1,
    );

const _following = RouteProgress(
  joined: true,
  offRouteM: 3,
  alongM: 200,
  remainingM: 700,
  direction: RouteDirection.forward,
  state: RouteState.following,
);

RouteProgress _off(double metres, {double? turnDeg}) => RouteProgress(
      joined: true,
      offRouteM: metres,
      alongM: 400,
      remainingM: 700,
      direction: RouteDirection.forward,
      held: true,
      state: RouteState.offRoute,
      back: WayBack(
          alongM: 400, remainingM: 700, bearingDeg: 0, turnDeg: turnDeg),
    );

Future<void> _pump(
  WidgetTester tester, {
  UpcomingTurn? turn,
  RouteProgress? progress = _following,
  DistanceUnit unit = DistanceUnit.mi,
  bool quietOffRoute = false,
}) =>
    tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Center(
          child: NextTurnPill(
            turn: turn,
            progress: progress,
            unit: unit,
            quietOffRoute: quietOffRoute,
          ),
        ),
      ),
    ));

Color _fill(WidgetTester tester, Key key) => (tester
        .widget<Container>(find.descendant(
            of: find.byKey(key), matching: find.byType(Container)).first)
        .decoration! as ShapeDecoration)
    .color!;

void main() {
  group('the next turn', () {
    testWidgets('is its arrow and the distance, counting down', (tester) async {
      await _pump(tester, turn: _turn(110));
      expect(find.byIcon(Icons.turn_left), findsOneWidget);
      expect(find.text('120 yd'), findsOneWidget);
      expect(find.byKey(const ValueKey('next-turn-then')), findsNothing);
      expect(_fill(tester, _pill), AppTheme.light.colorScheme.secondary);

      await _pump(tester, turn: _turn(46));
      expect(find.text('50 yd'), findsOneWidget);
      await _pump(tester, turn: _turn(2));
      expect(find.text('10 yd'), findsOneWidget);
    });

    for (final (direction, icon) in [
      (TurnDirection.left, Icons.turn_left),
      (TurnDirection.right, Icons.turn_right),
      (TurnDirection.slightLeft, Icons.turn_slight_left),
      (TurnDirection.slightRight, Icons.turn_slight_right),
      (TurnDirection.uturn, Icons.u_turn_left),
    ]) {
      testWidgets('${direction.name} has an arrow of its own', (tester) async {
        await _pump(tester, turn: _turn(110, direction: direction));
        expect(
            tester
                .widget<Icon>(find.byKey(const ValueKey('next-turn-arrow')))
                .icon,
            icon);
      });
    }

    testWidgets('carries a smaller second arrow when another is close behind',
        (tester) async {
      await _pump(tester, turn: _turn(110, then: TurnDirection.right));
      final first = find.byIcon(Icons.turn_left);
      final second = find.byKey(const ValueKey('next-turn-then'));
      expect(tester.widget<Icon>(second).icon, Icons.turn_right);
      expect(tester.getSize(second).width, lessThan(tester.getSize(first).width));
      expect(tester.getRect(second).left,
          greaterThan(tester.getRect(find.text('120 yd')).right));
    });

    testWidgets('is in words for a screen reader and announces nothing',
        (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, turn: _turn(110, then: TurnDirection.right));
      final node = tester.getSemantics(find.byKey(_pill));
      expect(node.label, 'In 120 yards, turn left, then right');
      expect(node.flagsCollection.isLiveRegion, isFalse,
          reason: 'the voice cue already says it');
      await _pump(tester, turn: _turn(10));
      expect(tester.getSemantics(find.byKey(_pill)).label, 'Turn left');
      handle.dispose();
    });

    testWidgets('nothing without a turn, a route, or before joining it',
        (tester) async {
      await _pump(tester);
      expect(find.byKey(_pill), findsNothing);
      await _pump(tester, turn: _turn(110), progress: null);
      expect(find.byKey(_pill), findsNothing);
      await _pump(tester,
          turn: _turn(110),
          progress: const RouteProgress(joined: false, offRouteM: 90));
      expect(find.byKey(_pill), findsNothing);
    });

    test('the distance is the tens the voice says, a mile or kilometre and '
        'over as the app writes it', () {
      expect(turnPillDistance(137, DistanceUnit.km), '140 m');
      expect(turnPillDistance(3, DistanceUnit.km), '10 m');
      expect(turnPillDistance(1240, DistanceUnit.km), '1.24 km');
      expect(turnPillDistance(128, DistanceUnit.mi), '140 yd');
      expect(turnPillDistance(2000, DistanceUnit.mi), '1.24 mi');
    });
  });

  group('off the route', () {
    testWidgets('is the way back in the warning colour', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, progress: _off(323, turnDeg: -135));
      expect(find.byKey(_pill), findsNothing);
      expect(find.text('353 yd back'), findsOneWidget);
      expect(_fill(tester, _offPill), AppSemanticColors.light.danger);
      final arrow = tester
          .widget<Transform>(find.byKey(const ValueKey('next-turn-way-back')));
      expect(arrow.transform.getRotation().entry(1, 0),
          closeTo(math.sin(-135 * math.pi / 180), 1e-9));
      expect(tester.getSemantics(find.byKey(_offPill)).label,
          'Off route. The route is 350 yards behind you.');
      handle.dispose();
    });

    testWidgets('before the runner has moved it has no direction to point in',
        (tester) async {
      await _pump(tester, progress: _off(60));
      expect(find.byKey(const ValueKey('next-turn-way-back')), findsNothing);
      expect(find.byIcon(Icons.wrong_location), findsOneWidget);
    });

    testWidgets('coming back to a missed turn, that turn is the second arrow',
        (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester,
          progress: _off(55, turnDeg: 0),
          turn: _turn(55, direction: TurnDirection.right, returning: true));
      expect(
          tester
              .widget<Icon>(find.byKey(const ValueKey('next-turn-then')))
              .icon,
          Icons.turn_right);
      expect(tester.getSemantics(find.byKey(_offPill)).label,
          'Off route. The route is 60 yards ahead. In 60 yards, turn right');
      handle.dispose();
    });

    testWidgets('stands down while a park course is timed', (tester) async {
      await _pump(tester, progress: _off(60, turnDeg: 0), quietOffRoute: true);
      expect(find.byKey(_offPill), findsNothing);
    });
  });

  // Every visible thing the top of the map can hold at once.
  Widget band(BuildContext context, BoxConstraints screen,
      {required RouteProgress progress, UpcomingTurn? turn}) {
    final l10n = AppLocalizations.of(context);
    final side = runSidePanelWidth(screen);
    return Stack(children: [
      RunTopOverlay(
        bottomClearance: side > 0 ? 64 : 300,
        endInset: side,
        workoutBand: WorkoutExecutionBand(
          state: ValueNotifier(WorkoutBandState(
            step: WorkoutStep(
              kind: WorkoutStepKind.rep,
              targetDistanceMetres: 400,
              targetPaceSecPerKm: 240,
              label: 'Rep 3/6',
              repIndex: 3,
              repTotal: 6,
            ),
            totalSteps: 14,
            currentIndex: 4,
            progress: 0.25,
            remainingMetres: 300,
            actualPaceSecPerKm: 235,
            adherence: PaceAdherence.ahead,
            complete: false,
            abandoned: false,
          )),
          onSkip: () {},
          onRewind: () {},
          onAbandon: () {},
        ),
        nextTurn: NextTurnPill(
            turn: turn, progress: progress, unit: DistanceUnit.mi),
        badges: Align(
          alignment: Alignment.topRight,
          child: RunTopChip(label: l10n.runRouteRemaining('0.43 mi')),
        ),
        notice: RunNoticePill(message: l10n.ttsRouteComplete),
        banners: RunTopBanners(
          permissionLost: false,
          gpsLost: true,
          weakGps: false,
          safetyNudgeVisible: false,
          onSafetyNudgeShare: () {},
          onSafetyNudgeDismiss: () {},
        ),
      ),
    ]);
  }

  for (final (shape, size) in const [
    ('portrait', kWorstCasePhone),
    ('landscape', Size(592, 280)),
  ]) {
    for (final (name, key, progress, turn) in [
      ('the next turn and the one after', _pill, _following,
          _turn(110, then: TurnDirection.right)),
      ('off the route', _offPill, _off(323, turnDeg: -135), null),
    ]) {
      worstCaseTestWidgets('$name over a $shape map', (tester, locale) async {
        tester.view.physicalSize = size;
        await tester.pumpWidget(worstCaseApp(
          locale: locale,
          home: Scaffold(
            body: LayoutBuilder(
              builder: (context, screen) =>
                  band(context, screen, progress: progress, turn: turn),
            ),
          ),
        ));
        await tester.pump();
        final pill = tester.getRect(find.byKey(key));
        final chip = tester.getRect(find.byKey(const ValueKey('run-top-chip')));
        final workout = tester.getRect(find.byType(WorkoutExecutionBand));
        final notice = tester.getRect(find.byKey(const ValueKey('run-notice')));
        final right = size.width - (shape == 'landscape' ? 320 : 0);
        expect(pill.left, 12);
        expect(pill.right, lessThanOrEqualTo(right - 12));
        expect(chip.right, lessThanOrEqualTo(right - 12));
        expect(pill.overlaps(chip), isFalse, reason: 'pill $pill chip $chip');
        expect(math.max(pill.bottom, chip.bottom),
            lessThanOrEqualTo(notice.top));
        expect(notice.bottom, lessThanOrEqualTo(workout.top));
        // Whole, with nothing scrolled: off the route it is the only warning
        // on the map.
        final column =
            tester.getRect(find.byKey(const ValueKey('run-top-overlay')));
        expect(pill.top, greaterThanOrEqualTo(column.top));
        expect(pill.bottom, lessThanOrEqualTo(column.bottom + 0.5));
        expect(find.byKey(key).hitTestable(), findsOneWidget);
      });
    }
  }

  testWidgets('at 1x on a phone the pill and the chip share a row',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: LayoutBuilder(
          builder: (context, screen) => band(context, screen,
              progress: _following,
              turn: _turn(110, then: TurnDirection.right)),
        ),
      ),
    ));
    await tester.pump();
    final pill = tester.getRect(find.byKey(_pill));
    final chip = tester.getRect(find.byKey(const ValueKey('run-top-chip')));
    expect(chip.left, greaterThanOrEqualTo(pill.right));
    expect(chip.top, lessThan(pill.bottom));
  });
}
