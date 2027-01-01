import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart' show ApiClient;
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppMenuRow;
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import '../lib/audio_cues.dart';
import '../lib/ble_heart_rate.dart';
import '../lib/ble_treadmill.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/main.dart' show pendingArmRunWithRoute;
import '../lib/park_course_cache.dart';
import '../lib/preferences.dart';
import '../lib/race_controller.dart';
import '../lib/run_route_request.dart';
import '../lib/run_stop_dock.dart';
import '../lib/widgets/route_picker_sheet.dart';
import '../lib/screens/explore_screen.dart';
import '../lib/screens/run_screen.dart';
import '../lib/social_service.dart';
import '../lib/start_planned_workout.dart';
import '../lib/training.dart' show toIsoDate;
import '../lib/training_service.dart';
import '../lib/widgets/idle_setup_chip.dart';
import '../lib/widgets/live_run_map.dart';
import '../lib/widgets/loaded_workout_card.dart';
import '../lib/widgets/todays_workout_card.dart';
import '../lib/widgets/top_banner.dart' show kTopBannerMaxDuration;
import 'pre_run_dialogs.dart';
import 'pump_until.dart';
import 'run_idle_options.dart';
import 'screen_rules.dart';
import 'supabase_test_init.dart';
import 'worst_case_layout.dart';

/// The Run start screen's setup state (issue #1226): what the runner loads
/// before GO must be visible, removable, and must not outlive the run it was
/// loaded for. Driven through the REAL recorder, because the workout leak only
/// shows in what the save path writes.

class _FakeGeolocatorPlatform extends GeolocatorPlatform {
  StreamController<Position>? _positions;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.always;

  @override
  Future<LocationPermission> requestPermission() async =>
      LocationPermission.always;

  @override
  Future<LocationAccuracyStatus> getLocationAccuracy() async =>
      LocationAccuracyStatus.precise;

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) {
    _positions ??= StreamController<Position>.broadcast();
    return _positions!.stream;
  }

  void emit(Position p) {
    _positions ??= StreamController<Position>.broadcast();
    _positions!.add(p);
  }

  Future<void> dispose() async {
    await _positions?.close();
    _positions = null;
  }
}

class _NoOpWakelock extends WakelockPlusPlatformInterface {
  bool _on = false;

  @override
  bool get isMock => true;

  @override
  Future<void> toggle({required bool enable}) async => _on = enable;

  @override
  Future<bool> get enabled async => _on;
}

class _CapturingRunStore extends LocalRunStore {
  final List<cm.Run> captured = [];

  @override
  Future<cm.Run> save(run) async {
    captured.add(run);
    return run;
  }

  @override
  Future<void> saveInProgress(run) async {}

  @override
  Future<void> clearInProgress() async {}
}

/// Signed in, with the live-broadcast legs recorded instead of sent.
class _LiveApi extends ApiClient {
  final List<String> calls = [];

  @override
  String? get userId => 'user-1';

  @override
  Future<void> beginLiveBroadcast({
    required String runId,
    required DateTime startedAt,
    String activityType = 'run',
    bool safetyAudience = false,
    String? routeId,
  }) async {
    calls.add('begin');
  }

  @override
  Future<void> concludeLiveBroadcast(String runId) async {
    calls.add('conclude');
  }
}

/// Signed in beside the start line of one park course, whose route is theirs
/// to read whole.
class _CourseApi extends _LiveApi {
  final List<String> routeReads = [];

  /// Holds the route read open until completed, as a slow network would.
  Completer<void>? routeGate;

  /// The route read fails, as it does with no signal.
  bool routeFails = false;

  /// Whether the route's course can be read for live timing.
  bool timed = false;

  @override
  Future<List<cm.ParkCourseListing>> fetchParkCoursesStartingIn({
    required double minLat,
    required double minLng,
    required double maxLat,
    required double maxLng,
  }) async =>
      [_listing];

  @override
  Future<cm.ParkCourseListing?> fetchParkCourseForRoute(String routeId) async =>
      timed && routeId == _loop.id ? _listing : null;

  static final _listing =
        cm.ParkCourseListing(
          course: cm.ParkCourseRow.fromJson({
            'id': 'c1',
            'park_id': 'p1',
            'global_segment_id': 's1',
            'route_id': _loop.id,
            'slug': 'river-loop',
            'short_name': 'River 5K',
            'course_shape': 'loop',
            'status': 'open',
            'geometry_source': 'osm',
            'seasonal_closures': const <dynamic>[],
            'checkpoints': const <dynamic>[],
            'created_at': '2026-11-20T00:00:00Z',
          }),
          segment: cm.GlobalSegmentRow.fromJson({
            'id': 's1',
            'name': 'River Park, 5 km',
            'waypoints': [
              {'lat': 47.3703, 'lng': 8.54},
              {'lat': 47.3743, 'lng': 8.54},
            ],
            'distance_m': 5000,
            'surface': 'trail',
            'is_active': true,
            'created_at': '2026-11-20T00:00:00Z',
            'start_gate_lat': 47.3703,
            'start_gate_lng': 8.54,
            'start_gate_bearing_deg': 0,
            'start_gate_half_width_m': 15,
            'end_gate_lat': 47.3703,
            'end_gate_lng': 8.54,
            'end_gate_bearing_deg': 0,
            'end_gate_half_width_m': 15,
          }),
        );

  @override
  Future<({cm.Route? route, String? ownerId})> fetchRouteById(
      String routeId) async {
    routeReads.add(routeId);
    await routeGate?.future;
    if (routeFails) throw StateError('no signal');
    return (route: _loop, ownerId: userId);
  }
}

/// Signed in with no route of their own on the phone, and one bookmark.
class _BookmarkApi extends _LiveApi {
  @override
  Future<cm.KeysetPage<cm.Route>> getRoutes({
    int limit = 200,
    List<Object?>? after,
    bool starredOnly = false,
  }) async =>
      throw const SocketException('offline');

  @override
  Future<List<cm.Route>> fetchBookmarkedRoutes({int limit = 200}) async =>
      [_loop];
}

/// No plan behind a loaded workout, so no backend round-trip. With [today]
/// the active plan has that workout scheduled for today.
int _overviewReads = 0;

class _IdleTraining extends TrainingService {
  final cm.PlanWorkoutRow? today;
  final Future<cm.PlanWorkoutRow?> Function(String id)? workoutNow;
  final Future<cm.TrainingPlanRow?> Function()? planRead;
  _IdleTraining({this.today, this.workoutNow, this.planRead});

  @override
  Future<cm.PlanWorkoutRow?> fetchWorkout(String id) =>
      workoutNow?.call(id) ?? super.fetchWorkout(id);

  @override
  Future<cm.TrainingPlanRow?> fetchPlanForWorkout(cm.PlanWorkoutRow wo) async =>
      planRead?.call();

  Future<ActivePlanOverview?> Function()? saved;

  @override
  Future<ActivePlanOverview?> savedActiveOverview() =>
      saved?.call() ?? super.savedActiveOverview();

  @override
  Future<ActivePlanOverview?> fetchActiveOverview() async {
    _overviewReads++;
    final wo = today;
    if (wo == null) return null;
    final now = DateTime.now();
    return ActivePlanOverview(
      plan: cm.TrainingPlanRow(
        id: 'plan-1',
        userId: 'u1',
        name: 'Autumn 10K block',
        goalEvent: '10k',
        goalDistanceM: 10000,
        startDate: now.subtract(const Duration(days: 14)),
        endDate: now.add(const Duration(days: 30)),
        daysPerWeek: 4,
        status: 'active',
        source: 'app',
        isTemplate: false,
        isPublicTemplate: false,
      ),
      weeks: [
        cm.PlanWeekRow(
          id: 'wk-1',
          planId: 'plan-1',
          weekIndex: 2,
          phase: 'build',
          targetVolumeM: 30000,
        ),
      ],
      workouts: [wo],
      todayWorkout: wo,
      completionPct: 20,
      currentWeekIndex: 2,
    );
  }
}

