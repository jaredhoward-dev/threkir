import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show PageHeader, SkeletonBlock;

import '../lib/goals.dart';
import '../lib/known_place.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/today_screen.dart';
import '../lib/settings_sync.dart';
import '../lib/training_service.dart';
import '../lib/widgets/gym_summary_card.dart';
import '../lib/widgets/pending_sync_banner.dart';
import 'pump_until.dart';
import 'store_write_watch.dart';

/// A signed-in client that answers the two history probes, and counts the PB
/// fetch so a pull-to-refresh can be observed.
class _HistoryApi extends ApiClient {
  _HistoryApi({this.runs = 0, this.near});

  final int runs;
  final List<HappeningNearRow>? near;
  int profileFetches = 0;

  @override
  String? get userId => 'u1';

  @override
  Future<List<
      ({
        Map<String, dynamic> workout,
        List<Map<String, dynamic>> sets
      })>> fetchGymWorkoutsWithSets({int limit = 50}) async =>
      const [];

  @override
  Future<List<Run>> getRuns({
    int limit = 50,
    DateTime? before,
  }) async =>
      [
        for (var i = 0; i < runs; i++)
          Run(
            id: 'r$i',
            startedAt: DateTime.utc(2026, 4, 15),
            duration: const Duration(minutes: 25),
            distanceMetres: 5000,
            source: RunSource.app,
          ),
      ];

  @override
  Future<List<FoodLogRow>> fetchRecentFoodLog({required int limit}) async =>
      const [];

  @override
  Future<UserProfileRow?> fetchMyProfile() async {
    profileFetches++;
    return null;
  }

  @override
  Future<List<HappeningNearRow>> fetchHappeningNear({
    required double lat,
    required double lng,
    double? radiusM,
  }) async =>
      near ??
      const [
        HappeningNearRow(
          kind: 'event',
          id: 'e1',
          name: 'Saturday long run along the river with coffee after',
          distanceM: 1800,
          details: {'club_name': 'Riverside Runners and Walkers'},
        ),
        HappeningNearRow(
          kind: 'park_course',
          id: 'p1',
          name: 'Belle Isle loop',
          distanceM: 2500,
        ),
      ];
}

class _PlanTraining extends TrainingService {
  @override
  Future<ActivePlanOverview?> fetchActiveOverview() async {
    final today = DateTime.now();
    final workout = PlanWorkoutRow(
      id: 'wo-1',
      weekId: 'wk-1',
      scheduledDate: today,
      kind: 'easy',
      targetDistanceM: 5000,
      manuallyCompleted: false,
    );
    return ActivePlanOverview(
      plan: TrainingPlanRow(
        id: 'plan-1',
        userId: 'u1',
        name: 'First 5k',
        goalEvent: '5k',
        goalDistanceM: 5000,
        startDate: today,
        endDate: today.add(const Duration(days: 56)),
        daysPerWeek: 3,
        status: 'active',
        source: 'app',
        isTemplate: false,
        isPublicTemplate: false,
      ),
      weeks: [
        PlanWeekRow(
          id: 'wk-1',
          planId: 'plan-1',
          weekIndex: 0,
          phase: 'base',
          targetVolumeM: 10000,
        ),
      ],
      workouts: [workout],
      todayWorkout: workout,
      completionPct: 0,
      currentWeekIndex: 0,
    );
  }
}

/// The food read fails until [failFood] is cleared; everything else answers.
class _FoodFailsApi extends _HistoryApi {
  bool failFood = true;
  int foodReads = 0;

  @override
  Future<List<FoodLogRow>> fetchRecentFoodLog({required int limit}) async {
    foodReads++;
    if (failFood) throw Exception('offline');
    return const [];
  }
}

/// The gym read fails; with [offline] the run probe does too.
class _GymFailsApi extends _HistoryApi {
  _GymFailsApi({this.offline = false}) : super(runs: 1);

  final bool offline;
  int foodReads = 0;

  @override
  Future<List<
      ({
        Map<String, dynamic> workout,
        List<Map<String, dynamic>> sets
      })>> fetchGymWorkoutsWithSets({int limit = 50}) async =>
      throw Exception('gym read failed');

