import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:core_models/core_models.dart' as cm;
import 'package:core_models/core_models.dart' show DistanceUnit;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:run_recorder/run_recorder.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme;
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import '../lib/audio_cues.dart';
import '../lib/ble_heart_rate.dart';
import '../lib/ble_treadmill.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/orphaned_recording.dart';
import '../lib/preferences.dart';
import '../lib/race_controller.dart';
import '../lib/run_haptics_bridge.dart';
import '../lib/screens/run_screen.dart';
import '../lib/widgets/collapsible_panel.dart';
import '../lib/widgets/next_turn_pill.dart';
import '../lib/widgets/route_picker_sheet.dart';
import '../lib/widgets/workout_execution_band.dart';
import '../lib/social_service.dart';
import '../lib/training_service.dart';
import 'pre_run_dialogs.dart';
import 'pump_until.dart';
import 'supabase_test_init.dart';

/// Drives the REAL RunScreen and the REAL recorder round a followed loop
/// (issue #1636 § 2, § 7, § 8, § 9): what the top chip, the off-route banner,
/// the notice slot and the voice say on the way to the route, on it, off it,
/// back on it, at its end and on a second lap, and that none of it is pushed
/// out of sight at large text or under a workout band.
///
/// Set `RF_RENDER_DIR` to have each state written there as a PNG.

class _NoPlanTraining extends TrainingService {
  @override
  Future<ActivePlanOverview?> fetchActiveOverview() async => null;

  @override
  Future<ActivePlanOverview?> savedActiveOverview() async => null;

  @override
  Future<cm.TrainingPlanRow?> fetchPlanForWorkout(cm.PlanWorkoutRow wo) async =>
      null;
}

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

/// What the cue queue would speak, worded at the moment it is handed over.
class _SpyAudioCues extends AudioCues {
  final List<String> route = [];

  /// Cues held behind a long line already being spoken, when [busy].
  bool busy = false;
  final List<String? Function()> waiting = [];

  /// What the cues held would say now that their turn has come.
  List<String> speakWaiting() {
    final said = [for (final c in waiting) ?c()];
    waiting.clear();
    return said;
  }

  @override
  Future<void> announceRouteCue(
    String? Function() compose, {
    Duration keepFor = const Duration(seconds: 20),
  }) async {
    if (busy) {
      waiting.add(compose);
      return;
    }
    final text = compose();
    if (text != null) route.add(text);
  }

  @override
  Future<void> announceGuidedCue(String text) async {}

  @override
  Future<void> announceStart() async {}

  @override
  Future<void> announceSplit({
    required int distanceTicks,
    required double? paceSecondsPerKm,
    required DistanceUnit unit,
    bool useSpeed = false,
    double tickIntervalMetres = 1000,
    double? averagePaceSecondsPerKm,
    String paceMode = SplitPaceMode.split,
  }) async {}

  @override
  Future<void> announceWorkoutStepTransition(
      WorkoutStep step, DistanceUnit unit) async {}

  @override
  Future<void> announceFinish({
    required double distanceMetres,
    required Duration elapsed,
    required DistanceUnit unit,
  }) async {}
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
  Future<void> saveInProgressRoute(String runId, cm.Route route) async {}

  @override
  Future<void> clearInProgress() async {}
}

const _lat = 47.37;
const _lng = 8.54;
const _metrePerDegLng = 111320 * 0.6773;

Position _posAt(double east, double north, int second, {double accuracy = 5}) =>
    Position(
      longitude: _lng + east / _metrePerDegLng,
      latitude: _lat + north / 111320,
      timestamp: DateTime(2026, 4, 10, 10).add(Duration(seconds: second)),
      accuracy: accuracy,
      altitude: 400,
      altitudeAccuracy: 2,
      heading: 90,
      headingAccuracy: 5,
      speed: 4,
      speedAccuracy: 1,
    );

cm.Waypoint _wp(double east, double north) => cm.Waypoint(
    lat: _lat + north / 111320, lng: _lng + east / _metrePerDegLng);

/// A 1.2 km square, closed: east, north, west, and south to the start.
final _loop = cm.Route(
  id: 'loop',
  userId: 'u1',
  name: 'Park loop',
  distanceMetres: 1200,
  isPublic: false,
  waypoints: [_wp(0, 0), _wp(300, 0), _wp(300, 300), _wp(0, 300), _wp(0, 0)],
);

