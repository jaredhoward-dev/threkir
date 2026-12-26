import 'dart:io';

import 'package:core_models/core_models.dart' as cm;
import 'package:core_models/core_models.dart'
    show PlanWeekRow, PlanWorkoutRow, TrainingPlanRow;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme;
import '../lib/audio_cues.dart';
import '../lib/ble_heart_rate.dart';
import '../lib/ble_treadmill.dart';
import '../lib/fab_clearance.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/race_controller.dart';
import '../lib/screens/home_screen.dart' show bottomNavMetrics;
import '../lib/screens/run_screen.dart';
import '../lib/social_service.dart';
import '../lib/training_service.dart';
import 'pump_until.dart';
import 'screen_rules.dart';
import 'supabase_test_init.dart';
import 'worst_case_layout.dart';

// The idle Start used to end the scroll, below every auxiliary card, and the
// stack outgrew a phone, so Start sat under the bottom bar until the runner
// scrolled for it. These cases pin it to the visible area above the bar and a
// docked centre FAB. On the phone shell the docked centre button is itself the
// Start (RunStopDock, issue #1374), so the panel's own circle is what a recorder
// shows with nothing docked: the rail layout, or the keyboard up. That circle
// is what these cases measure; the docked case is in
// run_screen_recording_flow_test.dart.

const _startKey = ValueKey('run-idle-start');
const _navKey = ValueKey('test-bottom-bar');
const _fabKey = ValueKey('test-docked-fab');

bool _supabaseReady = false;
late Directory _runsDir;
late _TodayPlanTraining _training;

Future<void> _ensureSupabase() async {
  if (_supabaseReady) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  await initializeTestSupabase();
  _supabaseReady = true;
}

class _TodayPlanTraining extends TrainingService {
  int fetches = 0;

  @override
  Future<ActivePlanOverview?> fetchActiveOverview() async {
    fetches++;
    final today = DateTime.now();
    final workout = PlanWorkoutRow(
      id: 'wo-1',
      weekId: 'wk-1',
      scheduledDate: today,
      kind: 'tempo',
      targetDistanceM: 10000,
      targetPaceSecPerKm: 300,
      manuallyCompleted: false,
    );
    return ActivePlanOverview(
      plan: TrainingPlanRow(
        id: 'plan-1',
        userId: 'u1',
        name: 'Richmond Marathon block',
        goalEvent: 'marathon',
        goalDistanceM: 42195,
        startDate: today.subtract(const Duration(days: 30)),
        endDate: today.add(const Duration(days: 30)),
        daysPerWeek: 5,
        status: 'active',
        source: 'app',
        isTemplate: false,
        isPublicTemplate: false,
      ),
      weeks: [
        PlanWeekRow(
          id: 'wk-1',
          planId: 'plan-1',
          weekIndex: 4,
          phase: 'build',
          targetVolumeM: 60000,
        ),
      ],
      workouts: [workout],
      todayWorkout: workout,
      completionPct: 50,
      currentWeekIndex: 4,
    );
  }
}

final _route = cm.Route(
  id: 'route-river',
  userId: 'u1',
  name: 'River loop',
  distanceMetres: 5000,
  waypoints: const [
    cm.Waypoint(lat: 47.37, lng: 8.54),
    cm.Waypoint(lat: 47.371, lng: 8.541),
    cm.Waypoint(lat: 47.372, lng: 8.543),
  ],
);