  @override
  Future<List<Run>> getRuns({int limit = 50, DateTime? before}) =>
      offline ? throw Exception('offline') : super.getRuns();

  @override
  Future<List<FoodLogRow>> fetchRecentFoodLog({required int limit}) async {
    foodReads++;
    return const [];
  }
}

class _Settings extends SettingsService {
  _Settings(this._values) : super(deviceId: 'test-device', platform: 'android');

  final Map<String, dynamic> _values;

  @override
  T? effective<T>(String key, {T? fallback}) =>
      _values.containsKey(key) ? _values[key] as T? : fallback;
}

class _SettingsSync extends SettingsSyncService {
  _SettingsSync(Map<String, dynamic> values)
      : _service = _Settings(values),
        super(preferences: Preferences());

  final SettingsService _service;

  @override
  SettingsService? get service => _service;
}

/// A plan that starts in five days: nothing is due today, so only its
/// "Starts in N days" card sits above the welcome block.
class _NotStartedPlanTraining extends TrainingService {
  @override
  Future<ActivePlanOverview?> fetchActiveOverview() async {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day + 5);
    final workout = PlanWorkoutRow(
      id: 'wo-1',
      weekId: 'wk-1',
      scheduledDate: start,
      kind: 'easy',
      targetDistanceM: 5000,
      manuallyCompleted: false,
    );
    return ActivePlanOverview(
      plan: TrainingPlanRow(
        id: 'plan-1',
        userId: 'u1',
        name: 'First 5k',
        goalEvent: '5k',
        goalDistanceM: 5000,
        startDate: start,
        endDate: start.add(const Duration(days: 56)),
        daysPerWeek: 3,
        status: 'active',
        source: 'app',
        isTemplate: false,
        isPublicTemplate: false,
      ),
      weeks: [
        PlanWeekRow(
          id: 'wk-1',
          planId: 'plan-1',
          weekIndex: 0,
          phase: 'base',
          targetVolumeM: 10000,
        ),
      ],
      workouts: [workout],
      todayWorkout: null,
      completionPct: 0,
      currentWeekIndex: 0,
    );
  }
}

final _dirs = <Directory>[];

HappeningNearRow _thisWeekEvent() => HappeningNearRow(
      kind: 'event',
      id: 'e7',
      name: 'Thursday tempo by the canal',
      distanceM: 1800,
      startsAt: DateTime.now().toUtc().add(const Duration(days: 2)),
      details: const {'club_slug': 'rrr', 'timezone': 'UTC'},
    );

Future<Directory> _tmp(String tag) async {
  final d = Directory.systemTemp.createTempSync('dash_first_run_$tag');
  _dirs.add(d);
  return d;
}

Future<
    ({
      LocalRunStore runStore,
      LocalRouteStore routeStore,
      LocalGymStore gymStore,
      LocalFoodStore foodStore,
      Preferences prefs,
    })> _stores() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = Preferences();
  await prefs.init();
  final runStore = LocalRunStore();
  await runStore.init(overrideDirectory: await _tmp('runs'));
  final gymStore = LocalGymStore();
  await gymStore.init(overrideDirectory: await _tmp('gym'));
  final foodStore = LocalFoodStore();
  await foodStore.init(overrideDirectory: await _tmp('food'));
  return (
    runStore: runStore,
    routeStore: LocalRouteStore(),
    gymStore: gymStore,
    foodStore: foodStore,
    prefs: prefs,
  );
}

Future<void> _pump(
  WidgetTester tester,
  dynamic s, {
  ApiClient? api,
  TrainingService? training,
  VoidCallback? onLogLift,
  Future<SourcedPlace?> Function()? nearYouPlace,
  SettingsSyncService? settingsSync,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: TodayScreen(
        nearYouPlace: nearYouPlace,
        apiClient: api,
        training: training,
        runStore: s.runStore,
        routeStore: s.routeStore,
        gymStore: s.gymStore,
        foodStore: s.foodStore,
        preferences: s.prefs,
        onLogLift: onLogLift,
        settingsSync: settingsSync,
      ),
    ),
  );
  await tester.pump();
}

