import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:integration_test/integration_test.dart';
import 'package:run_recorder/run_recorder.dart';

import '../../lib/local_run_store.dart';
import '../../lib/main.dart';
import '../../lib/screens/run_detail_screen.dart';
import '../../lib/screens/run_screen.dart';
import '../app_harness.dart';
import 'demo_data.dart';
import 'hero_route.dart';
import 'store_capture_kit.dart';
import 'store_screenshots_capture.dart' show pumpUntil, settle;
import 'store_selectors.dart';

// The App Preview / promo video's script (issue #1461): a run recorded on the
// live Run screen, then a finished run reviewed, played on the real app over
// the store demo account. Like store_screenshots_capture.dart it is not a
// `*_test.dart` file and runs only through `flutter drive`, from
// assets/store/record-preview.sh, which screen-records the device while it
// plays and hands the footage to assets/store/gen-app-preview.sh.
//
// The suite cannot see the recorder, so it tells the host where each scene
// starts. It prints `THREKIR_PREVIEW_READY` once the app is up, waits
// [kPreviewLeadIn] for the host to start recording, then plays the scenes and
// reports each one's start (seconds after READY) in its report data, which
// app_preview_driver.dart writes to marks.json. The cut is taken from those
// marks (assets/store/app_preview.py), so a slow build or a slow sign-in moves
// the footage, never the cut.
//
// Location is scripted, not real: a [GeolocatorPlatform] that replays the
// hero run's Central Park line (hero_route.dart) at one fix a second and an
// even 3 m/s, so the clock, the distance and the pace on screen agree with
// each other in real time. The Run screen is pushed with a recorder that
// reads only that stream, because on the Android emulator the satellite
// receiver's own fixes (the emulator's default location) would otherwise
// win the recorder's source arbitration.

/// How long the suite waits after READY before the first scene, so the host
/// has granted the runtime permissions and started the screen recorder.
const kPreviewLeadIn = Duration(seconds: 5);

/// The scripted runner's speed, metres a second (5:33/km).
const kPreviewSpeed = 3.0;

/// The scenes, in order; assets/store/preview/plan.json names the same ones.
const kPreviewScenes = ['idle', 'countdown', 'recording', 'summary', 'review'];

/// A [GeolocatorPlatform] that says yes to every permission and, once
/// [start]ed, walks [kHeroRoute] at [kPreviewSpeed], one fix a second.
class ScriptedLocation extends GeolocatorPlatform {
  final _positions = StreamController<Position>.broadcast();
  Timer? _timer;

  static Position _at(double lat, double lng, double alt, double heading) =>
      Position(
        latitude: lat,
        longitude: lng,
        timestamp: DateTime.now(),
        accuracy: 4,
        altitude: alt,
        altitudeAccuracy: 2,
        heading: heading,
        headingAccuracy: 5,
        speed: kPreviewSpeed,
        speedAccuracy: 0.5,
      );

  /// The fix [metres] along the route, interpolated between its 20 m points.
  static Position along(double metres) {
    const step = 20.0;
    final i = math.min((metres / step).floor(), kHeroRoute.length - 2);
    final f = (metres - i * step) / step;
    final (lat0, lng0, alt0) = kHeroRoute[i];
    final (lat1, lng1, alt1) = kHeroRoute[i + 1];
    final heading = (math.atan2(
                (lng1 - lng0) * math.cos(lat0 * math.pi / 180), lat1 - lat0) *
            180 /
            math.pi +
        360) %
        360;
    return _at(lat0 + (lat1 - lat0) * f, lng0 + (lng1 - lng0) * f,
        alt0 + (alt1 - alt0) * f, heading);
  }