Future<RunScreen> _screen(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = Preferences();
  await tester.runAsync(prefs.init);
  _runsDir = Directory.systemTemp.createTempSync('run_idle_start_test_');
  final runStore = LocalRunStore();
  await tester.runAsync(() async {
    await runStore.init(overrideDirectory: _runsDir);
    await runStore.save(
      cm.Run(
        id: 'last-run-1',
        startedAt: DateTime.now().subtract(const Duration(hours: 20)),
        duration: const Duration(minutes: 30),
        distanceMetres: 5000,
        source: cm.RunSource.app,
      ),
    );
  });
  final social = SocialService();
  _training = _TodayPlanTraining();
  return RunScreen(
    apiClient: null,
    runStore: runStore,
    routeStore: LocalRouteStore(),
    preferences: prefs,
    audioCues: AudioCues(),
    social: social,
    raceController: RaceController(social),
    training: _training,
    heartRate: BleHeartRate(),
    treadmill: BleTreadmill(),
    initialRoute: _route,
  );
}

/// The phone shell's geometry: a bottom bar sized like the real one for the
/// text scale, and a centre FAB docked on its top edge.
Widget _shell(Widget page, double textScale,
        {Locale? locale, ThemeData? theme}) =>
    MaterialApp(
  theme: theme,
  locale: locale,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: Scaffold(
    body: DockedFabInset(height: kDockedFabOverhang, child: page),
    floatingActionButton: FloatingActionButton(
      key: _fabKey,
      onPressed: () {},
      child: const Icon(Icons.add),
    ),
    floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked,
    bottomNavigationBar: Builder(
      builder: (context) => BottomAppBar(
        key: _navKey,
        height: bottomNavMetrics(
          MediaQuery.textScalerOf(context).scale(1),
        ).height,
        padding: EdgeInsets.zero,
        child: const SizedBox.expand(),
      ),
    ),
  ),
);

void _useSurface(WidgetTester tester, Size logical, {double bottom = 72}) {
  tester.view.devicePixelRatio = 3.0;
  tester.view.physicalSize = logical * 3.0;
  // A status bar and a gesture-navigation inset, in physical pixels.
  tester.view.padding = FakeViewPadding(top: 72, bottom: bottom);
  tester.view.viewPadding = FakeViewPadding(top: 72, bottom: bottom);
  addTearDown(tester.view.reset);
}

Future<void> _pumpIdle(WidgetTester tester, double textScale,
    {Locale? locale, ThemeData? theme, bool inShell = true}) async {
  final screen = await _screen(tester);
  await tester.pumpWidget(inShell
      ? _shell(screen, textScale, locale: locale, theme: theme)
      : MaterialApp(
          theme: theme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: screen,
        ));
  await pumpUntil(
    tester,
    () =>
        _training.fetches > 0 &&
        find.text(_route.name).evaluate().isNotEmpty,
    describe: 'the plan read and the followed route',
  );
  await tester.pump();
}

void _expectStartClear(WidgetTester tester, Size logical) {
  final start = tester.getRect(find.byKey(_startKey));
  final bar = tester.getRect(find.byKey(_navKey));
  final fab = tester.getRect(find.byKey(_fabKey));
  expect(
    start.top,
    greaterThanOrEqualTo(72 / 3),
    reason: 'Start must sit below the status bar',
  );
  expect(start.left, greaterThanOrEqualTo(0));
  expect(start.right, lessThanOrEqualTo(logical.width));
  expect(
    start.bottom,
    lessThanOrEqualTo(bar.top),
    reason:
        'Start must sit wholly above the bottom bar, got $start '
        'against a bar at ${bar.top}',
  );
  expect(
    start.overlaps(fab),
    isFalse,
    reason: 'the docked centre FAB must not cover Start ($start vs $fab)',
  );
  expect(
    find.byKey(_startKey).hitTestable(),
    findsOneWidget,
    reason: 'a tap on Start must land on Start',
  );
}

