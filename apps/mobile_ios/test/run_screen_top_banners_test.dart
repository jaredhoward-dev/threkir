import 'package:core_models/core_models.dart'
    show DistanceUnit, RouteProgress, RouteState, WayBack;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_recorder/run_recorder.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/run_screen.dart';
import '../lib/widgets/next_turn_pill.dart';
import '../lib/widgets/safety_nudge_banner.dart';
import '../lib/widgets/workout_execution_band.dart';
import 'worst_case_layout.dart';

Future<void> _pump(
  WidgetTester tester, {
  String? offCourseMessage,
  Widget? offRoute,
  bool permissionLost = false,
  bool gpsLost = false,
  bool weakGps = false,
  bool approximateLocation = false,
  VoidCallback? onTurnOnPreciseLocation,
  bool safetyNudgeVisible = false,
}) {
  return tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RunRouteWarnings(offCourseMessage: offCourseMessage),
              ?offRoute,
              RunTopBanners(
                permissionLost: permissionLost,
                gpsLost: gpsLost,
                weakGps: weakGps,
                approximateLocation: approximateLocation,
                onTurnOnPreciseLocation: onTurnOnPreciseLocation,
                safetyNudgeVisible: safetyNudgeVisible,
                onSafetyNudgeShare: () {},
                onSafetyNudgeDismiss: () {},
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Rect _cardOf(WidgetTester tester, String text) => tester.getRect(
    find.ancestor(of: find.text(text), matching: find.byType(Card)).first);

const _offRouteKey = ValueKey('next-turn-pill-off-route');

/// Off a followed route: the way back, the only warning of it on the map.
Widget _wayBack({double offRouteM = 120, double? turnDeg = 180}) =>
    NextTurnPill(
      turn: null,
      progress: RouteProgress(
        joined: true,
        offRouteM: offRouteM,
        state: RouteState.offRoute,
        back: WayBack(
          alongM: 300,
          remainingM: 1200,
          bearingDeg: 0,
          turnDeg: turnDeg,
        ),
      ),
      unit: DistanceUnit.km,
    );
const _gpsLost = 'GPS signal lost — move to open sky';

void main() {
  // Issue #1374: the banners are ListCards. Each status state, with the
  // off-route banner and the nudge stacked on it, fits at the worst case.
  for (final (name, permissionLost, gpsLost, weakGps, approximate) in [
    ('permission', true, false, false, false),
    ('gps lost', false, true, false, false),
    ('weak gps', false, false, true, false),
    ('approximate', false, false, true, true),
  ]) {
    worstCaseTestWidgets('Run top banners ($name)', (tester, locale) async {
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: AlignmentDirectional.topStart,
                    child: _wayBack(turnDeg: -90),
                  ),
                  RunTopBanners(
                    permissionLost: permissionLost,
                    gpsLost: gpsLost,
                    weakGps: weakGps,
                    approximateLocation: approximate,
                    onTurnOnPreciseLocation: () {},
                    safetyNudgeVisible: true,
                    onSafetyNudgeShare: () {},
                    onSafetyNudgeDismiss: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
    });
  }

  // The top chip with its start-box hint wraps beside the live-share
  // indicator rather than running off a 320 dp phone at 2x.
  worstCaseTestWidgets('Run top chip with the start-box hint',
      (tester, locale) async {
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Scaffold(
        body: Builder(builder: (context) {
          final l10n = AppLocalizations.of(context);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(width: 48, height: 48),
              Expanded(
                child: Align(
                  alignment: Alignment.topRight,
                  child: RunTopChip(
                    label: l10n.runCourseToStart('5.99 mi'),
                    hint: l10n.runCourseTimingHint,
                  ),
                ),
              ),
            ],
          );
        }),
      ),
    ));
    await tester.pump();
    final chip = tester.getRect(find.byKey(const ValueKey('run-top-chip')));
    expect(chip.right, lessThanOrEqualTo(kWorstCasePhone.width));
    expect(find.byKey(const ValueKey('run-top-chip-hint')), findsOneWidget);
  });

  // #1446: a timed park course's off-course warning is one plain sentence
  // naming the fix, with an icon so it never rests on colour alone.
  testWidgets('the off-course warning names the checkpoint to head back to',
      (tester) async {
    const message = "You're off the course. Head back to checkpoint 3.";
    await _pump(tester, offCourseMessage: message);
    expect(find.text(message), findsOneWidget);
    expect(find.byKey(const ValueKey('course-off-course')), findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('course-off-course')),
            matching: find.byIcon(Icons.wrong_location)),
        findsOneWidget);
    expect(find.byKey(_offRouteKey), findsNothing);
  });

  testWidgets('no off-course sentence, no warning', (tester) async {
    await _pump(tester);
    expect(find.byKey(const ValueKey('course-off-course')), findsNothing);
  });

  worstCaseTestWidgets('Run top banners (off course)', (tester, locale) async {
    final l10n = lookupAppLocalizations(locale);
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RunRouteWarnings(
                  offCourseMessage: l10n.runCourseOffCourseCheckpoint(12),
                ),
                RunTopBanners(
                  permissionLost: false,
                  gpsLost: true,
                  weakGps: false,
                  safetyNudgeVisible: false,
                  onSafetyNudgeShare: () {},
                  onSafetyNudgeDismiss: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
  });

  // The real host: the band hangs from the top of the run screen's Stack and
  // must stop above the stats overlay. At 2x in de / es / fr the nudge alone
  // is taller than that space; the band scrolls, so its Share button is
  // still reachable rather than drawn off the bottom of the screen.
  worstCaseTestWidgets('Run top band over the stats overlay',
      (tester, locale) async {
    const clearance = 300.0;
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Scaffold(
        body: Stack(
          children: [
            RunTopOverlay(
              bottomClearance: clearance,
              nextTurn: _wayBack(),
              badges: const SizedBox(key: _badgeKey, height: 40),
              banners: RunTopBanners(
                permissionLost: false,
                gpsLost: true,
                weakGps: false,
                safetyNudgeVisible: true,
                onSafetyNudgeShare: () {},
                onSafetyNudgeDismiss: () {},
              ),
            ),
          ],
        ),
      ),
    ));
    await tester.pump();
    final stack = tester.getRect(find.byType(Stack).first);
    final band = tester.getRect(find.descendant(
        of: find.byType(RunTopOverlay),
        matching: find.byKey(const ValueKey('run-top-overlay'))));
    expect(band.bottom, lessThanOrEqualTo(stack.bottom - clearance + 0.5));
    final share = find.text(l10nFor(locale).runSafetyNudgeShareAction);
    await tester.ensureVisible(share);
    await tester.pump();
    expect(share.hitTestable(), findsOneWidget);
    expect(tester.getRect(share).bottom,
        lessThanOrEqualTo(stack.bottom - clearance + 0.5));
  });

  testWidgets('off-route + GPS-lost render together without overlapping '
      '(issue #666 V10)', (tester) async {
    await _pump(tester, offRoute: _wayBack(), gpsLost: true);
    expect(find.byKey(_offRouteKey), findsOneWidget);
    expect(find.text(_gpsLost), findsOneWidget);
    final offRoute = tester.getRect(find.byKey(_offRouteKey));
    final gps = _cardOf(tester, _gpsLost);
    expect(offRoute.overlaps(gps), isFalse);
    expect(offRoute.bottom, lessThanOrEqualTo(gps.top));
  });

  testWidgets('all three layers stack vertically: off-route, status, nudge',
      (tester) async {
    await _pump(tester,
        offRoute: _wayBack(), gpsLost: true, safetyNudgeVisible: true);
    final offRoute = tester.getRect(find.byKey(_offRouteKey));
    final gps = _cardOf(tester, _gpsLost);
    final nudge = tester.getRect(find.byType(SafetyNudgeBanner));
    expect(offRoute.overlaps(gps), isFalse);
    expect(offRoute.overlaps(nudge), isFalse);
    expect(gps.overlaps(nudge), isFalse);
    expect(offRoute.bottom, lessThanOrEqualTo(gps.top));
    expect(gps.bottom, lessThanOrEqualTo(nudge.top));
  });

  testWidgets('a weak-GPS stall under an approximate grant names the grant',
      (tester) async {
    await _pump(tester, weakGps: true, approximateLocation: true);
    expect(find.text('Approximate location — distance paused'),
        findsOneWidget);
    expect(find.text('Weak GPS — distance paused'), findsNothing);

    await _pump(tester, weakGps: true);
    expect(find.text('Weak GPS — distance paused'), findsOneWidget);
    expect(find.text('Approximate location — distance paused'), findsNothing);
  });

  testWidgets('an approximate grant shows its strip with no fix rejected yet',
      (tester) async {
    // The grant may deliver no fix at all, so the strip cannot wait for the
    // accuracy gate to reject one.
    await _pump(tester, approximateLocation: true);
    expect(find.text('Approximate location — distance paused'),
        findsOneWidget);
    expect(find.byType(Card), findsOneWidget);
  });

  testWidgets('the approximate strip offers the precise-location settings',
      (tester) async {
    var opened = 0;
    await _pump(tester,
        approximateLocation: true, onTurnOnPreciseLocation: () => opened++);
    await tester.tap(find.text('Turn on precise location'));
    await tester.pump();
    expect(opened, 1);

    await _pump(tester, approximateLocation: true);
    expect(find.text('Turn on precise location'), findsNothing,
        reason: 'no opener, no dead button');
  });

  testWidgets('GPS lost still outranks the approximate strip', (tester) async {
    await _pump(tester, gpsLost: true, approximateLocation: true);
    expect(find.text(_gpsLost), findsOneWidget);
    expect(find.text('Approximate location — distance paused'), findsNothing);
  });

  testWidgets('status banners stay mutually exclusive: permission wins',
      (tester) async {
    await _pump(tester,
        permissionLost: true, gpsLost: true, weakGps: true);
    expect(find.text('Location permission revoked'), findsOneWidget);
    expect(find.text(_gpsLost), findsNothing);
    expect(find.text('Weak GPS — distance paused'), findsNothing);
  });

  testWidgets('weak GPS shows alone when nothing outranks it',
      (tester) async {
    await _pump(tester, weakGps: true);
    expect(find.text('Weak GPS — distance paused'), findsOneWidget);
    expect(find.byType(Card), findsOneWidget);
  });

  testWidgets('renders nothing when no banner is active', (tester) async {
    await _pump(tester);
    expect(find.byType(Card), findsNothing);
    expect(find.byType(SafetyNudgeBanner), findsNothing);
  });

  group('RunTopOverlay — the armed-workout case (issue #666 A3)', () {
    testWidgets('the way back is first, beside the badges, then the workout '
        'band and the status banners (issue #1636 § 9)',
        (tester) async {
      await _pumpOverlay(tester,
          armed: true, nextTurn: _wayBack(), gpsLost: true);

      final band = tester.getRect(find.byType(WorkoutExecutionBand));
      final badge = tester.getRect(find.byKey(_badgeKey));
      final offRoute = tester.getRect(find.byKey(_offRouteKey));
      final gps = _cardOf(tester, _gpsLost);

      // Under the band, a tall band at large text pushed the warning and
      // "to go" out of sight on a small phone.
      expect(offRoute.top, RunTopOverlay.topInset);
      expect(badge.top, offRoute.top);
      expect(badge.left, greaterThanOrEqualTo(offRoute.right));
      expect(offRoute.bottom, lessThanOrEqualTo(band.top));
      expect(badge.bottom, lessThanOrEqualTo(band.top));
      expect(band.bottom, lessThanOrEqualTo(gps.top));
    });

    testWidgets('no workout armed and no warning leaves the badges at the '
        'column top', (tester) async {
      await _pumpOverlay(tester, armed: false);
      expect(find.byType(WorkoutExecutionBand), findsNothing);
      final badge = tester.getRect(find.byKey(_badgeKey));
      expect(badge.top, RunTopOverlay.topInset);
    });

    testWidgets('the next-turn slot is the start of the badge row and the '
        'notice slot is a row of its own under it', (tester) async {
      const turnKey = ValueKey<String>('turn');
      await _pumpOverlay(
        tester,
        armed: true,
        gpsLost: true,
        nextTurn: const SizedBox(key: turnKey, width: 96, height: 44),
        notice: const RunNoticePill(message: '1.00 km · 5:30 /km'),
      );
      final band = tester.getRect(find.byType(WorkoutExecutionBand));
      final turn = tester.getRect(find.byKey(turnKey));
      final badge = tester.getRect(find.byKey(_badgeKey));
      final notice = tester.getRect(find.byKey(const ValueKey('run-notice')));
      final gps = _cardOf(tester, _gpsLost);
      expect(turn.top, RunTopOverlay.topInset);
      expect(turn.left, 12);
      expect(badge.left, turn.right);
      expect(badge.top, turn.top);
      expect(notice.top, greaterThanOrEqualTo(turn.bottom));
      expect(notice.bottom, lessThanOrEqualTo(band.top));
      expect(band.bottom, lessThanOrEqualTo(gps.top));
    });

    testWidgets('the way back stays where it is while the rest of the column '
        'scrolls under it', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pumpOverlay(tester,
          armed: true,
          nextTurn: _wayBack(),
          gpsLost: true,
          bottomClearance: 400);
      final pill = find.byKey(_offRouteKey);
      final before = tester.getRect(pill);
      final gps = tester.getRect(find.text(_gpsLost)).top;
      await tester.drag(find.byKey(const ValueKey('run-top-overlay')),
          const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text(_gpsLost)).top, lessThan(gps),
          reason: 'the column did scroll');
      expect(tester.getRect(pill), before);
      expect(pill.hitTestable(), findsOneWidget);
    });

    testWidgets('the column clears a status-bar inset taller than the default',
        (tester) async {
      const tall = RunTopOverlay.topInset + 20;
      await _pumpOverlay(tester, armed: true, topPadding: tall);
      expect(tester.getRect(find.byKey(_badgeKey)).top, tall);
    });
  });
}

