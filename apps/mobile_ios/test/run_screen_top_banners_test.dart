import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_recorder/run_recorder.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/run_screen.dart';
import '../lib/widgets/safety_nudge_banner.dart';
import '../lib/widgets/workout_execution_band.dart';
import 'worst_case_layout.dart';

Future<void> _pump(
  WidgetTester tester, {
  String? offCourseMessage,
  String? offRouteDistance,
  double? offRouteTurnDeg,
  String? offRouteLabel,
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
              RunRouteWarnings(
                offCourseMessage: offCourseMessage,
                offRouteDistance: offRouteDistance,
                offRouteTurnDeg: offRouteTurnDeg,
                offRouteLabel: offRouteLabel,
              ),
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

const _offRoute = 'Off route — 120 m away';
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
                  const RunRouteWarnings(
                    offRouteDistance: '120 m',
                    offRouteTurnDeg: -90,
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
    expect(find.text(_offRoute), findsNothing);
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
              warnings: const RunRouteWarnings(offRouteDistance: '120 m'),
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
        matching: find.byType(SingleChildScrollView)));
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
    await _pump(tester, offRouteDistance: '120 m', gpsLost: true);
    expect(find.text(_offRoute), findsOneWidget);
    expect(find.text(_gpsLost), findsOneWidget);
    final offRoute = _cardOf(tester, _offRoute);
    final gps = _cardOf(tester, _gpsLost);
    expect(offRoute.overlaps(gps), isFalse);
    expect(offRoute.bottom, lessThanOrEqualTo(gps.top));
  });

  testWidgets('all three layers stack vertically: off-route, status, nudge',
      (tester) async {
    await _pump(tester,
        offRouteDistance: '120 m', gpsLost: true, safetyNudgeVisible: true);
    final offRoute = _cardOf(tester, _offRoute);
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
    testWidgets('the off-route warning sits above the workout band, which '
        'stacks above the badges and the status banners (issue #1636 § 9)',
        (tester) async {
      await _pumpOverlay(tester, armed: true, offRouteDistance: '120 m',
          gpsLost: true);

      final band = tester.getRect(find.byType(WorkoutExecutionBand));
      final badge = tester.getRect(find.byKey(_badgeKey));
      final offRoute = _cardOf(tester, _offRoute);
      final gps = _cardOf(tester, _gpsLost);

      // Under the band, a tall band at large text pushed the warning out of
      // sight on a small phone. It is the first thing in the column now.
      expect(offRoute.top, RunTopOverlay.topInset);
      expect(offRoute.bottom, lessThanOrEqualTo(band.top));
      expect(band.overlaps(badge), isFalse);
      expect(band.overlaps(gps), isFalse);
      expect(band.bottom, lessThanOrEqualTo(badge.top));
      expect(badge.bottom, lessThanOrEqualTo(gps.top));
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
      expect(turn.top, greaterThanOrEqualTo(band.bottom));
      expect(turn.left, 12);
      expect(badge.left, turn.right);
      expect(badge.top, turn.top);
      expect(notice.top, greaterThanOrEqualTo(turn.bottom));
      expect(notice.bottom, lessThanOrEqualTo(gps.top));
    });

    testWidgets('the off-route banner points the way back and says it in '
        'words to a screen reader', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester,
          offRouteDistance: '60 yd',
          offRouteTurnDeg: -90,
          offRouteLabel: 'Off route. The route is 60 yards to your left.');
      final arrow = tester.widget<Transform>(
          find.byKey(const ValueKey('route-off-route-arrow')));
      // A quarter turn anticlockwise: the up arrow points left.
      expect(arrow.transform.getRotation().entry(0, 1), closeTo(1, 1e-9));
      expect(
          find.bySemanticsLabel(
              'Off route. The route is 60 yards to your left.'),
          findsOneWidget);
      handle.dispose();

      await _pump(tester, offRouteDistance: '60 yd');
      expect(find.byKey(const ValueKey('route-off-route-arrow')), findsNothing,
          reason: 'no direction of travel yet, no arrow');
    });

    testWidgets('the column clears a status-bar inset taller than the default',
        (tester) async {
      const tall = RunTopOverlay.topInset + 20;
      await _pumpOverlay(tester, armed: true, topPadding: tall);
      expect(tester.getRect(find.byType(WorkoutExecutionBand)).top, tall);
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
  String? offRouteDistance,
  bool gpsLost = false,
  double topPadding = 0,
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
                bottomClearance: 0,
                workoutBand: armed
                    ? WorkoutExecutionBand(
                        state: notifier,
                        onSkip: () {},
                        onRewind: () {},
                        onAbandon: () {},
                      )
                    : null,
                warnings: RunRouteWarnings(offRouteDistance: offRouteDistance),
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