void main() {
  setUpAll(_ensureSupabase);

  tearDown(() {
    if (_runsDir.existsSync()) _runsDir.deleteSync(recursive: true);
  });

  // Issue #1374 TO-6: the recorder's idle page at the worst case in every
  // locale, its card stack walked behind the pinned Start.
  worstCaseTestWidgets('The recorder idle page', (tester, locale) async {
    await _pumpIdle(tester, kWorstCaseTextScale, locale: locale);
    expectNoOverflow(tester, 'idle page');
    await walkScrollable(tester, primaryScrollable(), 'idle page');
    _expectStartClear(tester, kWorstCasePhone);
  });

  for (final textScale in const [1.0, 1.3, 2.0]) {
    testWidgets(
      'Start stays visible above the tabs with a followed route showing '
      '(360x640, text x$textScale)',
      (tester) async {
        const logical = Size(360, 640);
        _useSurface(tester, logical);
        await _pumpIdle(tester, textScale);
        _expectStartClear(tester, logical);
      },
    );
  }

  testWidgets('the last card scrolls clear of the pinned Start', (
    tester,
  ) async {
    const logical = Size(360, 640);
    _useSurface(tester, logical);
    await _pumpIdle(tester, 2.0);
    // The route card became the setup row's route chip (decisions § 3102);
    // with no race, course or loaded workout it is the last thing above the
    // GPS status.
    final lastCard = find.text(_route.name);
    await tester.ensureVisible(lastCard);
    await tester.pump();
    final start = tester.getRect(find.byKey(_startKey));
    expect(
      tester.getRect(lastCard).bottom,
      lessThanOrEqualTo(start.top),
      reason:
          'the auxiliary stack must be reachable above Start, '
          'not hidden behind it',
    );
    expect(lastCard.hitTestable(), findsOneWidget);
    _expectStartClear(tester, logical);
  });

  for (final textScale in const [1.0, 2.0]) {
    testWidgets(
      'the cards scroll on behind Start and the last one clears it '
      '(360x640, text x$textScale)',
      (tester) async {
        const logical = Size(360, 640);
        _useSurface(tester, logical);
        await _pumpIdle(tester, textScale);
        final scroll = find.byKey(const ValueKey('run-idle-scroll'));
        final start = tester.getRect(find.byKey(_startKey));
        expect(
          tester.getRect(scroll).bottom,
          greaterThan(start.bottom),
          reason: 'the scroll must run on behind Start, not end above it',
        );

        final position = tester
            .state<ScrollableState>(
              find.descendant(of: scroll, matching: find.byType(Scrollable)),
            )
            .position;
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
        // The scroll now ends on the GPS status, which fills what the page
        // has left: at the end of the scroll it sits whole above Start.
        final status = find.byKey(const ValueKey('pre-run-searching'));
        expect(
          tester.getRect(status).bottom,
          lessThanOrEqualTo(tester.getRect(find.byKey(_startKey)).top),
          reason: 'the scroll must leave room for the area Start floats in',
        );
        _expectStartClear(tester, logical);
      },
    );
  }

  testWidgets('the fade over the cards lets taps through', (tester) async {
    const logical = Size(360, 640);
    _useSurface(tester, logical);
    await _pumpIdle(tester, 1.0);
    final scrim = find.byKey(const ValueKey('run-idle-start-scrim'));
    expect(tester.widget<IgnorePointer>(scrim).ignoring, isTrue);
    final scrimRect = tester.getRect(scrim);
    final start = tester.getRect(find.byKey(_startKey));
    expect(scrimRect.top, lessThan(start.top));
    expect(scrimRect.bottom, greaterThanOrEqualTo(start.bottom));
    // A point in the fade beside Start lands on the scroll beneath it.
    final beside = Offset(scrimRect.left + 8, scrimRect.top + 8);
    final result = tester.hitTestOnBinding(beside);
    final scrollBox = tester.renderObject(
      find.byKey(const ValueKey('run-idle-scroll')),
    );
    expect(
      result.path.any((entry) => entry.target == scrollBox),
      isTrue,
      reason: 'a tap on the fade must reach the cards behind it',
    );
  });

  // Issue #1631 on the idle Run page: rule 1 over a 3-button navigation bar
  // (48 dp), in the shell and mounted without it, and rules 2, 5 and 6.
  group('the map page rules on the idle Run page (#1631)', () {
    const logical = Size(360, 640);
    const statusBar = 72 / 3;
    const navBar = 144 / 3;

    testWidgets('in the shell nothing is under the status bar or a 3-button '
        'navigation bar', (tester) async {
      _useSurface(tester, logical, bottom: 144);
      await _pumpIdle(tester, 1.0, theme: AppTheme.light);
      final bar = tester.getRect(find.byKey(_navKey));
      expect(bar.bottom, logical.height);
      expect(bar.height, greaterThan(navBar),
          reason: 'the bottom bar stands over the navigation bar');
      for (final key in const [
        'run-idle-activity',
        'run-idle-route',
        'run-idle-options',
        'pre-run-searching',
        'run-idle-start',
      ]) {
        final rect = tester.getRect(find.byKey(ValueKey(key)));
        expect(rect.top, greaterThanOrEqualTo(statusBar), reason: key);
        expect(rect.bottom, lessThanOrEqualTo(bar.top), reason: key);
      }
      _expectStartClear(tester, logical);
    });

    testWidgets('mounted without the shell the page clears both bars itself',
        (tester) async {
      _useSurface(tester, logical, bottom: 144);
      await _pumpIdle(tester, 1.0, theme: AppTheme.light, inShell: false);
      final scroll = find.byKey(const ValueKey('run-idle-scroll'));
      expect(tester.getRect(scroll).top, greaterThanOrEqualTo(statusBar));
      expect(tester.getRect(scroll).bottom,
          lessThanOrEqualTo(logical.height - navBar));
      final position = tester
          .state<ScrollableState>(
            find.descendant(of: scroll, matching: find.byType(Scrollable)),
          )
          .position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      final start = tester.getRect(find.byKey(_startKey));
      expect(start.bottom, lessThanOrEqualTo(logical.height - navBar));
      expect(
        tester.getRect(find.byKey(const ValueKey('pre-run-searching'))).bottom,
        lessThanOrEqualTo(start.top),
      );
    });

    for (final theme in [AppTheme.light, AppTheme.dark]) {
      testWidgets(
          'no header, no floating button, and nothing filled but Start '
          '(${theme.brightness.name})', (tester) async {
        _useSurface(tester, logical);
        await _pumpIdle(tester, 1.0, theme: theme);
        final page = find.byType(RunScreen);
        Finder onPage(Finder f) => find.descendant(of: page, matching: f);
        expect(onPage(find.byType(AppBar)), findsNothing,
            reason: 'rule 2: the tab names the page');
        expect(tester.getRect(find.byKey(const ValueKey('run-idle-activity'))).top,
            lessThan(statusBar + 48),
            reason: 'rule 2: the setup row is the first thing on the page');
        expect(onPage(find.byType(FloatingActionButton)), findsNothing);
        expect(filledPrimaries(tester), isEmpty,
            reason: 'rule 6: Start, the accent circle, is the one');
        expect(find.byKey(_startKey), findsOneWidget);
        expect(
          onPage(find.byWidgetPredicate(labelledButton)),
          findsNothing,
          reason: 'rule 5: at rest the page has no labelled button; the '
              'activity, the route and Options are the setup row',
        );
      });
    }
  });

  testWidgets('a landscape phone still shows Start, smaller', (tester) async {
    const logical = Size(640, 360);
    _useSurface(tester, logical);
    await _pumpIdle(tester, 1.0);
    _expectStartClear(tester, logical);
    expect(tester.getSize(find.byKey(_startKey)).height, lessThan(140));
  });

  group('idleStartButtonSize', () {
    test('is the designed 140 when there is room', () {
      expect(idleStartButtonSize(800), 140);
      expect(idleStartButtonSize(double.infinity), 140);
    });

    test('gives way on a short view but keeps a floor', () {
      expect(idleStartButtonSize(400), closeTo(112, 0.001));
      expect(idleStartButtonSize(200), 96);
    });
  });
}