final _workout = cm.PlanWorkoutRow(
  id: 'wo-idle-setup',
  weekId: 'wk-1',
  scheduledDate: DateTime(2026, 10, 23),
  kind: 'interval',
  manuallyCompleted: false,
  structure: const <String, dynamic>{
    'warmup': {'distance_m': 1000, 'pace': 'easy'},
    'repeats': {
      'count': 2,
      'rep': {'distance_m': 400, 'pace_sec_per_km': 240},
      'recovery': {'distance_m': 200, 'pace': 'easy'},
    },
    'cooldown': {'distance_m': 1000, 'pace': 'easy'},
  },
);

Position _pos({required double metresEast, required int secondsFromStart}) {
  const metrePerDegLng = 111320 * 0.6773;
  return Position(
    longitude: 8.54 + metresEast / metrePerDegLng,
    latitude: 47.37,
    timestamp: DateTime(2026, 4, 10, 10, 0, secondsFromStart),
    accuracy: 5,
    altitude: 400,
    altitudeAccuracy: 2,
    heading: 90,
    headingAccuracy: 5,
    speed: 6,
    speedAccuracy: 1,
  );
}

/// A fix [metresNorth] of the nearby course's start line, on its line.
Position _posNorth({required double metresNorth, required int secondsFromStart}) {
  return Position(
    longitude: 8.54,
    latitude: 47.3703 + metresNorth / 111320,
    timestamp: DateTime(2026, 4, 10, 10, 0, secondsFromStart),
    accuracy: 5,
    altitude: 400,
    altitudeAccuracy: 2,
    heading: 0,
    headingAccuracy: 5,
    speed: 4,
    speedAccuracy: 1,
  );
}

final _loop = cm.Route(
  id: 'route-loop',
  userId: 'u1',
  name: 'River loop',
  distanceMetres: 5000,
  waypoints: const [
    cm.Waypoint(lat: 47.37, lng: 8.54),
    cm.Waypoint(lat: 47.371, lng: 8.541),
  ],
);

final _hill = cm.Route(
  id: 'route-hill',
  userId: 'u1',
  name: 'Hill repeat',
  distanceMetres: 3000,
  waypoints: const [
    cm.Waypoint(lat: 47.38, lng: 8.55),
    cm.Waypoint(lat: 47.381, lng: 8.551),
  ],
);

final _longNamed = cm.Route(
  id: 'route-long',
  userId: 'u1',
  name: 'Deep Run Park, 10 km (2 laps) by the ponds and back',
  distanceMetres: 10000,
  waypoints: const [
    cm.Waypoint(lat: 47.37, lng: 8.54),
    cm.Waypoint(lat: 47.371, lng: 8.541),
  ],
);

const _workoutKeys = [
  cm.MetadataKeys.planWorkoutId,
  cm.MetadataKeys.workoutStepResults,
  'workout_adherence',
];

