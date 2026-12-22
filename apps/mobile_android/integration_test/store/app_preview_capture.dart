import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:run_recorder/run_recorder.dart';

import '../../lib/local_run_store.dart';
import '../../lib/main.dart';
import '../../lib/screens/run_detail_screen.dart';
import '../../lib/screens/run_screen.dart';
import '../app_harness.dart';
import 'demo_data.dart';
import 'scripted_location.dart';
import 'store_capture_kit.dart';
import 'store_screenshots_capture.dart' show pumpUntil, pumpUntilSeedPushed, settle;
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
// Location is scripted, not real: the store captures' [ScriptedLocation]
// (scripted_location.dart) replays the hero run's Central Park line at one
// fix a second and an even 3 m/s from the recording scene on, so the clock,
// the distance and the pace on screen agree with each other in real time. The Run screen is pushed with a recorder that
// reads only that stream, because on the Android emulator the satellite
// receiver's own fixes (the emulator's default location) would otherwise
// win the recorder's source arbitration.

/// How long the suite waits after READY before the first scene, so the host
/// has granted the runtime permissions and started the screen recorder.
const kPreviewLeadIn = Duration(seconds: 5);

/// The scenes, in order; assets/store/preview/plan.json names the same ones.
const kPreviewScenes = ['idle', 'countdown', 'recording', 'summary', 'review'];

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Every frame drawn as it would be for a person, since the screen
  // recorder films whatever the device shows.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('play the App Preview script', (tester) async {
    final location = ScriptedLocation(startOnListen: false);
    ScriptedLocation.install(location);
    if (Platform.isIOS) StoreNotificationsGranted.install();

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
    await pumpUntilSeedPushed(tester, app, [for (final r in runs) r.id]);
    // The script grants fine location only; a runner who has recorded
    // before has dismissed the idle page's battery and "allow all the time"
    // reminders, so the clip opens without the warning line.
    await app.preferences.setPreRunLimitDismissed('batteryOptimisation', true);
    await app.preferences
        .setPreRunLimitDismissed('backgroundLocation', true);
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
    // The ring fills on the button's frame ticker, so on a slow emulator a
    // hold timed by the wall clock can end short of it and the run never
    // stops. Hold until the recording has ended instead, then let go.
    final hold = await tester.startGesture(tester.getCenter(stopButton));
    final dialog = find.byType(AlertDialog);
    await settle(tester, HoldToStopButton.holdDuration);
    await pumpUntil(
        tester, () => !runRecordingActive.value || dialog.evaluate().isNotEmpty,
        describe: 'the held Stop to end the recording',
        timeout: const Duration(seconds: 20));
    await hold.up();
    location.stop();
    if (dialog.evaluate().isNotEmpty) {
      final words = find
          .descendant(of: dialog, matching: find.byType(Text))
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .join(' / ');
      fail('stopping the run opened a dialog instead of its summary: $words');
    }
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