void main() {
  installStoreWriteWatch();

  tearDown(() {
    for (final d in _dirs) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
    _dirs.clear();
  });

  group('Home names itself', () {
    testWidgets('carries a title and no second, mute route to the coach',
        (tester) async {
      final s = await _stores();
      await _pump(tester, s);
      expect(
          find.descendant(
              of: find.byType(PageHeader), matching: find.text('Today')),
          findsOneWidget,
          reason: 'the surface opened on four unlabelled glyphs and no title');
      // `_coachEntry()` is a labelled card 8 dp below the toolbar, so the
      // toolbar glyph was a duplicate route with a tooltip for a label.
      expect(find.byIcon(Icons.psychology_outlined), findsNothing);
    });
  });

  testWidgets('a failed food read says so, and Retry reads again',
      (tester) async {
    const message = "Couldn't load your lifts and meals";
    final s = await _stores();
    await tester.runAsync(() => s.gymStore
        .createLocal(mark: s.gymStore.accountMark(), title: 'Push day', startedAt: DateTime.now()));
    final api = _FoodFailsApi();
    await _pump(tester, s, api: api);
    await pumpUntil(tester, () => find.text(message).evaluate().isNotEmpty,
        describe: 'the notice');
    expect(find.byType(GymSummaryCard), findsOneWidget,
        reason: 'the lift that did load stays');

    api.failFood = false;
    final before = api.foodReads;
    await tester.ensureVisible(find.text('Retry'));
    await tester.tap(find.text('Retry'));
    await pumpUntil(tester, () => api.foodReads > before,
        describe: 'the second food read');
    await pumpUntilStoreWritesSettle(tester);
    await tester.pump();
    expect(find.text(message), findsNothing);
  });

  group('with Gym switched off, a failed gym read', () {
    const message = "Couldn't load your lifts and meals";

    Future<void> run(WidgetTester tester,
        {required bool offline,
        required bool lift,
        required bool excluded,
        required Matcher said}) async {
      final s = await _stores();
      await s.prefs.setShowGym(false);
      // Without a run the page is the welcome state, which has no readiness.
      await tester.runAsync(() => s.runStore.save(Run(
            id: 'local-1',
            startedAt: DateTime.now().subtract(const Duration(days: 1)),
            duration: const Duration(minutes: 30),
            distanceMetres: 6000,
            source: RunSource.app,
          )));
      if (lift) {
        await tester.runAsync(() => s.gymStore
            .createLocal(mark: s.gymStore.accountMark(), title: 'Push day', startedAt: DateTime.now()));
      }
      final api = _GymFailsApi(offline: offline);
      await _pump(tester, s,
          api: api,
          settingsSync: _SettingsSync(
              {SettingsKeys.excludeGymFromReadiness: excluded}));
      await pumpUntil(tester, () => api.foodReads > 0,
          describe: 'the food read, which follows the gym read');
      await pumpUntilStoreWritesSettle(tester);
      await tester.pump();
      expect(find.text(message), said);
    }

    testWidgets('is said, since lifts count in the readiness line',
        (tester) => run(tester,
            offline: false, lift: false, excluded: false, said: findsOneWidget));
    testWidgets('is said offline too, once the phone holds a lift',
        (tester) => run(tester,
            offline: true, lift: true, excluded: false, said: findsOneWidget));
    testWidgets('is not said to a runner who is offline and never lifted',
        (tester) => run(tester,
            offline: true, lift: false, excluded: false, said: findsNothing));
    testWidgets('is not said when the runner left gym out of readiness',
        (tester) => run(tester,
            offline: false, lift: true, excluded: true, said: findsNothing));
  });

  group('the runless welcome state', () {
    testWidgets('replaces the derived-metric stack rather than sitting above '
        'it', (tester) async {
      // Web gates the whole block, not one more self-hiding card (decisions
      // § 1616): a welcome over a column of zeroed cards is the screen #905
      // set out to remove.
      final s = await _stores();
      await _pump(tester, s);

      expect(find.text('Welcome!'), findsOneWidget);
      expect(find.text('WEEK'), findsNothing);
      expect(find.text('ALL TIME'), findsNothing);
      expect(find.byKey(const Key('dashboardStreakRow')), findsNothing);
    });

    testWidgets('survives the runner accepting its own offer to set a goal',
        (tester) async {
      final s = await _stores();
      await s.prefs.upsertGoal(const RunGoal(
        id: 'g1',
        period: GoalPeriod.week,
        distanceMetres: 20000,
      ));
      await _pump(tester, s);

      // The old gate was `runs.isEmpty && goals.isEmpty`, so taking the
      // welcome copy's own "Set a goal" action replaced it with three zeroed
      // period cards and a blank heatmap (issue #921).
      expect(find.text('Welcome!'), findsOneWidget);
      // And the goal it just set is still on screen.
      expect(find.byKey(const Key('todayGoalsStrip')), findsOneWidget);
    });

    testWidgets('offers the gym to an account that has not said whether it '
        'lifts', (tester) async {
      final s = await _stores();
      var lifts = 0;
      await _pump(tester, s, onLogLift: () => lifts++);

      expect(find.text('Welcome!'), findsOneWidget);
      expect(find.text('Lifting instead?'), findsOneWidget);
      await tester.ensureVisible(find.text('Log a gym session'));
      await tester.tap(find.text('Log a gym session'));
      expect(lifts, 1);
    });

    testWidgets('keeps the gym way out for an account that said it lifts',
        (tester) async {
      // A lifter with nothing logged yet is exactly who the hint is for;
      // web shows it unless the answer is no (decisions § 2041).
      final s = await _stores();
      await s.prefs.setShowGym(true);
      var lifts = 0;
      await _pump(tester, s, onLogLift: () => lifts++);

      expect(find.text('Welcome!'), findsOneWidget);
      expect(find.text('Lifting instead?'), findsOneWidget);
      await tester.ensureVisible(find.text('Log a gym session'));
      await tester.tap(find.text('Log a gym session'));
      expect(lifts, 1);
    });

    testWidgets('hides the gym way out from an account that said it does not '
        'lift', (tester) async {
      // The setup wizard's track step records an explicit answer only when
      // it is touched (decisions § 1650). "No" is the one answer the link
      // contradicts.
      final s = await _stores();
      await s.prefs.setShowGym(false);
      await _pump(tester, s, onLogLift: () {});

      expect(find.text('Welcome!'), findsOneWidget);
      expect(find.text('Lifting instead?'), findsNothing);
      expect(find.text('Log a gym session'), findsNothing);
    });

    testWidgets('hides the gym way out when the host cannot reach it',
        (tester) async {
      final s = await _stores();
      await _pump(tester, s);

      expect(find.text('Welcome!'), findsOneWidget);
      expect(find.text('Log a gym session'), findsNothing,
          reason: 'a hint with no working action is a dead button');
    });

    testWidgets('points at the plan card when onboarding already made one',
        (tester) async {
      final s = await _stores();
      await _pump(tester, s, training: _PlanTraining());
      await pumpUntil(
          tester,
          () => find
              .textContaining('Your plan is ready above')
              .evaluate()
              .isNotEmpty,
          describe: 'the plan overview to resolve');

      expect(find.text('Welcome!'), findsOneWidget);
      expect(
          find.text('Your dashboard fills in once you record an activity, set a '
              'goal, or import your history.'),
          findsNothing);
    });

    testWidgets('points at the plan card before the plan has started, when '
        'only its countdown sits above', (tester) async {
      final s = await _stores();
      await _pump(tester, s, training: _NotStartedPlanTraining());
      await pumpUntil(
          tester,
          () => find
              .textContaining('Your plan is ready above')
              .evaluate()
              .isNotEmpty,
          describe: 'the plan overview to resolve');
      expect(find.textContaining('Starts in 5 days'), findsOneWidget);
      expect(
          find.text('Your dashboard fills in once you record an activity, set a '
              'goal, or import your history.'),
          findsNothing);
    });

    testWidgets('is not shown to a lifter with no runs', (tester) async {
      final s = await _stores();
      await tester.runAsync(() => s.gymStore.createLocal(
            mark: s.gymStore.accountMark(),
            title: 'Push day',
            startedAt: DateTime.now(),
            sets: const [
              (
                exerciseName: 'Bench',
                reps: 8,
                weightKg: 60.0,
                rpe: null,
                setType: null,
                durationS: null,
                exerciseId: null,
              ),
            ],
          ));
      await _pump(tester, s);
      await tester.pump();
      expect(find.text('Welcome!'), findsNothing,
          reason: 'web gates on runs AND gym sessions; 50 lifts is a history');
      // The Today hero opens the dashboard (decisions § 2385); the period
      // strip it pushes below the fold is not built until scrolled to.
      expect(find.byKey(const Key('dashboardTodayHero')), findsOneWidget,
          reason: 'the account with history gets the dashboard, not a blank');
      await pumpUntilStoreWritesSettle(tester);
    });

    testWidgets('waits for the server before telling a fresh install it has '
        'never run', (tester) async {
      // Disk hydrates before the first frame, so a new device of a
      // deep-history account renders an empty store. Claiming the welcome
      // state from that alone told the owner of 500 synced runs they had
      // never run (issue #921).
      final s = await _stores();
      final api = _HistoryApi(runs: 1);
      await _pump(tester, s, api: api);

      expect(find.text('Welcome!'), findsNothing);
      expect(find.byType(SkeletonBlock), findsNWidgets(3));

      await pumpUntil(tester, () => api.profileFetches > 0,
          describe: 'the mount-time loaders to finish');
      expect(find.text('Welcome!'), findsNothing,
          reason: 'the server says this account has runs on the way');
      await pumpUntilStoreWritesSettle(tester);
    });

    testWidgets('is claimed once the server confirms there is nothing',
        (tester) async {
      final s = await _stores();
      final api = _HistoryApi();
      await _pump(tester, s, api: api);
      await pumpUntil(
          tester, () => find.text('Welcome!').evaluate().isNotEmpty,
          describe: 'the history probe to come back empty');
      await pumpUntilStoreWritesSettle(tester);
    });
  });

  group('Near you on the runless Home (#1596)', () {
    testWidgets('sits under the welcome block and asks before it knows a place',
        (tester) async {
      final s = await _stores();
      await _pump(tester, s, api: _HistoryApi());
      await pumpUntil(
          tester,
          () => find
              .byKey(const ValueKey('near-you-ask'))
              .evaluate()
              .isNotEmpty,
          describe: 'the Near you section to ask for a place');
      expect(find.text('Welcome!'), findsOneWidget);
      expect(find.byKey(const Key('dashboardWelcomeSetGoal')), findsOneWidget);
      expect(
          tester.getTopLeft(find.byKey(const ValueKey('near-you'))).dy,
          greaterThan(tester.getTopLeft(find.text('Welcome!')).dy));
      expect(find.byKey(const Key('dashboardWelcomeStart')), findsNothing,
          reason: 'no host start here, and the section adds no Start of its '
              'own');
      await pumpUntilStoreWritesSettle(tester);
    });

    testWidgets('is not shown to a runner with runs', (tester) async {
      final s = await _stores();
      final api = _HistoryApi(runs: 1);
      await _pump(tester, s,
          api: api, nearYouPlace: () async => (
                place: (lat: 37.5, lng: -77.5),
                source: KnownPlaceSource.fix,
              ));
      await pumpUntil(tester, () => api.profileFetches > 0,
          describe: 'the mount-time loaders to finish');
      expect(find.byKey(const ValueKey('near-you')), findsNothing);
      await pumpUntilStoreWritesSettle(tester);
    });

    testWidgets(
        'a runner with runs gets the one This week row, not the section',
        (tester) async {
      tester.view.physicalSize = const Size(400, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = await _stores();
      late LocalRunStore runStore;
      await tester.runAsync(() async {
        final dir = await _tmp('seeded_runs');
        final seed = LocalRunStore();
        await seed.init(overrideDirectory: dir);
        await seed.save(Run(
          id: 'r1',
          startedAt: DateTime.now().subtract(const Duration(days: 2)),
          duration: const Duration(minutes: 30),
          distanceMetres: 5000,
          source: RunSource.app,
        ));
        runStore = LocalRunStore();
        await runStore.init(overrideDirectory: dir);
      });
      await _pump(
        tester,
        (
          runStore: runStore,
          routeStore: s.routeStore,
          gymStore: s.gymStore,
          foodStore: s.foodStore,
          prefs: s.prefs,
        ),
        api: _HistoryApi(runs: 1, near: [_thisWeekEvent()]),
        nearYouPlace: () async => (
          place: (lat: 37.5, lng: -77.5),
          source: KnownPlaceSource.fix,
        ),
      );
      await pumpUntil(
          tester,
          () => find
              .byKey(const ValueKey('near-you-week-row'))
              .evaluate()
              .isNotEmpty,
          describe: 'the This week near you row');
      expect(find.text('This week near you'), findsOneWidget);
      expect(find.text('Thursday tempo by the canal'), findsOneWidget);
      expect(find.byKey(const ValueKey('near-you')), findsNothing);
      expect(find.text('Welcome!'), findsNothing);
      await pumpUntilStoreWritesSettle(tester);
    });

    testWidgets('a runless runner gets the section and no This week row',
        (tester) async {
      final s = await _stores();
      await _pump(tester, s,
          api: _HistoryApi(near: [_thisWeekEvent()]),
          nearYouPlace: () async => (
                place: (lat: 37.5, lng: -77.5),
                source: KnownPlaceSource.fix,
              ));
      await pumpUntil(
          tester,
          () => find
              .byKey(const ValueKey('near-you-row-event-e7'))
              .evaluate()
              .isNotEmpty,
          describe: 'the Near you rows');
      expect(find.byKey(const ValueKey('near-you-week')), findsNothing);
      expect(find.text('This week near you'), findsNothing);
      await pumpUntilStoreWritesSettle(tester);
    });

    testWidgets('is not shown without a client to read with', (tester) async {
      final s = await _stores();
      await _pump(tester, s);
      expect(find.text('Welcome!'), findsOneWidget);
      expect(find.byKey(const ValueKey('near-you')), findsNothing);
    });

    testWidgets('fits a 320 dp phone at 1.5x text, rows and all',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final s = await _stores();
      await _pump(tester, s,
          api: _HistoryApi(),
          nearYouPlace: () async => (
                place: (lat: 37.5, lng: -77.5),
                source: KnownPlaceSource.fix,
              ));
      await pumpUntil(
          tester,
          () => find
              .byKey(const ValueKey('near-you-row-event-e1'))
              .evaluate()
              .isNotEmpty,
          describe: 'the Near you rows');
      expect(find.byKey(const ValueKey('near-you-row-park_course-p1')),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      await pumpUntilStoreWritesSettle(tester);
    });
  });

  group('Home discloses what has not reached the server', () {
    testWidgets('an unsynced lift raises the banner Home never had',
        (tester) async {
      final s = await _stores();
      await tester.runAsync(() => s.gymStore.createLocal(
            mark: s.gymStore.accountMark(),
            title: 'Push day',
            startedAt: DateTime.now(),
            sets: const [
              (
                exerciseName: 'Bench',
                reps: 8,
                weightKg: 60.0,
                rpe: null,
                setType: null,
                durationS: null,
                exerciseId: null,
              ),
            ],
          ));
      await _pump(tester, s);
      await tester.pump();
      // Home was the one offline-first surface with no pending disclosure at
      // all, so a row that never reached the server was invisible here.
      expect(find.byType(PendingSyncBanner), findsOneWidget);
      expect(find.textContaining('saved on this device'), findsOneWidget);
      await pumpUntilStoreWritesSettle(tester);
    });
  });

  group('Home is not frozen for the process lifetime', () {
    testWidgets('a pull re-runs the loaders', (tester) async {
      final s = await _stores();
      final api = _HistoryApi();
      await _pump(tester, s, api: api);
      await pumpUntil(tester, () => api.profileFetches == 1,
          describe: 'the mount-time profile read');

      expect(find.byType(RefreshIndicator), findsOneWidget,
          reason: 'Runs / Gym / Nutrition all pull to refresh; Home did not');
      await tester.fling(
          find.byType(RefreshIndicator), const Offset(0, 300), 1000);
      // The indicator only calls `onRefresh` once the drag settles, and
      // `pumpUntil` deliberately never advances the fake clock.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await pumpUntil(tester, () => api.profileFetches > 1,
          describe: 'the pull to re-run the five loaders');
      await pumpUntilStoreWritesSettle(tester);
    });
  });
}