const _badgeKey = ValueKey<String>('badges');

WorkoutBandState _bandState() => WorkoutBandState(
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
    );

Future<void> _pumpOverlay(
  WidgetTester tester, {
  required bool armed,
  bool gpsLost = false,
  double topPadding = 0,
  double bottomClearance = 0,
  Widget? nextTurn,
  Widget? notice,
}) {
  final notifier = ValueNotifier<WorkoutBandState>(_bandState());
  addTearDown(notifier.dispose);
  return tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(padding: EdgeInsets.only(top: topPadding)),
        child: Scaffold(
          body: Stack(
            children: [
              RunTopOverlay(
                bottomClearance: bottomClearance,
                workoutBand: armed
                    ? WorkoutExecutionBand(
                        state: notifier,
                        onSkip: () {},
                        onRewind: () {},
                        onAbandon: () {},
                      )
                    : null,
                warnings: const RunRouteWarnings(),
                nextTurn: nextTurn,
                notice: notice,
                badges: const SizedBox(key: _badgeKey, height: 40),
                banners: RunTopBanners(
                  permissionLost: false,
                  gpsLost: gpsLost,
                  weakGps: false,
                  safetyNudgeVisible: false,
                  onSafetyNudgeShare: () {},
                  onSafetyNudgeDismiss: () {},
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
