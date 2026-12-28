import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart' show GeolocatorPlatform;
import 'package:integration_test/integration_test.dart';
import 'package:permission_handler/permission_handler.dart';
// ignore: depend_on_referenced_packages
import 'package:permission_handler_platform_interface/permission_handler_platform_interface.dart'
    show PermissionHandlerPlatform;

import '../../lib/local_routine_store.dart';
import '../../lib/local_run_store.dart';
import '../../lib/main.dart';
import '../../lib/orphaned_recording.dart';
import '../../lib/screens/club_detail_screen.dart';
import '../../lib/screens/park_course_board_screen.dart';
import '../../lib/screens/plan_detail_screen.dart';
import '../../lib/screens/progress_screen.dart';
import '../../lib/screens/run_detail_screen.dart';
import '../../lib/screens/today_screen.dart';
import '../../lib/widgets/disclosure_section.dart';
import '../app_harness.dart';
import 'demo_data.dart';
import 'scripted_location.dart';
import 'store_capture_kit.dart';
import 'store_numbers.dart';
import 'store_selectors.dart';

// The store-listing screenshots, captured from the real app on seeded demo
// data (issue #1375). Not a `*_test.dart` file on purpose: it signs in to a
// seeded local Supabase stack that the `mobile-android-e2e` job does not
// start, so `flutter test integration_test` must not load it. It runs only
// through `flutter drive` from `.github/workflows/store-screenshots.yml`:
//
//   bash assets/store/capture.sh <device-id> <output dir>
//
// which runs `flutter drive` in profile mode on the Android emulator and in
// debug on an iOS simulator (which cannot run a profile build), with the
// dart-defines for the local stack listed there.
//
// The app signs itself in through its own dev auto-login, which only fires
// against a loopback SUPABASE_URL (dev_auto_login.dart). The account, its
// plan and its coach thread come from assets/store/demo/store_demo_seed.sql;
// the runs are written into the device's run store here, before launch,
// because their tracks are files the SQL cannot seed. The app pushes them on
// sign-in and the server links each to its plan session, so the capture
// waits for both before it photographs anything. WEB_BASE_URL points at
// a loopback port where nothing listens, so the capability read the coach
// makes fails closed instead of reaching production.
//
// Each capture is named for what assets/store/panels.json crops from it
// (run-zones, run-splits, run-pacing, progress, plan, coach, session-plan,
// gym-routine, club, park-course, live-run) and is the
// pushed screen's own layer rather than a platform screenshot
// (store_capture_kit.dart), so the Android emulator and the iOS simulator
// produce the same files: the PNGs, bounds.json (where each section sits)
// and numbers.json (what the screens say, store_numbers.dart). The run
// detail is laid out 320 dp wide and Progress 360 at the panel's pixel ratio;
// the plan and the coach keep the device's width. The run captures and the
// coach are dark, the predictor and the plan light, as their panels are.

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('capture the store listing screens', (tester) async {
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
    final onDevice = app.runStore.summaryRuns.length;
    if (onDevice != runs.length) {
      fail('the device holds $onDevice runs where ${runs.length} were seeded: '
          'every count on Today and Progress would be off');
    }

    final l10n = l10nOf(tester, StoreSelectors.shell);
    themeModeNotifier.value = ThemeMode.dark;
    await pumpUntilFound(tester, StoreSelectors.todayHeroPlanDay,
        describe: 'Today to draw the plan day in its hero');
    // The progress card closes the page, below the demo club's upcoming
    // event, so the list only builds it once scrolled to; then back to the
    // top, where the missed-session prompt below is drawn.
    final todayList = verticalListOf(TodayScreen);
    await scrollUntilBuilt(tester, todayList, StoreSelectors.todayProgressSummary);
    tester.state<ScrollableState>(todayList).position.jumpTo(0);
    await tester.pump();
    // The plan panel's week grid ticks a session only once the server has
    // linked its run, which Today shows by dropping its "missed" prompt.
    await pumpUntil(tester, () => StoreSelectors.todayMissedPrompt.evaluate().isEmpty,
        describe: 'Today to re-read the plan once the server linked the runs');

    // The device's own size, for the plan and coach captures, and the
    // narrower columns the run-detail and Progress captures are laid out at.
    final deviceDpr = tester.view.devicePixelRatio;
    final deviceDp = tester.view.physicalSize / deviceDpr;
    if (Platform.isIOS &&
        (deviceDp.width.round() != 440 || deviceDpr.round() != 3)) {
      fail('the App Store 6.9" set needs a 440 pt @3x simulator (1320 x 2868, '
          'an iPhone Pro Max class); this one is ${deviceDp.width} pt @${deviceDpr}x');
    }
    // A column fills the panel's card pixel for pixel whatever its width.
    double columnDprFor(double dp) => (Platform.isIOS ? 1173.0 : 960.0) / dp;
    final columnDpr = columnDprFor(kColumnDp);

    final navigator = tester.state<NavigatorState>(
        find.descendant(of: find.byType(MaterialApp), matching: find.byType(Navigator)).first);
    final boundary = GlobalKey();
    final shots = StoreCaptureSet();

    /// Push [screen] in [theme], optionally laid out [columnDp] wide at the
    /// column's pixel ratio, at a text scale, or taller than the device.
    Future<void> open(Widget screen, Finder ready,
        {required ThemeMode theme,
        bool column = false,
        double columnDp = kColumnDp,
        double textScale = 1,
        double? heightDp,
        Duration settleFor = const Duration(seconds: 3)}) async {
      themeModeNotifier.value = theme;
      final dpr = column ? columnDprFor(columnDp) : deviceDpr;
      final width = column ? columnDp : deviceDp.width;
      tester.view.devicePixelRatio = dpr;
      tester.view.physicalSize =
          Size(width, math.max(heightDp ?? 0, deviceDp.height)) * dpr;
      if (textScale != 1) {
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
      }
      navigator.push(MaterialPageRoute<void>(
          builder: (_) => captureBoundary(boundary, screen)));
      await pumpUntilFound(tester, ready,
          describe: 'the screen with ${ready.toString(describeSelf: true)} to load');
      await settle(tester, settleFor);
    }

    Future<void> close() async {
      navigator.pop();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      themeModeNotifier.value = ThemeMode.dark;
      await settle(tester, const Duration(seconds: 1));
    }

    /// Scroll [target] into the screen's list, then to just below its top.
    Future<Rect> reveal(Type screen, Finder target) async {
      await scrollUntilBuilt(tester, verticalListOf(screen), target);
      await revealNearTop(tester, target);
      await settle(tester, const Duration(seconds: 1));
      return viewportOf(tester, target);
    }

    Map<String, Rect> inside(Rect viewport, Iterable<String> names) =>
        {for (final n in names) n: viewport};

    // ---- run detail, 320 dp, dark: the zones, then the splits.
    final hero = (await app.runStore.runById(kHeroRunId)) ??
        runs.firstWhere((r) => r.id == kHeroRunId);
    final run = <String, Object?>{};
    await open(StoreSelectors.runDetail(app, hero), StoreSelectors.runDetailReady,
        theme: ThemeMode.dark, column: true);
    var viewport = await reveal(RunDetailScreen, StoreSelectors.hrZonesTitle);
    run.addAll(zoneNumbers(tester, hero, l10n));
    shots.captures.add(await captureScreen(tester,
        name: 'run-zones',
        boundary: boundary,
        pixelRatio: columnDpr,
        sections: {
          'hr-zones': [StoreSelectors.hrZonesTitle, StoreSelectors.hrZonesLegend],
        },
        viewports: inside(viewport, ['hr-zones'])));

    viewport = await reveal(RunDetailScreen, StoreSelectors.splitsTitle);
    run.addAll(splitNumbers(tester, hero, l10n));
    final kms = (run['splits']! as List).length;
    final splitSections = {
      'splits-title': [StoreSelectors.splitsTitle],
      'pacing-card': [StoreSelectors.pacingCard],
      'gap-header': [StoreSelectors.gapHeader],
      for (var km = 1; km <= kms; km++)
        'split-row-$km': [StoreSelectors.splitRow(km)],
      'splits-hint': [StoreSelectors.splitsHint],
    };
    shots.captures.add(await captureScreen(tester,
        name: 'run-splits',
        boundary: boundary,
        pixelRatio: columnDpr,
        sections: splitSections,
        viewports: inside(viewport, splitSections.keys),
        colourAt: {'pacing-card': ('pacing-card', const Offset(40, 4))}));
    await close();

    // ---- run detail at text scale 1.5: the app lays the pacing card out
    // larger itself (spec C4), rather than the renderer scaling pixels.
    await open(StoreSelectors.runDetail(app, hero), StoreSelectors.runDetailReady,
        theme: ThemeMode.dark, column: true, textScale: 1.5);
    viewport = await reveal(RunDetailScreen, StoreSelectors.splitsTitle);
    final pacingSections = {
      'splits-title': [StoreSelectors.splitsTitle],
      'pacing-card': [StoreSelectors.pacingCard],
      'gap-header': [StoreSelectors.gapHeader],
      'split-row-1': [StoreSelectors.splitRow(1)],
      'split-row-2': [StoreSelectors.splitRow(2)],
    };
    shots.captures.add(await captureScreen(tester,
        name: 'run-pacing',
        boundary: boundary,
        pixelRatio: columnDpr,
        sections: pacingSections,
        viewports: inside(viewport, pacingSections.keys),
        colourAt: {'pacing-card': ('pacing-card', const Offset(40, 4))}));
    await close();

    // ---- Progress, 360 dp (kPredictorColumnDp), light: the predictor.
    await open(StoreSelectors.progress(app), find.byType(ProgressScreen),
        theme: ThemeMode.light, column: true, columnDp: kPredictorColumnDp);
    viewport = await reveal(ProgressScreen, StoreSelectors.predictorCard);
    final predictor = predictorNumbers(
        tester, app.runStore.summaryRuns, DateTime.now(), l10n);
    final rungSections = {
      'predictor-card': [StoreSelectors.predictorCard],
      for (final (name, metres) in const [
        ('5k', 5000.0),
        ('10k', 10000.0),
        ('half', 21097.5),
        ('marathon', 42195.0),
      ])
        'predictor-row-$name': [StoreSelectors.predictorRow(metres)],
    };
    shots.captures.add(await captureScreen(tester,
        name: 'progress',
        boundary: boundary,
        pixelRatio: columnDprFor(kPredictorColumnDp),
        sections: rungSections,
        viewports: inside(viewport, rungSections.keys),
        colourAt: {
          'predictor-row-half': ('predictor-row-half', const Offset(1, 3)),
        }));
    await close();

    // ---- the plan, device width, light, with "Plan progress" open (spec
    // open issue 3). Taller than the device, so the progress card is on
    // screen with the header; the crops take the sections, not the height.
    await open(StoreSelectors.planDetail(app), StoreSelectors.planDetailReady,
        theme: ThemeMode.light, heightDp: 1600);
    await scrollUntilBuilt(
        tester, verticalListOf(PlanDetailScreen), StoreSelectors.planProgress);
    if (!tester.widget<DisclosureSection>(StoreSelectors.planProgress).open) {
      await tester.tap(find.descendant(
          of: StoreSelectors.planProgress,
          matching: find.text(l10n.planDetailSectionProgressTitle)));
      await settle(tester, const Duration(seconds: 1));
    }
    await revealNearTop(tester, StoreSelectors.planTitle, marginDp: 0);
    await settle(tester, const Duration(seconds: 1));
    viewport = viewportOf(tester, StoreSelectors.planHeroCard);
    final plan = await planNumbers(tester, app.training, kDemoPlanId);
    final planSections = {
      'plan-header': [StoreSelectors.planTitle, StoreSelectors.planHeroCard],
      'plan-week': [StoreSelectors.planWeek],
      'plan-progress': [StoreSelectors.planProgress],
    };
    shots.captures.add(await captureScreen(tester,
        name: 'plan',
        boundary: boundary,
        pixelRatio: deviceDpr,
        sections: planSections,
        viewports: inside(viewport, planSections.keys)));
    await close();

    // ---- the coach, device width, dark: the context chips and the last
    // exchange. The usage banner and a typing indicator must sit outside
    // both crops; the capture fails rather than hide them in the app.
    await open(StoreSelectors.coach(app), StoreSelectors.coachReady,
        theme: ThemeMode.dark);
    final question = tester.getRect(StoreSelectors.coachLastQuestion);
    final answer = tester.getRect(StoreSelectors.coachLastAnswer);
    if (answer.top <= question.bottom) {
      fail('the thread does not end on an answer to "$kDemoCoachPhrase"');
    }
    shots.captures.add(await captureScreen(tester,
        name: 'coach',
        boundary: boundary,
        pixelRatio: deviceDpr,
        sections: {
          'coach-context': [StoreSelectors.coachContext],
          'coach-last-exchange': [
            StoreSelectors.coachLastQuestion,
            StoreSelectors.coachLastAnswer,
          ],
        },
        viewports: {
          'coach-last-exchange': viewportOf(tester, StoreSelectors.coachLastAnswer),
        },
        forbidden: StoreSelectors.coachForbidden));
    await close();

    // ---- the yoga session plan, device width, light: shown whole in the
    // device frame, so the sections only prove what loaded.
    await open(StoreSelectors.sessionPlan(app), StoreSelectors.sessionHero,
        theme: ThemeMode.light);
    final session =
        await sessionPlanNumbers(tester, api, kDemoSessionPlanId, l10n);
    shots.captures.add(await captureScreen(tester,
        name: 'session-plan',
        boundary: boundary,
        pixelRatio: deviceDpr,
        sections: {
          'session-hero': [StoreSelectors.sessionHero],
          'session-first-movement': [StoreSelectors.sessionMovementRows.first],
        }));
    await close();

    // ---- the gym routine, device width, dark, also whole. Written into the
    // device's routine store as the routine editor writes one, pushed to the
    // local stack so the screen carries no unsynced banner, and deleted from
    // both after the capture. A copy a failed run left on a reused emulator
    // is dropped before writing anew.
    final routines = LocalRoutineStore();
    await routines.init();
    for (final stale in routines.routines
        .where((r) => r.title == kDemoRoutineTitle)
        .toList()) {
      await routines.deleteLocal(stale.id);
    }
    final created = await routines.createLocal(
        mark: routines.accountMark(),
        title: kDemoRoutineTitle, exercises: demoRoutineExercises());
    if (!await routines.syncRowBriefly(api, created.id,
        wait: const Duration(seconds: 60))) {
      fail('the demo routine did not reach the local stack, so its screen '
          'would show the unsynced-changes banner');
    }
    await open(StoreSelectors.gymRoutine(app, routines, created.id),
        StoreSelectors.routineHero,
        theme: ThemeMode.dark);
    final routine = routineNumbers(tester, routines.byId(created.id)!, l10n);
    shots.captures.add(await captureScreen(tester,
        name: 'gym-routine',
        boundary: boundary,
        pixelRatio: deviceDpr,
        sections: {
          'routine-hero': [StoreSelectors.routineHero],
        },
        forbidden: StoreSelectors.gymRoutineForbidden));
    await close();
    await routines.deleteLocal(created.id);
    await routines.syncRowBriefly(api, created.id,
        wait: const Duration(seconds: 60));

    // ---- the club, device width, light: its feed with the next event and
    // the members' posts, seeded by store_demo_seed.sql. The hero is scrolled
    // under the app bar, which then names the club: with the hero showing,
    // the event card and the composer leave room for one post.
    await open(StoreSelectors.club(app), StoreSelectors.clubNextEvent,
        theme: ThemeMode.light);
    await collapseHeader(tester, ClubDetailScreen);
    await pumpUntilFound(tester, StoreSelectors.clubNameInBar,
        describe: "the app bar to name the club once its hero has scrolled under");
    await settle(tester, const Duration(seconds: 1));
    final club = clubNumbers(tester, l10n);
    shots.captures.add(await captureScreen(tester,
        name: 'club',
        boundary: boundary,
        pixelRatio: deviceDpr,
        sections: {
          'club-next-event': [StoreSelectors.clubNextEvent],
        }));
    await close();

    // ---- the park course, device width, light: this season's board, seeded
    // by store_demo_seed.sql.
    final found = await api.fetchParkCourseBySlugs(kDemoParkSlug, kDemoParkCourseSlug);
    if (found == null) {
      fail('the demo park course $kDemoParkSlug/$kDemoParkCourseSlug did not load');
    }
    await open(StoreSelectors.parkCourseBoard(api, found),
        find.byType(ParkCourseBoardScreen),
        theme: ThemeMode.light);
    await pumpUntil(tester,
        () => StoreSelectors.parkBoardRows.evaluate().length >= kDemoParkBoardSize,
        describe: 'the park board to list its $kDemoParkBoardSize runners');
    // The season chips scroll sideways, and the chosen year sits partly under
    // the row's fade at this width.
    await Scrollable.ensureVisible(
        tester.element(StoreSelectors.parkBoardYearChip(l10n, found.park.season)),
        alignment: 0.5);
    await settle(tester, const Duration(seconds: 2));
    final park = parkBoardNumbers(tester);
    shots.captures.add(await captureScreen(tester,
        name: 'park-course',
        boundary: boundary,
        pixelRatio: deviceDpr,
        sections: {
          'park-board-controls': [StoreSelectors.parkBoardControls],
        },
        forbidden: StoreSelectors.parkBoardForbidden));
    await close();

    // ---- a run in progress, device width, dark: the Run page recording on
    // the scripted location (scripted_location.dart) for kLiveRunDuration,
    // then photographed with the map and the stats panel as the runner sees
    // them. The run never ends: popping the screen checkpoints it as an
    // in-progress run, which is dropped straight after, so nothing reaches
    // the run store or the server. One a failed run left is dropped first.
    await app.runStore.clearInProgress();
    orphanedRecording.value = null;
    // A runner who has recorded before has dismissed the idle page's
    // warning line, so the shot shows the map under the setup row.
    await app.preferences.setPreRunLimitDismissed('batteryOptimisation', true);
    await app.preferences
        .setPreRunLimitDismissed('backgroundLocation', true);
    await grantRunPermissions(tester);
    final location = ScriptedLocation();
    final platform = ScriptedLocation.install(location);
    final permissions =
        Platform.isIOS ? StoreNotificationsGranted.install() : null;
    final Map<String, Object?> live;
    try {
      await open(StoreSelectors.runScreen(app), StoreSelectors.runIdleStart,
          theme: ThemeMode.dark);
      await tester.tap(StoreSelectors.runIdleStart);
      await pumpUntilFound(tester, StoreSelectors.liveStats,
          describe: 'the countdown to start the recording');
      await settle(tester, kLiveRunDuration);
      live = liveRunNumbers(tester, location.metres);
      shots.captures.add(await captureScreen(tester,
          name: 'live-run',
          boundary: boundary,
          pixelRatio: deviceDpr,
          sections: {
            'live-stats': [StoreSelectors.liveStats],
          },
          forbidden: StoreSelectors.liveRunForbidden));
      await close();
    } finally {
      location.dispose();
      GeolocatorPlatform.instance = platform;
      if (permissions != null) PermissionHandlerPlatform.instance = permissions;
      await app.runStore.clearInProgress();
      orphanedRecording.value = null;
    }

    // The same read the coach uses to pick its daily allowance.
    final tier = await api.isPro() ? 'pro' : 'free';

    binding.reportData = shots.reportData({
      'schema': 1,
      'tier': tier,
      'labels': {'grade_adj': l10n.runDetailGapColumn},
      'run': run,
      'predictor': predictor,
      'plan': plan,
      'screens': {
        'session': session,
        'routine': routine,
        'club': club,
        'park_board': park,
        'live_run': live,
      },
    });
  });
}