  void start() {
    var t = 0;
    _positions.add(along(0));
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      t++;
      _positions.add(along(t * kPreviewSpeed));
    });
  }

  void stop() => _timer?.cancel();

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
  Future<Position?> getLastKnownPosition(
          {bool forceLocationManager = false}) async =>
      along(0);

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) async =>
      along(0);

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      _positions.stream;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Every frame drawn as it would be for a person, since the screen
  // recorder films whatever the device shows.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('play the App Preview script', (tester) async {
    final location = ScriptedLocation();
    GeolocatorPlatform.instance = location;

    final runs = demoRuns(DateTime.now());
    final seeded = LocalRunStore();
    await seeded.init();
    for (final run in runs) {
      await seeded.save(run);
    }
    await seeded.debugWritesSettled();

    await launchApp(onboarded: true);
    await pumpUntilFound(tester, StoreSelectors.shell,
        describe: 'the cold launch to reach the Home shell');
    final app = tester.widget<RunApp>(find.byType(RunApp));
    final api = app.apiClient;
    if (api == null) {
      fail('the app started without a Supabase client: pass SUPABASE_URL and '
          'SUPABASE_ANON_KEY for the local stack as --dart-define');
    }
    await pumpUntil(tester, () => api.userId != null,
        describe: 'the dev auto-login to sign in as $kDemoEmail');
    unawaited(app.syncService.triggerSync('manual'));
    await pumpUntil(tester, () => runs.every((r) => app.runStore.isSynced(r.id)),
        describe: 'the ${runs.length} seeded runs to reach the server');
    // The one-time Android battery hint and "allow all the time" location
    // nudge would stop START short of the countdown (the script grants fine
    // location only); a runner who has recorded before has met both.
    await app.preferences.setBatteryOptHintShown();
    await app.preferences.setBackgroundLocationNudgeDismissed(true);
    themeModeNotifier.value = ThemeMode.dark;

    final navigator = tester.state<NavigatorState>(find
        .descendant(of: find.byType(MaterialApp), matching: find.byType(Navigator))
        .first);
    final l10n = l10nOf(tester, StoreSelectors.shell);

    navigator.push(MaterialPageRoute<void>(
        builder: (_) => RunScreen(
              apiClient: app.apiClient,
              runStore: app.runStore,
              routeStore: app.routeStore,
              preferences: app.preferences,
              audioCues: app.audioCues,
              settingsSync: app.settingsSync,
              social: app.social,
              raceController: app.raceController,
              training: app.training,
              heartRate: app.heartRate,
              treadmill: app.treadmill,
              recorderFactory: RunRecorder.new,
            )));
    final start = find.text(l10n.runStart);
    await pumpUntilFound(tester, start, describe: 'the Run screen to offer START');
    await settle(tester, const Duration(seconds: 2));

    final clock = Stopwatch();
    final marks = <String, double>{};
    void mark(String scene) =>
        marks[scene] = clock.elapsedMilliseconds / 1000.0;

    // ignore: avoid_print
    print('THREKIR_PREVIEW_READY');
    clock.start();
    await settle(tester, kPreviewLeadIn);

    mark('idle');
    await settle(tester, const Duration(seconds: 3));

    mark('countdown');
    await tester.tap(start);
    await pumpUntilFound(
        tester,
        find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'HoldToStopButton'),
        describe: 'the countdown to hand over to the recording',
        timeout: const Duration(seconds: 20));

    mark('recording');
    location.start();
    await settle(tester, const Duration(seconds: 12));

    // A real hold, so the footage shows the ring filling.
    final stopButton = find
        .byWidgetPredicate((w) => w.runtimeType.toString() == 'HoldToStopButton')
        .hitTestable();
    final hold = await tester.startGesture(tester.getCenter(stopButton));
    await settle(tester, HoldToStopButton.holdDuration + const Duration(milliseconds: 400));
    await hold.up();
    location.stop();
    await pumpUntil(tester, () => !runRecordingActive.value && runSummaryShowing.value,
        describe: 'the finished run to show its summary');

    mark('summary');
    await settle(tester, const Duration(seconds: 5));

    // The review is the demo account's Central Park run, the one the
    // screenshots analyse: a run of a few seconds has no splits to show.
    final hero = (await app.runStore.runById(kHeroRunId)) ??
        runs.firstWhere((r) => r.id == kHeroRunId);
    navigator.push(MaterialPageRoute<void>(
        builder: (_) => StoreSelectors.runDetail(app, hero)));
    await pumpUntilFound(tester, StoreSelectors.runDetailReady,
        describe: 'the hero run detail to load');
    mark('review');
    await settle(tester, const Duration(seconds: 2));
    final position =
        tester.state<ScrollableState>(verticalListOf(RunDetailScreen)).position;
    while (StoreSelectors.splitsTitle.evaluate().isEmpty &&
        position.pixels < position.maxScrollExtent) {
      final to = math.min(position.pixels + 420, position.maxScrollExtent);
      unawaited(position.animateTo(to,
          duration: const Duration(milliseconds: 900), curve: Curves.easeInOut));
      await settle(tester, const Duration(milliseconds: 1000));
    }
    if (StoreSelectors.splitsTitle.evaluate().isEmpty) {
      fail('the hero run detail scrolled to its end without building Splits');
    }
    await Scrollable.ensureVisible(StoreSelectors.splitsTitle.evaluate().first,
        alignment: 0.05,
        duration: const Duration(milliseconds: 1200),
        curve: Curves.easeInOut);
    await settle(tester, const Duration(seconds: 6));
    mark('end');

    binding.reportData = {'preview_marks': marks};
  });
}