/// A straight 1 km eastward, 200 m south of the loop's first side.
final _lane = cm.Route(
  id: 'lane',
  userId: 'u1',
  name: 'South lane',
  distanceMetres: 1000,
  isPublic: false,
  waypoints: [_wp(0, -200), _wp(500, -200), _wp(1000, -200)],
);

final _workout = cm.PlanWorkoutRow(
  id: 'wo-route',
  weekId: 'wk-1',
  scheduledDate: DateTime(2026, 10, 18),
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

void main() {
  late _FakeGeolocatorPlatform geolocator;
  late Directory runsDir;
  late List<String> haptics;
  bool supabaseReady = false;
  final renderDir = Platform.environment['RF_RENDER_DIR'];
  final boundary = GlobalKey();
  final textScale = ValueNotifier<double>(1);

  final mocked = <String>[];
  void mockMethodChannel(
      String name, Future<Object?> Function(MethodCall) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannel(name), handler);
    mocked.add(name);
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
    // The app's own font and icons, so a render reads as the phone would
    // show it and widths are the real ones.
    for (final family in ['Manrope', 'packages/ui_kit/Manrope']) {
      final loader = FontLoader(family);
      for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
        loader.addFont(
            rootBundle.load('packages/ui_kit/fonts/Manrope-$weight.ttf'));
      }
      await loader.load();
    }
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    final icons = File('$flutterRoot/bin/cache/artifacts/material_fonts/'
        'MaterialIcons-Regular.otf');
    if (flutterRoot != null && icons.existsSync()) {
      await (FontLoader('MaterialIcons')
            ..addFont(Future.value(ByteData.view(icons.readAsBytesSync().buffer))))
          .load();
    }
  });

  setUp(() async {
    geolocator = _FakeGeolocatorPlatform();
    GeolocatorPlatform.instance = geolocator;
    WakelockPlusPlatformInterface.instance = _NoOpWakelock();
    haptics = [];
    textScale.value = 1;
    mockMethodChannel('flutter.baseflow.com/permissions/methods', (call) async {
      if (call.arguments is List) {
        return {for (final p in (call.arguments as List)) p: 1};
      }
      return 1;
    });
    mockMethodChannel('flutter_tts', (call) async => 1);
    mockMethodChannel('run_app/run_notification', (call) async => null);
    mockMethodChannel(RunHapticsBridge.channelName, (call) async {
      haptics.add(call.arguments as String);
      return null;
    });
    mockMethodChannel('step_count', (call) async => null);
    mockMethodChannel('step_detection', (call) async => null);
    runsDir = Directory.systemTemp.createTempSync('run_screen_route_follow_');
  });

  tearDown(() async {
    for (final name in mocked) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(name), null);
    }
    mocked.clear();
    // A screen a failed test left recording hands its run on; the next test's
    // screen would open on the resume prompt.
    orphanedRecording.value = null;
    await geolocator.dispose();
    if (runsDir.existsSync()) runsDir.deleteSync(recursive: true);
  });

  late _CapturingRunStore runStore;
  late Preferences preferences;

  Future<_SpyAudioCues> pumpRunScreen(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    bool workout = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = preferences = Preferences();
    await prefs.init();
    await markPreRunDialogsSeen(prefs);
    runStore = _CapturingRunStore();
    await runStore.init(overrideDirectory: runsDir);
    final social = SocialService();
    final cues = _SpyAudioCues();
    await tester.pumpWidget(RepaintBoundary(
      key: boundary,
      child: ValueListenableBuilder<double>(
        valueListenable: textScale,
        builder: (context, scale, _) => MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: RunScreen(
            apiClient: null,
            runStore: runStore,
            routeStore: LocalRouteStore()
              ..debugSeed([_loop, _lane], dir: runsDir),
            preferences: prefs,
            audioCues: cues,
            social: social,
            raceController: RaceController(social),
            training: _NoPlanTraining(),
            heartRate: BleHeartRate(),
            treadmill: BleTreadmill(),
            initialRoute: _loop,
            initialWorkout: workout ? _workout : null,
            liveCourseLookup: (id) async => null,
            liveCourseNearbyLookup: (lat, lng) async => const [],
          ),
        ),
      ),
    ));
    await tester.pump();
    return cues;
  }

  Future<void> startRecording(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('run-idle-start')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    tester.takeException();
  }

  var clock = 0;
  setUp(() => clock = 0);

  /// One fix every second, 4 m apart, through each (east, north) point.
  Future<void> runThrough(WidgetTester tester, List<(double, double)> points,
      {double accuracy = 5}) async {
    for (var k = 0; k + 1 < points.length; k++) {
      final (e0, n0) = points[k];
      final (e1, n1) = points[k + 1];
      final d = Offset(e1 - e0, n1 - n0).distance;
      final steps = (d / 4).ceil().clamp(1, 1000);
      for (var j = k == 0 ? 0 : 1; j <= steps; j++) {
        final f = j / steps;
        geolocator.emit(_posAt(e0 + (e1 - e0) * f, n0 + (n1 - n0) * f, clock++,
            accuracy: accuracy));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }
    tester.takeException();
  }

  Future<void> unmount(WidgetTester tester) async {
    tester.takeException();
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    tester.takeException();
  }

  const chipKey = ValueKey('run-top-chip');
  const offRouteKey = ValueKey('next-turn-pill-off-route');
  const noticeKey = ValueKey('run-notice');

  String? chipLabel(WidgetTester tester) {
    final f = find.byKey(const ValueKey('run-top-chip-label'));
    return f.evaluate().isEmpty ? null : tester.widget<Text>(f).data;
  }

  String? chipHint(WidgetTester tester) {
    final f = find.byKey(const ValueKey('run-top-chip-hint'));
    return f.evaluate().isEmpty ? null : tester.widget<Text>(f).data;
  }

  String? notice(WidgetTester tester) {
    final f = find.descendant(
        of: find.byKey(noticeKey), matching: find.byType(Text));
    return f.evaluate().isEmpty ? null : tester.widget<Text>(f).data;
  }

  /// Everything the route puts at the top of the map is on the screen, above
  /// the stats panel, and neither covers the other.
  void expectInSight(WidgetTester tester, String state, {bool chip = true}) {
    final screen = tester.getRect(find.byType(RunScreen));
    final panel = tester.getRect(find.byType(CollapsiblePanel));
    final rects = <String, Rect>{
      for (final (name, key) in [
        if (chip) ('chip', chipKey),
        ('way back', offRouteKey),
        ('notice', noticeKey),
      ])
        if (find.byKey(key).evaluate().isNotEmpty)
          name: tester.getRect(find.byKey(key)),
    };
    for (final e in rects.entries) {
      final where = '$state: the ${e.key} at ${e.value}';
      expect(e.value.top, greaterThanOrEqualTo(screen.top), reason: where);
      expect(e.value.left, greaterThanOrEqualTo(screen.left), reason: where);
      expect(e.value.right, lessThanOrEqualTo(screen.right), reason: where);
      // On a phone on its side the panel stands beside the map.
      if (panel.left > 0) {
        expect(e.value.right, lessThanOrEqualTo(panel.left + 0.5),
            reason: '$where is under the stats panel at $panel');
      } else {
        expect(e.value.bottom, lessThanOrEqualTo(panel.top + 0.5),
            reason: '$where is under the stats panel at $panel');
      }
      for (final other in rects.entries) {
        if (other.key == e.key) continue;
        expect(e.value.overlaps(other.value), isFalse,
            reason: '$where covers the ${other.key}');
      }
    }
  }

  /// Checks [state] at each text scale and writes a PNG of each.
  Future<void> look(WidgetTester tester, String state,
      {List<double> scales = const [1, 1.5], bool chip = true}) async {
    for (final scale in scales) {
      textScale.value = scale;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      tester.takeException();
      expectInSight(tester, '$state at ${scale}x text', chip: chip);
      if (renderDir == null) continue;
      final size = tester.view.physicalSize;
      final name = '${state}_${size.width.round()}x${size.height.round()}'
          '_${scale}x.png';
      await tester.runAsync(() async {
        final render = boundary.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final image = await render.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        Directory(renderDir).createSync(recursive: true);
        File('$renderDir/$name').writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }
    textScale.value = 1;
    await tester.pump();
  }

  testWidgets(
      'round a followed loop: on the way to it, on it, off it and back, to '
      'its end and into a second lap, the chip, the banner, the notice and '
      'the voice say what is true', (tester) async {
    final cues = await pumpRunScreen(tester);
    await startRecording(tester);

    // 100 m short of the start, walking to it. Not joined: the chip says how
    // far the route is, there is no "to go", and nothing warns.
    await runThrough(tester, [(-60, -80), (-45, -60)]);
    expect(chipLabel(tester), matches(RegExp(r'^\d+ m to the route$')));
    expect(chipHint(tester), isNull);
    expect(find.byKey(offRouteKey), findsNothing);
    expect(cues.route, isEmpty);
    expect(haptics, isEmpty);
    await look(tester, 'approaching');

    // Onto the line at its start and 150 m along the first side.
    await runThrough(tester, [(-45, -60), (0, 0), (150, 0)]);
    expect(chipLabel(tester), '1.05 km to go');
    expect(chipHint(tester), isNull);
    expect(cues.route, ['In 300 metres, turn left'],
        reason: 'the first corner, announced on joining 300 m from it');
    await look(tester, 'following');

    // Off it to the south. The banner points the way back, the chip says how
    // far the route is and what is left from there, and the voice says which
    // way it is, with a buzz.
    cues.route.clear();
    await runThrough(tester, [(150, 0), (150, -120)]);
    expect(find.byKey(offRouteKey), findsOneWidget);
    expect(find.byKey(const ValueKey('next-turn-way-back')), findsOneWidget);
    expect(find.text('120 m back'), findsOneWidget);
    expect(chipLabel(tester), '120 m to the route');
    expect(chipHint(tester), 'then 1.05 km to go');
    expect(cues.route, ['Off route. The route is 40 metres behind you.']);
    expect(haptics, ['pace_speed_up']);
    await look(tester, 'off_route');

    // Back to where it was left: said once, shown in the notice slot.
    cues.route.clear();
    await runThrough(tester, [(150, -120), (150, 0)]);
    expect(find.byKey(offRouteKey), findsNothing);
    expect(cues.route.first, 'Back on route');
    expect(notice(tester), 'Back on route');
    expect(chipLabel(tester), matches(RegExp(r'^1\.0\d km to go$')));
    await look(tester, 'back_on_route');

    // Round the other three corners to the end of the loop.
    cues.route.clear();
    await runThrough(
        tester, [(150, 0), (300, 0), (300, 300), (0, 300), (0, 0)]);
    expect(
        cues.route.where((c) => c == 'Turn left'), hasLength(3),
        reason: 'each corner is said at the corner: ${cues.route}');
    expect(cues.route.last, 'Route complete');
    expect(cues.route.where((c) => c == 'Route complete'), hasLength(1));
    expect(notice(tester), 'Route complete');
    expect(find.byKey(chipKey), findsNothing,
        reason: 'complete: "to go" has retired');
    expect(find.byKey(offRouteKey), findsNothing);
    await look(tester, 'complete');

    // On into a second lap: the chip counts it, and its turns are new cues.
    cues.route.clear();
    await runThrough(tester, [(0, 0), (180, 0)]);
    expect(chipLabel(tester), 'Lap 2, 1.02 km to go');
    expect(cues.route, ['In 200 metres, turn left', 'In 120 metres, turn left']);
    await look(tester, 'lap_2');

    await holdFinish(tester);
    await unmount(tester);
  });

  testWidgets(
      'under tree cover "to go" keeps coming down and says it is an '
      'estimate; weak from the first steps, it says it is on hold',
      (tester) async {
    await pumpRunScreen(tester);
    await startRecording(tester);
    await runThrough(tester, [(0, 0), (100, 0)]);
    expect(chipLabel(tester), '1.10 km to go');

    // 30 m fixes: counted for distance, not trusted for position.
    await runThrough(tester, [(100, 0), (200, 0)], accuracy: 30);
    final estimated =
        RegExp(r'^About (\d\.\d\d) km to go$').firstMatch(chipLabel(tester)!);
    expect(estimated, isNotNull, reason: chipLabel(tester));
    expect(double.parse(estimated!.group(1)!), lessThan(1.08),
        reason: 'it came down by the distance credited');
    expect(chipHint(tester), isNull);
    await look(tester, 'estimated');
    await holdFinish(tester);
    await unmount(tester);

    await pumpRunScreen(tester);
    await startRecording(tester);
    await runThrough(tester, [(0, 0), (8, 0)]);
    await runThrough(tester, [(8, 0), (120, 0)], accuracy: 30);
    expect(chipLabel(tester), '1.19 km to go');
    expect(chipHint(tester), 'On hold: weak GPS');
    await look(tester, 'held');
    await holdFinish(tester);
    await unmount(tester);
  });

  testWidgets(
      'the chip opens the route\'s options: turn cues off, another route, '
      'none at all, with the recording untouched', (tester) async {
    final cues = await pumpRunScreen(tester);
    await startRecording(tester);
    await runThrough(tester, [(0, 0), (100, 0)]);

    Future<void> openOptions() async {
      final at = find.byKey(chipKey).evaluate().isEmpty
          ? find.byKey(const ValueKey('run-route-options'))
          : find.byKey(chipKey);
      await tester.tap(at);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> closeSheet() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    // Turn cues off: the corner at 300 m is passed without a word.
    await openOptions();
    expect(find.text('Park loop'), findsOneWidget);
    expect(preferences.turnByTurnCues, isTrue);
    await tester.tap(find.byKey(const ValueKey('followed-route-turn-cues')));
    await tester.pump();
    expect(preferences.turnByTurnCues, isFalse);
    await tester.binding.handlePopRoute();
    await closeSheet();
    cues.route.clear();
    await runThrough(tester, [(100, 0), (300, 0), (300, 60)]);
    expect(cues.route, isEmpty);

    // None: the chip goes, the runner is told, and wandering off the old
    // line warns of nothing.
    await openOptions();
    await tester.tap(find.byKey(const ValueKey('followed-route-stop')));
    await closeSheet();
    expect(notice(tester), 'No longer following a route');
    expect(find.byKey(chipKey), findsNothing);
    await runThrough(tester, [(300, 60), (400, 60)]);
    expect(find.byKey(offRouteKey), findsNothing);
    expect(cues.route, isEmpty);

    // Another one, from the button left in the chip's place. It is joined
    // afresh: no "to go" and no warning until the runner reaches it.
    await openOptions();
    await tester.tap(find.text('South lane'));
    await closeSheet();
    await runThrough(tester, [(400, 60), (400, 40)]);
    expect(notice(tester), 'Following South lane');
    expect(chipLabel(tester), '240 m to the route');
    expect(find.byKey(offRouteKey), findsNothing);
    await runThrough(tester, [(400, 40), (400, -200), (500, -200)]);
    expect(chipLabel(tester), '0.50 km to go');

    await holdFinish(tester);
    final run = runStore.captured.single;
    expect(run.routeId, 'lane');
    expect(run.distanceMetres, greaterThan(700),
        reason: 'one run throughout');
    await unmount(tester);
  });

  Future<void> choose(WidgetTester tester, Finder row) async {
    final chip = find.byKey(chipKey);
    await tester.tap(chip.evaluate().isEmpty
        ? find.byKey(const ValueKey('run-route-options'))
        : chip);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(row);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets(
      'a cue still waiting to be spoken is dropped with its route, and at '
      'Stop', (tester) async {
    final cues = await pumpRunScreen(tester);
    await startRecording(tester);
    final stop = find.byKey(const ValueKey('followed-route-stop'));
    cues.busy = true;

    // A turn and an off-route warning, each true while the loop is followed.
    await runThrough(tester, [(0, 0), (190, 0)]);
    expect(cues.waiting, isNotEmpty);
    expect([for (final c in cues.waiting) ?c()], isNotEmpty);
    await choose(tester, stop);
    expect(cues.speakWaiting(), isEmpty, reason: 'the turn of a dropped route');

    await tester.tap(find.byKey(const ValueKey('run-route-options')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Park loop'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await runThrough(tester, [(190, 0), (240, 0), (240, -60), (240, 0)]);
    expect([for (final c in cues.waiting) ?c()], contains('Back on route'));
    await choose(tester, stop);
    expect(cues.speakWaiting(), isEmpty,
        reason: 'back on a route no longer followed');

    await tester.tap(find.byKey(const ValueKey('run-route-options')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Park loop'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await runThrough(tester, [(240, 0), (180, 0), (240, 0), (240, -60)]);
    expect([for (final c in cues.waiting) ?c()], isNotEmpty);
    await holdFinish(tester);
    expect(cues.speakWaiting(), isEmpty, reason: 'the run is over');
    await unmount(tester);
  });

  testWidgets('picking the route already followed changes nothing mid-run',
      (tester) async {
    final cues = await pumpRunScreen(tester);
    await startRecording(tester);
    await runThrough(tester,
        [(0, 0), (300, 0), (300, 300), (0, 300), (0, 0), (180, 0)]);
    expect(chipLabel(tester), 'Lap 2, 1.02 km to go');
    cues.route.clear();

    await choose(tester, find.byKey(const ValueKey('followed-route-change')));
    // The sheet's own row for the route already chosen does not answer a tap,
    // so the answer is given for it: an equal copy, as a refreshed library
    // hands over.
    Navigator.of(tester.element(find.byType(RoutePickerSheet)))
        .pop<RoutePick>(RoutePicked(_loop.copyWith()));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
    await runThrough(tester, [(180, 0), (200, 0)]);
    expect(chipLabel(tester), 'Lap 2, 1.00 km to go');
    expect(cues.route, isEmpty, reason: 'nothing is said again');
    expect(notice(tester), isNot('Following Park loop'));

    await holdFinish(tester);
    await unmount(tester);
  });

  for (final (shape, size) in const [
    ('portrait', Size(320, 640)),
    ('landscape', Size(640, 320)),
  ]) {
    testWidgets(
        'off the route at 2x text with a workout band, the way back is whole '
        'on a small phone in $shape and cannot be scrolled away',
        (tester) async {
      await pumpRunScreen(tester, size: size, workout: true);
      await startRecording(tester);
      expect(find.byType(WorkoutExecutionBand), findsOneWidget);
      await runThrough(tester, [(0, 0), (150, 0), (150, -120)]);
      textScale.value = 2;
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();

      final pill = find.byKey(offRouteKey);
      final column = find.byKey(const ValueKey('run-top-overlay'));
      void whole() {
        final p = tester.getRect(pill);
        final c = tester.getRect(column);
        expect(p.top, greaterThanOrEqualTo(c.top), reason: '$p in $c');
        expect(p.bottom, lessThanOrEqualTo(c.bottom + 0.5),
            reason: '$p in $c');
        expect(p.left, greaterThanOrEqualTo(0));
        expect(p.right, lessThanOrEqualTo(size.width));
        expect(pill.hitTestable(), findsOneWidget);
        expect(find.byKey(const ValueKey('next-turn-way-back')),
            findsOneWidget);
        expect(p.height, lessThanOrEqualTo(
            NextTurnPill.heightOf(tester.element(pill)) + 0.5));
      }

      whole();
      final before = tester.getRect(pill);
      final band = tester.getRect(find.byType(WorkoutExecutionBand)).top;
      await tester.drag(column, const Offset(0, -400));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.getRect(find.byType(WorkoutExecutionBand)).top,
          lessThan(band),
          reason: 'the rest of the column scrolled');
      expect(tester.getRect(pill), before);
      whole();
      await look(tester, 'way_back_$shape', scales: const [2], chip: false);

      await holdFinish(tester);
      await unmount(tester);
    });
  }

  testWidgets(
      'on a 320 dp phone at 2x text with a workout band showing, the '
      'off-route warning is above the band, and off the warning the chip is '
      'in sight',
      (tester) async {
    await pumpRunScreen(tester, size: const Size(320, 640), workout: true);
    await startRecording(tester);
    expect(find.byType(WorkoutExecutionBand), findsOneWidget);

    await runThrough(tester, [(-60, -80), (-45, -60)]);
    await look(tester, 'band_approaching', scales: const [2]);

    await runThrough(tester, [(-45, -60), (0, 0), (150, 0), (150, -120)]);
    textScale.value = 2;
    await tester.pump();
    final banner = tester.getRect(find.byKey(offRouteKey));
    final band = tester.getRect(find.byType(WorkoutExecutionBand));
    expect(banner.bottom, lessThanOrEqualTo(band.top),
        reason: 'the warning is the first thing in the column');
    // The warning takes the room there is, and it names the same distance the
    // chip does; the chip is a scroll away until the runner is back.
    await look(tester, 'band_off_route', scales: const [2], chip: false);

    await runThrough(tester, [(150, -120), (150, 0), (200, 0)]);
    await look(tester, 'band_following', scales: const [2]);

    await holdFinish(tester);
    await unmount(tester);
  });
}