void main() {
  late _FakeGeolocatorPlatform geolocator;
  late Directory runsDir;
  late Directory routesDir;
  bool supabaseReady = false;

  TestDefaultBinaryMessenger messenger() =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final mocked = <MethodChannel>[];

  void mock(MethodChannel channel, Future<Object?> Function(MethodCall) h) {
    messenger().setMockMethodCallHandler(channel, h);
    mocked.add(channel);
  }

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    dotenv.loadFromString(
      envString: 'TILE_URL_TEMPLATE=offline-no-network://tiles/{z}/{x}/{y}.png',
      isOptional: true,
    );
    if (!supabaseReady) {
      await initializeTestSupabase();
      supabaseReady = true;
    }
  });

  setUp(() async {
    geolocator = _FakeGeolocatorPlatform();
    GeolocatorPlatform.instance = geolocator;
    WakelockPlusPlatformInterface.instance = _NoOpWakelock();
    mock(const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (call) async {
      if (call.arguments is List) {
        return {for (final p in (call.arguments as List)) p: 1};
      }
      return 1;
    });
    mock(const MethodChannel('flutter_tts'), (call) async => 1);
    mock(const MethodChannel('run_app/run_notification'), (call) async => null);
    mock(const MethodChannel('run_app/haptics'), (call) async => true);
    mock(const MethodChannel('dev.fluttercommunity.plus/share'),
        (call) async => '');
    mock(const MethodChannel('step_count'), (call) async => null);
    mock(const MethodChannel('step_detection'), (call) async => null);
    runsDir = Directory.systemTemp.createTempSync('run_screen_idle_setup_');
    routesDir = Directory.systemTemp.createTempSync('route_screen_idle_setup_');
  });

  tearDown(() async {
    for (final c in mocked) {
      messenger().setMockMethodCallHandler(c, null);
    }
    mocked.clear();
    await geolocator.dispose();
    if (runsDir.existsSync()) runsDir.deleteSync(recursive: true);
    if (routesDir.existsSync()) routesDir.deleteSync(recursive: true);
  });

  late LocalRouteStore routeStore;
  late Preferences preferences;

  Future<_CapturingRunStore> pumpRunScreen(
    WidgetTester tester, {
    cm.PlanWorkoutRow? initialWorkout,
    List<cm.Route> routes = const [],
    cm.Route? initialRoute,
    cm.PlanWorkoutRow? todayWorkout,
    ApiClient? api,
    Locale? worstCaseLocale,
    Future<cm.PlanWorkoutRow?> Function(String id)? workoutNow,
    Future<cm.TrainingPlanRow?> Function()? planRead,
    Future<ActivePlanOverview?> Function()? savedPlan,
    RaceController? race,
  }) async {
    _overviewReads = 0;
    SharedPreferences.setMockInitialValues({});
    final prefs = preferences = Preferences();
    await prefs.init();
    await markPreRunDialogsSeen(prefs);
    final runStore = _CapturingRunStore();
    await runStore.init(overrideDirectory: runsDir);
    final social = SocialService();
    routeStore = LocalRouteStore()
      ..debugSeed(routes, dir: routesDir, markSynced: false);
    final home = RunStopDock(
      docked: true,
      child: RunScreen(
        apiClient: api,
        runStore: runStore,
        routeStore: routeStore,
        preferences: prefs,
        audioCues: AudioCues(),
        social: social,
        raceController: race ?? RaceController(social),
        training: _IdleTraining(
            today: todayWorkout, workoutNow: workoutNow, planRead: planRead)
          ..saved = savedPlan,
        heartRate: BleHeartRate(),
        treadmill: BleTreadmill(),
        initialWorkout: initialWorkout,
        initialRoute: initialRoute,
      ),
    );
    await tester.pumpWidget(worstCaseLocale != null
        ? worstCaseApp(locale: worstCaseLocale, home: home)
        : MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: home,
          ));
    await tester.pump();
    return runStore;
  }

  /// Docked, the shell's centre button is the Start (issue #1374).
  Future<void> tapStart(WidgetTester tester) async {
    runStartRequests.request(RunStartRequest.start);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> reachRecording(WidgetTester tester) async {
    await tapStart(tester);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    tester.takeException();
  }

  String? followedName(WidgetTester tester) {
    final f = find.byKey(const ValueKey('run-followed-route-name'));
    return f.evaluate().isEmpty ? null : tester.widget<Text>(f).data;
  }

  /// Move a little, stop, and wait for the saved run's summary.
  Future<void> finishRecording(
      WidgetTester tester, _CapturingRunStore store) async {
    final before = store.captured.length;
    for (var i = 0; i < 6; i++) {
      geolocator.emit(_pos(metresEast: i * 12.0, secondsFromStart: i * 2));
      await tester.pump(const Duration(milliseconds: 50));
    }
    tester.takeException();
    await tester.runAsync(() async => runStopRequests.request());
    await pumpUntil(tester, () => store.captured.length > before,
        describe: 'the stop to save the run');
    await pumpUntil(tester, () => runSummaryShowing.value,
        describe: 'the finished summary');
  }

  Future<void> reachSummary(
      WidgetTester tester, _CapturingRunStore store) async {
    await reachRecording(tester);
    await finishRecording(tester, store);
  }

  /// Record a short run, stop it, and close the summary back to idle.
  Future<void> recordAndFinish(
      WidgetTester tester, _CapturingRunStore store) async {
    await reachSummary(tester, store);
    runSummaryDismissRequests.request();
    await tester.pump();
    expect(runIdleShowing.value, isTrue);
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    tester.takeException();
  }

  // Issue #1631: the sheets the idle Run page opens. The route picker, the
  // limits list and the course picker are measured in their own suites.
  worstCaseTestWidgets('The idle Run page\'s sheets end above the bar',
      (tester, locale) async {
    await pumpRunScreen(tester, worstCaseLocale: locale);
    final l10n = lookupAppLocalizations(locale);
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> close() async {
      await tester.binding.handlePopRoute();
      await settle();
      expect(find.byType(BottomSheet), findsNothing);
    }

    await tester.tap(find.byKey(const ValueKey('run-idle-activity')));
    await settle();
    await expectSheetClearsNavBar(tester, 'the activity picker');
    await close();

    Future<void> openOptions() async {
      await tester.tap(find.byTooltip(l10n.runIdleOptions));
      await settle();
    }

    await openOptions();
    await expectSheetClearsNavBar(tester, 'Options');

    Future<void> choose(String option) async {
      final row = find.byKey(ValueKey('run-idle-option-$option'));
      await tester.ensureVisible(row);
      await tester.pump();
      await tester.tap(row);
      await settle();
    }

    await choose('guided');
    await expectSheetClearsNavBar(tester, 'the guided run picker');
    await close();

    await openOptions();
    await choose('strategy');
    await expectSheetClearsNavBar(tester, 'the race strategy', filled: 1);
    final preset = find.text(l10n.runStrategyEven);
    await tester.ensureVisible(preset);
    await tester.pump();
    await tester.tap(preset);
    await settle();
    expect(find.byKey(const ValueKey('race-strategy-goal')), findsOneWidget);
    await expectSheetClearsNavBar(tester, 'the race strategy with its fields',
        filled: 1);
    await unmount(tester);
  });

  group('a loaded plan workout', () {
    testWidgets('is spent by the run it was loaded for, so the next run '
        'carries no workout metadata', (tester) async {
      final store = await pumpRunScreen(tester, initialWorkout: _workout);

      await recordAndFinish(tester, store);
      expect(store.captured.single.metadata?[cm.MetadataKeys.planWorkoutId],
          _workout.id,
          reason: 'the workout run is linked to its workout');

      await recordAndFinish(tester, store);
      final second = store.captured.last.metadata ?? const {};
      for (final key in _workoutKeys) {
        expect(second.containsKey(key), isFalse,
            reason: 'the second run never ran the workout, so "$key" '
                'must not link it there');
      }
      await unmount(tester);
    });

    testWidgets('survives a cancelled countdown, so the run that follows is '
        'still the workout run', (tester) async {
      final store = await pumpRunScreen(tester, initialWorkout: _workout);

      await tapStart(tester);
      // Tap-anywhere on the countdown scrim cancels back to idle.
      await tester.tapAt(const Offset(200, 200));
      await tester.pump();
      expect(runIdleShowing.value, isTrue);

      await recordAndFinish(tester, store);
      expect(store.captured.single.metadata?[cm.MetadataKeys.planWorkoutId],
          _workout.id);
      await unmount(tester);
    });
  });

  group('a workout whose plan could not be read (decisions § 3452)', () {
    final unread = find.textContaining("Couldn't load your plan's paces");
    // Its rep has its own pace; its warm-up runs to the plan's easy pace.
    cm.PlanWorkoutRow symbolic(String weekId) => cm.PlanWorkoutRow(
          id: 'wo-paces',
          weekId: weekId,
          scheduledDate: DateTime.now(),
          kind: 'interval',
          manuallyCompleted: false,
          structure: _workout.structure,
        );

    Future<void> start(WidgetTester tester, cm.PlanWorkoutRow wo) async {
      requestPlannedWorkoutStart(wo);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> countIn(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();
    }

    testWidgets('the run still starts, and says its paces are not the plan\'s',
        (tester) async {
      final wo = symbolic('wk-elsewhere');
      await pumpRunScreen(tester,
          workoutNow: (_) async => wo,
          planRead: () async => throw const SocketException('offline'));
      await start(tester, wo);
      expect(unread, findsOneWidget);
      await countIn(tester);
      expect(runRecordingActive.value, isTrue);
      await tester.pump(kTopBannerMaxDuration);
      await unmount(tester);
    });

    testWidgets('a read that never answers holds the start four seconds, not '
        'fifteen', (tester) async {
      final wo = symbolic('wk-elsewhere');
      await pumpRunScreen(tester,
          workoutNow: (_) async => wo,
          planRead: () => Completer<cm.TrainingPlanRow?>().future);
      await start(tester, wo);
      expect(runIdleShowing.value, isTrue);
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 50));
      await countIn(tester);
      expect(runRecordingActive.value, isTrue);
      await tester.pump(const Duration(seconds: 15));
      await unmount(tester);
    });

    testWidgets('the plan the page already holds answers for it',
        (tester) async {
      final wo = symbolic('wk-1');
      await pumpRunScreen(tester,
          todayWorkout: wo,
          workoutNow: (_) async => wo,
          planRead: () async => throw const SocketException('offline'));
      await tester.pump();
      await start(tester, wo);
      expect(unread, findsNothing);
      expect(find.textContaining('Workout loaded'), findsWidgets);
      await tester.pump(kTopBannerMaxDuration);
      await unmount(tester);
    });

    testWidgets('a step on the plan\'s pace shows and saves none', (tester) async {
      final wo = symbolic('wk-elsewhere');
      await pumpRunScreen(tester,
          workoutNow: (_) async => wo,
          planRead: () async => throw const SocketException('offline'));
      await start(tester, wo);
      await countIn(tester);
      expect(runRecordingActive.value, isTrue);
      expect(find.textContaining('Warmup'), findsWidgets);
      expect(find.textContaining('6:00'), findsNothing);
      await tester.pump(kTopBannerMaxDuration);
      await unmount(tester);

      final store = await pumpRunScreen(tester,
          initialWorkout: wo,
          planRead: () async => throw const SocketException('offline'));
      await recordAndFinish(tester, store);
      final results = store.captured.single
          .metadata![cm.MetadataKeys.workoutStepResults] as List;
      expect(results, isNotEmpty);
      expect((results.first as Map).containsKey('target_pace_sec_per_km'),
          isFalse);
      await unmount(tester);
    });

    testWidgets('a plan the server has no row for is unread too',
        (tester) async {
      final elsewhere = symbolic('wk-elsewhere');
      await pumpRunScreen(tester,
          workoutNow: (_) async => elsewhere, planRead: () async => null);
      await start(tester, elsewhere);
      expect(unread, findsOneWidget);
      await countIn(tester);
      expect(runRecordingActive.value, isTrue);
      await tester.pump(kTopBannerMaxDuration);
      await unmount(tester);
    });

    testWidgets('and is answered from the plan the page holds',
        (tester) async {
      final wo = symbolic('wk-1');
      await pumpRunScreen(tester,
          todayWorkout: wo,
          workoutNow: (_) async => wo,
          planRead: () async => null);
      await tester.pump();
      await start(tester, wo);
      expect(unread, findsNothing);
      expect(find.textContaining('Workout loaded'), findsWidgets);
      await tester.pump(kTopBannerMaxDuration);
      await unmount(tester);
    });

    testWidgets('a saved plan that never answers is inside the four seconds',
        (tester) async {
      final wo = symbolic('wk-elsewhere');
      await pumpRunScreen(tester,
          workoutNow: (_) async => wo,
          planRead: () => Completer<cm.TrainingPlanRow?>().future,
          savedPlan: () => Completer<ActivePlanOverview?>().future);
      await start(tester, wo);
      expect(unread, findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 50));
      expect(unread, findsOneWidget);
      await countIn(tester);
      expect(runRecordingActive.value, isTrue);
      await tester.pump(const Duration(seconds: 15));
      await unmount(tester);
    });

    testWidgets('a workout with its own paces has nothing to say',
        (tester) async {
      final wo = cm.PlanWorkoutRow(
        id: 'wo-own',
        weekId: 'wk-elsewhere',
        scheduledDate: DateTime.now(),
        kind: 'easy',
        targetDistanceM: 5000,
        targetPaceSecPerKm: 330,
        manuallyCompleted: false,
      );
      await pumpRunScreen(tester,
          workoutNow: (_) async => wo,
          planRead: () async => throw const SocketException('offline'));
      await start(tester, wo);
      expect(unread, findsNothing);
      await tester.pump(kTopBannerMaxDuration);
      await unmount(tester);
    });
  });

  group("today's workout, changed on the server since the phone read it", () {
    cm.PlanWorkoutRow on(DateTime day, {double metres = 5000}) =>
        cm.PlanWorkoutRow(
          id: 'wo-today',
          weekId: 'wk-1',
          scheduledDate: day,
          kind: 'easy',
          targetDistanceM: metres,
          manuallyCompleted: false,
        );
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final later = DateTime(now.year, now.month, now.day + 3);

    Future<void> start(WidgetTester tester, cm.PlanWorkoutRow wo) async {
      requestPlannedWorkoutStart(wo);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('moved to another day: nothing starts and the runner is told',
        (tester) async {
      await pumpRunScreen(tester, workoutNow: (_) async => on(later));
      await start(tester, on(today));

      expect(runIdleShowing.value, isTrue);
      expect(find.textContaining('Your plan has changed'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      // The refused start is spent: a plain run can still begin.
      await reachRecording(tester);
      expect(runRecordingActive.value, isTrue);
      await unmount(tester);
    });

    testWidgets('gone from the plan: nothing starts', (tester) async {
      await pumpRunScreen(tester, workoutNow: (_) async => null);
      await start(tester, on(today));
      expect(runIdleShowing.value, isTrue);
      await tester.pump(const Duration(seconds: 6));
      await unmount(tester);
    });

    testWidgets('new figures: the run is of the new ones, dated as planned',
        (tester) async {
      final store = await pumpRunScreen(tester,
          workoutNow: (_) async => on(today, metres: 8000));
      await start(tester, on(today));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();
      await finishRecording(tester, store);

      final meta = store.captured.single.metadata!;
      expect((meta['workout_step_results'] as List).first['target_distance_m'],
          8000);
      expect(meta['plan_workout_date'], toIsoDate(today));
      await unmount(tester);
    });

    testWidgets('another day\'s workout, opened on purpose, still starts',
        (tester) async {
      await pumpRunScreen(tester, workoutNow: (_) async => on(later));
      await start(tester, on(later));
      expect(runIdleShowing.value, isFalse);
      await tester.tapAt(const Offset(200, 200));
      await tester.pump(const Duration(seconds: 6));
      await unmount(tester);
    });

    testWidgets('no answer from the server: the held copy starts, with its '
        'date on the run', (tester) async {
      final store = await pumpRunScreen(tester,
          workoutNow: (_) async => throw Exception('offline'));
      await start(tester, on(today));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();
      await finishRecording(tester, store);
      expect(store.captured.single.metadata?['plan_workout_date'],
          toIsoDate(today));
      await unmount(tester);
    });
  });

  group('the followed route', () {
    Future<void> openPicker(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('run-idle-route')));
      await tester.pumpAndSettle();
      expect(find.byType(RoutePickerSheet), findsOneWidget);
    }

    testWidgets('survives backing out of the picker', (tester) async {
      await pumpRunScreen(tester, routes: [_loop], initialRoute: _loop);
      expect(followedName(tester), isNotNull);

      await openPicker(tester);
      // System back, the gesture a runner uses to leave a list.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(followedName(tester), isNotNull,
          reason: 'looking at the list and backing out changes nothing');
      expect(find.text('River loop'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('is cleared by "No route"', (tester) async {
      await pumpRunScreen(tester, routes: [_loop], initialRoute: _loop);

      await openPicker(tester);
      await tester.tap(find.byKey(const ValueKey('route-picker-no-route')));
      await tester.pumpAndSettle();

      expect(followedName(tester), isNull);
      expect(find.text('No route'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('is cleared by the x on its chip, with no confirm',
        (tester) async {
      await pumpRunScreen(tester, routes: [_loop], initialRoute: _loop);

      final clear = find.byTooltip('Remove route');
      expect(clear, findsOneWidget);
      expectTouchTarget(tester, clear);
      await tester.tap(clear);
      await tester.pump();

      expect(find.byType(AlertDialog), findsNothing,
          reason: 'picking the route again undoes it, so nothing to confirm');
      expect(followedName(tester), isNull);
      expect(find.text('River loop'), findsNothing);
      expect(find.text('No route'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the picker switches the turn cues, and has no switch while '
        'spoken cues are off', (tester) async {
      await pumpRunScreen(tester, routes: [_loop], initialRoute: _loop);
      final toggle = find.byKey(const ValueKey('run-route-turn-cues'));
      expect(toggle, findsNothing, reason: 'the route card and its switch went');
      await openPicker(tester);
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      await tester.tap(toggle);
      await tester.pump();
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      expect(preferences.turnByTurnCues, isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(followedName(tester), 'River loop',
          reason: 'switching the cues is not a pick');

      await preferences.setAudioCues(false);
      await openPicker(tester);
      expect(toggle, findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await unmount(tester);
    });

    testWidgets('can be a bookmark, with no saved route on the phone',
        (tester) async {
      await pumpRunScreen(tester, api: _BookmarkApi());
      await tester.tap(find.text('No route'));
      await tester.pumpAndSettle();
      expect(find.byType(RoutePickerSheet), findsOneWidget);
      await tester.tap(find.text('River loop'));
      await tester.pumpAndSettle();
      expect(followedName(tester), isNotNull);
      await unmount(tester);
    });

    testWidgets('signed out with no saved route, offers Explore routes',
        (tester) async {
      await pumpRunScreen(tester);
      await tester.tap(find.text('No route'));
      await tester.pump();
      expect(find.byType(RoutePickerSheet), findsNothing);
      expect(find.text('No routes saved yet'), findsOneWidget);
      expect(find.textContaining('Routes tab'), findsNothing,
          reason: 'an action, not a sentence pointing somewhere else');

      await tester.tap(find.text('Explore routes'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ExploreScreen), findsOneWidget,
          reason: 'with no shell listening the link pushes Explore itself');
      expect(find.text('No routes saved yet'), findsNothing,
          reason: 'taking the action dismisses the banner');
      await unmount(tester);
    });

    testWidgets('opens the picker when its chip is tapped', (tester) async {
      await pumpRunScreen(tester, routes: [_loop], initialRoute: _loop);

      await tester.tap(find.text('River loop'));
      await tester.pumpAndSettle();
      expect(find.byType(RoutePickerSheet), findsOneWidget);
      expect(
          tester
              .widget<RadioGroup<String>>(find.byType(RadioGroup<String>))
              .groupValue,
          _loop.id,
          reason: 'the sheet marks the route being followed');

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(followedName(tester), isNotNull);
      await unmount(tester);
    });
  });

  group('a route handed over by a route page', () {
    testWidgets('Start run on A after a run on A and a pick of B follows A, '
        'and the run after that follows nothing', (tester) async {
      final store = await pumpRunScreen(tester, routes: [_loop, _hill]);

      runRouteRequests.request(_loop);
      await tester.pump();
      expect(followedName(tester), 'River loop');
      expect(runRouteRequests.pending, isNull, reason: 'a one-time request');
      await recordAndFinish(tester, store);
      expect(store.captured.last.routeId, _loop.id);
      expect(followedName(tester), isNull,
          reason: 'a finished run has spent its route');

      await tester.tap(find.text('No route'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hill repeat'));
      await tester.pumpAndSettle();
      expect(followedName(tester), 'Hill repeat');

      runRouteRequests.request(_loop);
      await recordAndFinish(tester, store);
      expect(store.captured.last.routeId, _loop.id);

      await recordAndFinish(tester, store);
      expect(store.captured.last.routeId, isNull);
      await unmount(tester);
    });

    testWidgets('over a finished run\'s summary closes it and is taken',
        (tester) async {
      final store = await pumpRunScreen(tester, routes: [_loop, _hill]);
      await reachSummary(tester, store);
      runRouteRequests.request(_hill);
      await tester.pump();
      expect(runIdleShowing.value, isTrue);
      expect(followedName(tester), 'Hill repeat');
      await unmount(tester);
    });

    testWidgets('is refused out loud during a countdown and a recording',
        (tester) async {
      await pumpRunScreen(tester, routes: [_loop, _hill], initialRoute: _loop);
      await tapStart(tester);
      runRouteRequests.request(_hill);
      await tester.pump();
      const refused = 'A run is already under way, so Hill repeat was not '
          'loaded.';
      expect(find.text(refused), findsOneWidget);
      expect(find.text('Following River loop'), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump(kTopBannerMaxDuration);
      await tester.pump(const Duration(seconds: 1));
      tester.takeException();

      expect(runRecordingActive.value, isTrue);
      runRouteRequests.request(_hill);
      await tester.pump();
      expect(find.text(refused), findsOneWidget);
      expect(runRouteRequests.pending, isNull,
          reason: 'spent, so it cannot load a route nobody asks for later');
      await tester.pump(kTopBannerMaxDuration);
      await unmount(tester);
    });

    testWidgets('the countdown names the route and can drop it without '
        'cancelling the start', (tester) async {
      final store =
          await pumpRunScreen(tester, routes: [_loop], initialRoute: _loop);
      await tapStart(tester);
      await tester.tap(find.text('Following River loop'));
      await tester.pump();
      expect(runCountdownShowing.value, isTrue,
          reason: 'a tap on the card is not a tap on the screen behind it');

      final drop = find.byKey(const ValueKey('countdown-route-drop'));
      expect(tester.getSize(drop).height, greaterThanOrEqualTo(48));
      await tester.tap(drop);
      await tester.pump();
      expect(runCountdownShowing.value, isTrue);
      expect(find.byKey(const ValueKey('countdown-route')), findsNothing);
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await finishRecording(tester, store);
      expect(store.captured.single.routeId, isNull);
      runSummaryDismissRequests.request();
      await tester.pump();
      await unmount(tester);
    });

    testWidgets('a route deleted elsewhere is let go on the start screen, and '
        'says so; during a run it stays until the run ends', (tester) async {
      await pumpRunScreen(tester, routes: [_loop, _hill], initialRoute: _loop);
      await tester.runAsync(() => routeStore.delete(_hill.id));
      await tester.pump();
      expect(followedName(tester), 'River loop');

      await reachRecording(tester);
      await tester.runAsync(() => routeStore.delete(_loop.id));
      await tester.pump();
      expect(find.textContaining('was deleted'), findsNothing);
      await unmount(tester);

      await pumpRunScreen(tester, routes: [_hill], initialRoute: _hill);
      await tester.runAsync(() => routeStore.delete(_hill.id));
      await tester.pump();
      expect(followedName(tester), isNull);
      expect(
          find.text('Hill repeat was deleted, so the next run will not follow '
              'it.'),
          findsOneWidget);
      await tester.pump(kTopBannerMaxDuration);
      await unmount(tester);
    });

    testWidgets('a route given a new id is still the one chosen (decisions '
        '§ 3435)', (tester) async {
      await pumpRunScreen(tester, routes: [_hill], initialRoute: _hill);
      routeStore.currentUserIdProvider = () => 'u1';
      late String own;
      await tester.runAsync(() async {
        await routeStore.save(_hill);
        own = (await routeStore.giveNewId(_hill.id, 'u1'))!.id;
        await routeStore.finishMove(_hill.id, 'u1');
      });
      await tester.pump();
      expect(followedName(tester), 'Hill repeat');
      expect(find.textContaining('was deleted'), findsNothing);

      await tester.runAsync(() => routeStore.delete(own));
      await tester.pump();
      expect(followedName(tester), isNull, reason: 'it follows the new id');
      await tester.pump(kTopBannerMaxDuration);
      await unmount(tester);
    });
  });

  group('the loaded-workout card', () {
    testWidgets('shows the workout the next run will execute',
        (tester) async {
      await pumpRunScreen(tester, initialWorkout: _workout);
      await pumpUntil(tester,
          () => find.text('Workout loaded: Intervals').evaluate().isNotEmpty,
          describe: 'the loaded-workout card');
      await unmount(tester);
    });

    testWidgets('its x unloads the workout, so the run that follows is a '
        'free run', (tester) async {
      final store = await pumpRunScreen(tester, initialWorkout: _workout);
      await pumpUntil(tester,
          () => find.text('Workout loaded: Intervals').evaluate().isNotEmpty,
          describe: 'the loaded-workout card');

      final unload = find.byTooltip('Unload workout');
      expectTouchTarget(tester, unload);
      await tester.tap(unload);
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Workout loaded: Intervals'), findsNothing);

      await recordAndFinish(tester, store);
      final meta = store.captured.single.metadata ?? const {};
      for (final key in _workoutKeys) {
        expect(meta.containsKey(key), isFalse, reason: key);
      }
      await unmount(tester);
    });
  });

  group('the setup row', () {
    IdleSetupChip routeChip(WidgetTester tester) => tester
        .widget<IdleSetupChip>(find.byKey(const ValueKey('run-idle-route')));

    Badge optionsBadge(WidgetTester tester) => tester.widget<Badge>(find
        .descendant(
            of: find.byKey(const ValueKey('run-idle-options')),
            matching: find.byType(Badge)));

    testWidgets('is an activity chip, a route chip and the Options icon',
        (tester) async {
      await pumpRunScreen(tester, routes: [_loop], initialRoute: _loop);

      final row = find.ancestor(
          of: find.byKey(const ValueKey('run-idle-route')),
          matching: find.byType(Row)).first;
      expect(
          find.descendant(of: row, matching: find.byType(IdleSetupChip)),
          findsNWidgets(2));
      expect(find.descendant(of: row, matching: find.byType(TextButton)),
          findsNothing);
      expect(find.descendant(of: row, matching: find.byType(OutlinedButton)),
          findsNothing);
      for (final label in const [
        'Share live link',
        'Guided run',
        'Race strategy',
        'Training plans',
      ]) {
        expect(find.text(label), findsNothing,
            reason: '"$label" is in the Options sheet, not on the page');
      }

      expect(routeChip(tester).isSet, isTrue);
      expect(routeChip(tester).label, 'River loop');
      final activity = tester.widget<IdleSetupChip>(
          find.byKey(const ValueKey('run-idle-activity')));
      expect(activity.label, 'Run');
      expect(activity.isSet, isFalse);

      await tester.tap(find.byTooltip('Remove route'));
      await tester.pump();
      expect(routeChip(tester).isSet, isFalse);
      expect(routeChip(tester).label, 'No route');
      expect(find.byTooltip('Remove route'), findsNothing);
      await unmount(tester);
    });

    testWidgets('the Options icon is a 48 dp target named Options, with no '
        'dot while nothing is set', (tester) async {
      await pumpRunScreen(tester);
      final options = find.byTooltip('Options');
      expectTouchTarget(tester, options);
      expect(optionsBadge(tester).isLabelVisible, isFalse);
      expect(runOptionsSet(tester), isNull);

      await openRunOptions(tester);
      expect(find.text('Guided run'), findsOneWidget);
      expect(find.text('Race strategy'), findsOneWidget);
      expect(find.text('Share live link'), findsOneWidget);
      expect(find.byType(AppMenuRow), findsNWidgets(3));
      expect(find.text("Today's workout"), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await unmount(tester);
    });

    testWidgets('Race strategy is offered for a run only', (tester) async {
      await pumpRunScreen(tester);
      await tester.tap(find.byKey(const ValueKey('run-idle-activity')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('run-idle-activity-walk')));
      await tester.pumpAndSettle();

      await openRunOptions(tester);
      expect(find.text('Guided run'), findsOneWidget);
      expect(find.text('Race strategy'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await unmount(tester);
    });

    testWidgets('an armed guided run puts the dot on Options, is named to a '
        'screen reader, and its x in the sheet disarms it', (tester) async {
      final easy = lookupAppLocalizations(const Locale('en')).guidedEasy30Title;
      await pumpRunScreen(tester);

      await openRunOptions(tester);
      expect(find.byTooltip('Remove guided run'), findsNothing,
          reason: 'nothing to remove while none is armed');
      await tester.tap(find.text('Guided run'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(easy));
      await tester.pumpAndSettle();
      expect(optionsBadge(tester).isLabelVisible, isTrue);
      expect(runOptionsSet(tester), 'Options. Set: $easy');

      await openRunOptions(tester);
      expect(find.text(easy), findsOneWidget,
          reason: 'the row says which run is armed');
      final clear = find.byTooltip('Remove guided run');
      expectTouchTarget(tester, clear);
      await tester.tap(clear);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(optionsBadge(tester).isLabelVisible, isFalse);
      expect(runOptionsSet(tester), isNull);
      await unmount(tester);
    });

    testWidgets('a race strategy puts the dot on Options and its x in the '
        'sheet clears it', (tester) async {
      await pumpRunScreen(tester);

      await openRunOptions(tester);
      expect(find.byTooltip('Remove race strategy'), findsNothing);
      await tester.tap(find.text('Race strategy'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Even pace'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(optionsBadge(tester).isLabelVisible, isTrue);
      expect(runOptionsSet(tester), 'Options. Set: Even pace');
      // No route means no distance, which raises a banner over the row on
      // its own timer.
      await tester.pump(kTopBannerMaxDuration);

      await openRunOptions(tester);
      final clear = find.byTooltip('Remove race strategy');
      expectTouchTarget(tester, clear);
      await tester.tap(clear);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(runOptionsSet(tester), isNull);
      await unmount(tester);
    });

    testWidgets("Today's workout is a row only when the plan has one today, "
        'and Load loads it', (tester) async {
      await pumpRunScreen(tester, todayWorkout: _workout);
      await pumpUntil(tester, () => _overviewReads > 0,
          describe: 'the plan read');
      await tester.pump();

      await openRunOptions(tester);
      expect(find.text("Today's workout"), findsOneWidget);
      expect(find.text('Load'), findsOneWidget);
      await tester.tap(find.text("Today's workout"));
      await pumpUntil(tester,
          () => find.byType(LoadedWorkoutCard).evaluate().isNotEmpty,
          describe: 'the workout to load');
      expect(optionsBadge(tester).isLabelVisible, isTrue);

      await openRunOptions(tester);
      expect(find.text("Today's workout"), findsNothing,
          reason: 'it is loaded; its card under the row unloads it');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await unmount(tester);
    });

    worstCaseTestWidgets('fits one row with a long route name',
        (tester, locale) async {
      await pumpRunScreen(tester,
          routes: [_longNamed],
          initialRoute: _longNamed,
          worstCaseLocale: locale);
      final row = tester.getSize(find
          .ancestor(
              of: find.byKey(const ValueKey('run-idle-route')),
              matching: find.byType(Row))
          .first);
      final chip = tester.getSize(find.byKey(const ValueKey('run-idle-route')));
      expect(chip.height, row.height, reason: 'one row: nothing wrapped');
      expect(find.byTooltip(lookupAppLocalizations(locale).runIdleOptions),
          findsOneWidget);
      expect(
          tester.getSize(find.byKey(const ValueKey('run-idle-options'))).width,
          greaterThanOrEqualTo(48));
      await unmount(tester);
    });
  });

  group('a live link shared before the run', () {
    testWidgets('shows as armed, and offers the stop / re-share sheet',
        (tester) async {
      final api = _LiveApi();
      await pumpRunScreen(tester, api: api);

      await openRunOptions(tester);
      await tester.tap(find.text('Share live link'));
      await pumpUntil(tester, () => api.calls.contains('begin'),
          describe: 'the pre-GO broadcast begin');
      await tester.pump();
      expect(runOptionsSet(tester), 'Options. Set: Live link shared',
          reason: 'the idle screen must not look unchanged once shared');

      await openRunOptions(tester);
      expect(find.text('Share live link'), findsNothing);
      await tester.tap(find.text('Live link shared'));
      await tester.pumpAndSettle();
      expect(find.text('Share link again'), findsOneWidget);
      await tester.tap(find.text('Stop sharing'));
      await tester.pumpAndSettle();

      expect(api.calls, contains('conclude'));
      expect(runOptionsSet(tester), isNull,
          reason: 'stopped, Options offers sharing again');
      await openRunOptions(tester);
      expect(find.text('Share live link'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump(kTopBannerMaxDuration);
      await unmount(tester);
    });
  });

  // RunScreen.dispose runs while the framework finalises the tree, so the
  // run signals it resets there must not rebuild a listener synchronously:
  // that is a "widget tree was locked" assertion in a debug build, which
  // failed the iOS store capture when it popped its Run screen.
  testWidgets('leaving the Run screen releases the run signals after the frame',
      (tester) async {
    await pumpRunScreen(tester);
    runRecordingActive.value = true;
    runIdleShowing.value = false;
    await tester.pumpWidget(MaterialApp(
      home: ValueListenableBuilder<bool>(
        valueListenable: runRecordingActive,
        builder: (_, recording, _) => Text(recording ? 'recording' : 'idle'),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(runRecordingActive.value, isFalse);
    expect(runIdleShowing.value, isTrue);
    await tester.pump();
    expect(find.text('idle'), findsOneWidget);
  });

  group('the card stack', () {
    testWidgets("holds what the run carries, and leaves today's workout to "
        'Home', (tester) async {
      await pumpRunScreen(tester,
          routes: [_loop], initialRoute: _loop, todayWorkout: _workout);
      await pumpUntil(tester, () => _overviewReads > 0,
          describe: 'the plan read');
      await tester.pump();

      expect(followedName(tester), isNotNull);
      expect(find.byType(TodaysWorkoutCard), findsNothing,
          reason: "Home's Today carries today's workout and its Start "
              '(issue #1374); the start page no longer repeats it');
      expect(find.byKey(const ValueKey('run-idle-start')), findsNothing,
          reason: 'docked, the centre button is the Start');
      await unmount(tester);
    });
  });

  // Issue #1661: near a start line the page offers the course, and only the
  // tap chooses it.
  group('the nearby course chip', () {
    const chip = ValueKey('pre-run-nearby-chip');
    const loading = ValueKey('pre-run-nearby-loading');

    Future<void> showChip(WidgetTester tester) async {
      await pumpUntil(tester, () => geolocator._positions?.hasListener == true,
          describe: 'the idle page listening for fixes');
      geolocator.emit(_pos(metresEast: 0, secondsFromStart: 0));
      await pumpUntil(tester, () => find.byKey(chip).evaluate().isNotEmpty,
          describe: 'the nearby course chip');
    }

    testWidgets('follows its course on a tap, and not before', (tester) async {
      addTearDown(() => pendingArmRunWithRoute.value = null);
      final api = _CourseApi();
      await pumpRunScreen(tester, api: api);
      await showChip(tester);
      expect(
          find.descendant(of: find.byKey(chip), matching: find.text('Run it')),
          findsOneWidget);
      expect(api.routeReads, isEmpty);
      expect(followedName(tester), isNull);

      await tester.tap(find.text('Run it'));
      await pumpUntil(tester, () => followedName(tester) != null,
          describe: 'the course followed');
      expect(api.routeReads, [_loop.id]);
      expect(followedName(tester), 'River loop');
      expect(find.byKey(chip), findsNothing);
      expect(pendingArmRunWithRoute.value, isNull);
      await unmount(tester);
    });

    testWidgets('shows it is loading and takes no second tap', (tester) async {
      final api = _CourseApi()..routeGate = Completer<void>();
      await pumpRunScreen(tester, api: api);
      await showChip(tester);

      await tester.tap(find.text('Run it'));
      await tester.pump();
      expect(find.byKey(loading), findsOneWidget);
      await tester.tap(find.text('Run it'));
      await tester.pump();
      await tester.tap(find.text('Run it'));
      await tester.pump();
      expect(api.routeReads, [_loop.id]);

      api.routeGate!.complete();
      await pumpUntil(tester, () => followedName(tester) != null,
          describe: 'the course followed');
      expect(api.routeReads, [_loop.id]);
      await unmount(tester);
    });

    testWidgets('Start pressed while the course loads: the run starts at '
        'once and follows the course when it lands', (tester) async {
      final api = _CourseApi()..routeGate = Completer<void>();
      final store = await pumpRunScreen(tester, api: api);
      await showChip(tester);

      await tester.tap(find.text('Run it'));
      await tester.pump();
      await reachRecording(tester);
      expect(runRecordingActive.value, isTrue,
          reason: 'Start does not wait on the course read');

      api.routeGate!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await finishRecording(tester, store);
      expect(store.captured.last.routeId, _loop.id);
      await unmount(tester);
    });

    const failed =
        "Couldn't load this course. Check your connection and try again.";

    // A failed read falls back to the copy kept on the phone, which each of
    // these cases keeps in a folder of its own, empty, so no case reads a
    // course an earlier one saved.
    late Directory courseCacheDir;
    late ParkCourseCache sharedCourseCache;

    setUp(() {
      sharedCourseCache = ParkCourseCache.instance;
      courseCacheDir =
          Directory.systemTemp.createTempSync('run_screen_idle_courses_');
      ParkCourseCache.instance =
          ParkCourseCache(directory: () async => courseCacheDir);
    });

    tearDown(() {
      ParkCourseCache.instance = sharedCourseCache;
      if (courseCacheDir.existsSync()) {
        courseCacheDir.deleteSync(recursive: true);
      }
    });

    String? runNotice(WidgetTester tester) {
      final f = find.descendant(
          of: find.byKey(const ValueKey('run-notice')),
          matching: find.byType(Text));
      return f.evaluate().isEmpty ? null : tester.widget<Text>(f).data;
    }

    /// One fix a second, 4 m apart, north along the course's line from
    /// [fromM] to [toM] past its start line.
    var clock = 0;
    Future<void> runNorth(WidgetTester tester, double fromM, double toM) async {
      for (var m = fromM; m <= toM; m += 4) {
        geolocator
            .emit(_posNorth(metresNorth: m, secondsFromStart: clock++));
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();
    }

    Future<void> stopAndSave(
        WidgetTester tester, _CapturingRunStore store) async {
      await tester.runAsync(() async => runStopRequests.request());
      await pumpUntil(tester, () => store.captured.isNotEmpty,
          describe: 'the stop to save the run');
      await pumpUntil(tester, () => runSummaryShowing.value,
          describe: 'the finished summary');
    }

    testWidgets('a course that cannot be read says so with Retry, and Retry '
        'follows it', (tester) async {
      final api = _CourseApi()..routeFails = true;
      await pumpRunScreen(tester, api: api);
      await showChip(tester);

      await tester.tap(find.text('Run it'));
      await pumpUntil(tester, () => find.text(failed).evaluate().isNotEmpty,
          describe: 'the failed-load banner');
      expect(followedName(tester), isNull);
      expect(find.byKey(chip), findsOneWidget,
          reason: 'the course is still on offer');

      api.routeFails = false;
      await tester.tap(find.text('Retry'));
      await pumpUntil(tester, () => followedName(tester) != null,
          describe: 'the course followed on the retry');
      expect(api.routeReads, [_loop.id, _loop.id]);
      expect(followedName(tester), 'River loop');
      await tester.pump(kTopBannerMaxDuration);
      await unmount(tester);
    });

    testWidgets('a course that fails to load after Start says so in the '
        'run\'s notice, and the run goes on with no route', (tester) async {
      clock = 0;
      final api = _CourseApi()
        ..routeGate = Completer<void>()
        ..routeFails = true;
      final store = await pumpRunScreen(tester, api: api);
      await showChip(tester);

      await tester.tap(find.text('Run it'));
      await tester.pump();
      await reachRecording(tester);
      expect(runNotice(tester), isNull);

      api.routeGate!.complete();
      await pumpUntil(tester, () => runNotice(tester) != null,
          describe: 'the run notice');
      expect(runNotice(tester), failed);
      expect(find.text('Retry'), findsNothing,
          reason: 'a recording gets the passing notice, not a banner');
      expect(followedName(tester), isNull);

      await runNorth(tester, -30, 30);
      await stopAndSave(tester, store);
      expect(store.captured.single.routeId, isNull);
      await unmount(tester);
    });

    for (final paused in [false, true]) {
      testWidgets(
          'a course that lands ${paused ? 'while the run is paused' : 'mid-recording'} '
          'is named in the run\'s notice, and its timing starts when the '
          'runner leaves its start box', (tester) async {
        clock = 0;
        final api = _CourseApi()
          ..routeGate = Completer<void>()
          ..timed = true;
        final store = await pumpRunScreen(tester, api: api);
        await showChip(tester);

        await tester.tap(find.text('Run it'));
        await tester.pump();
        await reachRecording(tester);
        // Behind the start line, where the chip was offered.
        await runNorth(tester, -30, -22);
        if (paused) {
          await tester.tap(find.bySemanticsLabel('Pause run'));
          await tester.pump();
          expect(find.bySemanticsLabel('Resume run'), findsOneWidget);
        }
        expect(find.textContaining('Timing started'), findsNothing);

        api.routeGate!.complete();
        await pumpUntil(tester, () => runNotice(tester) != null,
            describe: 'the run notice');
        expect(runNotice(tester), 'Following River loop');
        expect(find.textContaining('Timing started'), findsNothing,
            reason: 'the runner has not left the start box');

        if (paused) {
          await tester.tap(find.bySemanticsLabel('Resume run'));
          await tester.pump();
        }
        await runNorth(tester, -18, 60);
        expect(find.text('Timing started: River 5K'), findsOneWidget);

        await stopAndSave(tester, store);
        final saved = store.captured.single;
        expect(saved.routeId, _loop.id);
        expect(saved.metadata?[cm.MetadataKeys.courseTiming], 'started');
        await unmount(tester);
      });
    }
  });

  // Issue #1662: the indoor choice is for a plain run, and for the Start
  // pressed over its line.
  group('the indoor choice', () {
    final link = find.byKey(const ValueKey('pre-run-indoors'));
    final armedLine = find.byKey(const ValueKey('pre-run-indoors-armed'));

    Future<void> armIndoor(WidgetTester tester) async {
      await pumpUntil(tester, () => link.evaluate().isNotEmpty,
          describe: 'the Running indoors? link');
      await tester.ensureVisible(link);
      await tester.pump();
      await tester.tap(link);
      await pumpUntil(tester, () => armedLine.evaluate().isNotEmpty,
          describe: 'the indoor line');
    }

    testWidgets('a workout loaded while armed drops the line and the link, '
        'and its run is a GPS run', (tester) async {
      final store = await pumpRunScreen(tester, todayWorkout: _workout);
      await pumpUntil(tester, () => _overviewReads > 0,
          describe: 'the plan read');
      await tester.pump();
      await armIndoor(tester);

      await openRunOptions(tester);
      await tester.tap(find.text("Today's workout"));
      await pumpUntil(tester,
          () => find.byType(LoadedWorkoutCard).evaluate().isNotEmpty,
          describe: 'the workout to load');
      expect(armedLine, findsNothing);
      expect(link, findsNothing,
          reason: 'a run with a workout on it is not offered as indoor');

      await reachSummary(tester, store);
      final saved = store.captured.single;
      expect(saved.metadata?[cm.MetadataKeys.planWorkoutId], _workout.id);
      expect(saved.track, isNotEmpty,
          reason: 'an indoor run would have discarded every fix');
      expect(saved.distanceMetres, greaterThan(0));
      expect(saved.metadata?[cm.MetadataKeys.indoor], isNull);
      expect(saved.metadata?[cm.MetadataKeys.indoorSource], isNull);
      await unmount(tester);
    });

    testWidgets('a race that goes live while armed is not started as an '
        'indoor run', (tester) async {
      final race = RaceController(SocialService())
        ..courseLoader = ((_, _) async => null)
        ..pingWriter = ((_) async {})
        ..userIdReader = (() => 'user-1');
      await pumpRunScreen(tester, race: race);
      await armIndoor(tester);

      race.setActiveForTest(ActiveRace(
        eventId: 'event-1',
        instanceStart: DateTime.utc(2026, 10, 13, 9),
        status: 'running',
        startedAt: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
        eventTitle: 'Club 5K',
      ));
      await tester.pump();

      await reachRecording(tester);
      expect(find.text('Start without GPS?'), findsNothing);
      expect(find.text('Indoor run: no map or GPS distance'), findsNothing);
      expect(tester.widget<LiveRunMap>(find.byType(LiveRunMap)).indoor, isFalse,
          reason: 'a race is run on its course, with GPS');
      await unmount(tester);
    });

    testWidgets('a race that goes live while armed takes the indoor line off '
        'the page, and the choice does not come back when the race goes',
        (tester) async {
      final race = RaceController(SocialService())
        ..courseLoader = ((_, _) async => null)
        ..pingWriter = ((_) async {})
        ..userIdReader = (() => 'user-1');
      await pumpRunScreen(tester, race: race);
      await armIndoor(tester);

      race.setActiveForTest(ActiveRace(
        eventId: 'event-1',
        instanceStart: DateTime.utc(2026, 10, 13, 9),
        status: 'running',
        startedAt: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
        eventTitle: 'Club 5K',
      ));
      await tester.pump();
      expect(armedLine, findsNothing);
      expect(link, findsNothing,
          reason: 'a race run is not offered as indoor');

      race.setActiveForTest(null);
      await tester.pump();
      expect(armedLine, findsNothing,
          reason: 'the race dropped the choice, so it is asked again');
      expect(link, findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a race that goes live takes the Running indoors? link off '
        'the page', (tester) async {
      final race = RaceController(SocialService())
        ..courseLoader = ((_, _) async => null)
        ..pingWriter = ((_) async {})
        ..userIdReader = (() => 'user-1');
      await pumpRunScreen(tester, race: race);
      await pumpUntil(tester, () => link.evaluate().isNotEmpty,
          describe: 'the Running indoors? link');

      race.setActiveForTest(ActiveRace(
        eventId: 'event-1',
        instanceStart: DateTime.utc(2026, 10, 13, 9),
        status: 'running',
        startedAt: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
        eventTitle: 'Club 5K',
      ));
      await tester.pump();
      expect(link, findsNothing);
      await unmount(tester);
    });

    ActiveRace armedRace() => ActiveRace(
          eventId: 'event-1',
          instanceStart: DateTime.utc(2026, 10, 13, 9),
          status: 'armed',
          startedAt: null,
          eventTitle: 'Club 5K',
        );

    testWidgets('a race armed during a recording and gone after it brings '
        'the Running indoors? link back to the idle page', (tester) async {
      final race = RaceController(SocialService())
        ..courseLoader = ((_, _) async => null)
        ..pingWriter = ((_) async {})
        ..userIdReader = (() => 'user-1');
      final store = await pumpRunScreen(tester, race: race);
      await reachRecording(tester);
      race.setActiveForTest(armedRace());
      await tester.pump();
      await finishRecording(tester, store);
      runSummaryDismissRequests.request();
      await tester.pump();
      expect(runIdleShowing.value, isTrue);
      expect(link, findsNothing, reason: 'a race is on the next run');

      race.setActiveForTest(null);
      await tester.pump();
      expect(link, findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a race gone during a recording and armed again after it '
        'takes the Running indoors? link off the idle page', (tester) async {
      final race = RaceController(SocialService())
        ..courseLoader = ((_, _) async => null)
        ..pingWriter = ((_) async {})
        ..userIdReader = (() => 'user-1');
      final store = await pumpRunScreen(tester, race: race);
      race.setActiveForTest(armedRace());
      await tester.pump();
      race.setActiveForTest(null);
      await tester.pump();
      race.setActiveForTest(armedRace());
      await tester.pump();
      expect(link, findsNothing);
      await reachRecording(tester);
      race.setActiveForTest(null);
      await tester.pump();
      await finishRecording(tester, store);
      runSummaryDismissRequests.request();
      await tester.pump();
      expect(runIdleShowing.value, isTrue);
      await pumpUntil(tester, () => link.evaluate().isNotEmpty,
          describe: 'the Running indoors? link');

      race.setActiveForTest(armedRace());
      await tester.pump();
      expect(link, findsNothing);
      await unmount(tester);
    });

    testWidgets('a workout loaded while armed and then removed leaves the '
        'link, not the indoor line', (tester) async {
      await pumpRunScreen(tester, todayWorkout: _workout);
      await pumpUntil(tester, () => _overviewReads > 0,
          describe: 'the plan read');
      await tester.pump();
      await armIndoor(tester);

      await openRunOptions(tester);
      await tester.tap(find.text("Today's workout"));
      await pumpUntil(tester,
          () => find.byType(LoadedWorkoutCard).evaluate().isNotEmpty,
          describe: 'the workout to load');
      final unload = find.byKey(const Key('runUnloadWorkout'));
      await tester.ensureVisible(unload);
      await tester.pump();
      await tester.tap(unload);
      await pumpUntil(tester, () => link.evaluate().isNotEmpty,
          describe: 'the Running indoors? link');
      expect(armedLine, findsNothing,
          reason: 'loading the workout dropped the choice');
      await unmount(tester);
    });

    testWidgets('an indoor ride, start to saved: time only, no track, no '
        'step distance and no question at Stop', (tester) async {
      final store = await pumpRunScreen(tester);
      await tester.tap(find.byKey(const ValueKey('run-idle-activity')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('run-idle-activity-cycle')));
      await tester.pumpAndSettle();
      await armIndoor(tester);
      expect(
          find.descendant(
              of: armedLine, matching: find.text('Indoor: no map, time only')),
          findsOneWidget);

      await reachRecording(tester);
      expect(find.text('Start without GPS?'), findsNothing);
      expect(tester.widget<LiveRunMap>(find.byType(LiveRunMap)).indoor, isTrue);
      await tester.pump(const Duration(seconds: 2));

      // The fixes it sends are a window's, and none is kept.
      await finishRecording(tester, store);
      expect(find.text('No distance recorded'), findsNothing,
          reason: 'the ride was chosen as indoor before Start');
      final saved = store.captured.single;
      expect(saved.metadata?[cm.MetadataKeys.activityType], 'cycle');
      expect(saved.metadata?[cm.MetadataKeys.indoor], true);
      expect(saved.metadata?[cm.MetadataKeys.indoorSource], 'chosen');
      expect(saved.metadata?[cm.MetadataKeys.distanceSource], isNull,
          reason: 'a ride has no stride, so no step distance to claim');
      expect(saved.metadata?[cm.MetadataKeys.indoorEstimated], isNull);
      expect(saved.distanceMetres, 0);
      expect(saved.track, isEmpty);
      await unmount(tester);
    });
  });
}

/// Material's 48 dp minimum interactive size, measured on the button that
/// owns [finder] (a tooltip wraps only the 40 dp visual, not the padded
/// target around it).
void expectTouchTarget(WidgetTester tester, Finder finder) {
  final button = find.ancestor(of: finder, matching: find.byType(IconButton));
  final size = tester.getSize(button.first);
  expect(size.width, greaterThanOrEqualTo(48), reason: 'target width');
  expect(size.height, greaterThanOrEqualTo(48), reason: 'target height');
}