/// Pump real frames for [duration], so loads that finish after the ready
/// finder matched (images, map tiles, a second fetch) are on screen.
/// `pumpAndSettle` would never return: the map and the dashboard animate.
Future<void> settle(WidgetTester tester,
    [Duration duration = const Duration(seconds: 3)]) async {
  final end = DateTime.now().add(duration);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Pump real frames until every run in [ids] is synced, asking the app for
/// another push each time one ends short of that (SeedPushRetry). The sign-in
/// sync pushes them first; asking while it is in flight is a no-op. The wait
/// is longer than [pumpUntil]'s: a push that times out on a slow local stack
/// takes 35 s to fail (run 46579494143), and the next needs room to land.
Future<void> pumpUntilSeedPushed(
  WidgetTester tester,
  RunApp app,
  List<String> ids, {
  Duration timeout = const Duration(seconds: 240),
}) async {
  final retry = SeedPushRetry();
  bool synced() => ids.every(app.runStore.isSynced);
  final deadline = DateTime.now().add(timeout);
  while (!synced()) {
    if (!DateTime.now().isBefore(deadline)) {
      final left = ids.where((id) => !app.runStore.isSynced(id)).length;
      fail('timed out after ${timeout.inSeconds} s waiting for the '
          '${ids.length} seeded runs to reach the server: $left still '
          'unsynced after ${retry.describe()}. The SyncService and '
          'saveRunsBatch lines above say what the server answered; a '
          'statement timeout (57014) or DatabaseTimeout (544) is the local '
          'stack being too slow, not the app');
    }
    if (retry.due(DateTime.now())) {
      retry.start(app.syncService.triggerSync('manual'), DateTime.now);
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Ask capture.sh for the Run screen's runtime permissions and, on Android,
/// wait until every one is granted, so START goes straight to its countdown
/// instead of behind a system dialog. On iOS capture.sh grants location and
/// motion with `simctl privacy` before the app launches (granting motion to a
/// running app terminates it), and the notification request, which simctl
/// cannot grant, is answered by [StoreNotificationsGranted].
Future<void> grantRunPermissions(WidgetTester tester,
    {Duration timeout = const Duration(seconds: 60)}) async {
  // ignore: avoid_print
  print(kGrantRunPermissionsLine);
  if (!Platform.isAndroid) return;
  final byName = <String, Permission>{
    'ACCESS_FINE_LOCATION': Permission.location,
    'POST_NOTIFICATIONS': Permission.notification,
    'ACTIVITY_RECOGNITION': Permission.activityRecognition,
  };
  final deadline = DateTime.now().add(timeout);
  while (true) {
    final granted = {
      for (final e in byName.entries) e.key: await e.value.isGranted,
    };
    final missing = missingPermissions(granted);
    if (missing.isEmpty) return;
    if (!DateTime.now().isBefore(deadline)) {
      fail('timed out after ${timeout.inSeconds} s waiting for capture.sh to '
          'grant ${missing.join(', ')} after the permissions marker line; START '
          'would raise a system dialog the test cannot answer');
    }
    await tester.pump(const Duration(milliseconds: 250));
  }
}

/// Pump real frames until [condition] holds, failing with [describe] at
/// [timeout]. The non-widget sibling of `pumpUntilFound`.
Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  required String describe,
  Duration timeout = const Duration(seconds: 90),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (!DateTime.now().isBefore(deadline)) {
      fail('timed out after ${timeout.inSeconds} s waiting for $describe');
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
}
