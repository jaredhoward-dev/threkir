import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/audio_cues.dart';
import '../lib/ble_heart_rate.dart';
import '../lib/ble_treadmill.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gear_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/race_controller.dart';
import '../lib/run_route_request.dart';
import '../lib/run_stop_dock.dart';
import '../lib/screens/home_screen.dart';
import '../lib/screens/run_screen.dart'
    show runCountdownShowing, runIdleShowing;
import '../lib/social_service.dart';
import '../lib/training_service.dart';
import '../lib/unread_messages.dart';

/// The real shell under a widget test: every store `HomeScreen` takes, on
/// temporary directories that are removed when the test ends.
///
/// Shared by `home_screen_test.dart` and by every page test that hands work
/// to the shell (Run this course, Start run, Start workout, Use this run), so
/// a hand-off is tested across its join: the real control on the real page,
/// pushed over the real shell, and the page the shell lands on
/// (conventions.md § Test hygiene, decisions § 2909).
class ShellStores {
  ShellStores._({
    required this.runStore,
    required this.routeStore,
    required this.gearStore,
    required this.gymStore,
    required this.foodStore,
    required this.prefs,
    required this.social,
    required this.training,
    required this.heartRate,
    required this.treadmill,
    required this.audioCues,
    required this.raceController,
  });

  final LocalRunStore runStore;
  final LocalRouteStore routeStore;
  final LocalGearStore gearStore;
  final LocalGymStore gymStore;
  final LocalFoodStore foodStore;
  final Preferences prefs;
  final SocialService social;
  final TrainingService training;
  final BleHeartRate heartRate;
  final BleTreadmill treadmill;
  final AudioCues audioCues;
  final RaceController raceController;
}

Future<ShellStores> makeShellStores({
  TrainingService? training,
  SocialService? social,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = Preferences();
  await prefs.init();

  final dirs = <Directory>[];
  Directory temp(String prefix) {
    final dir = Directory.systemTemp.createTempSync(prefix);
    dirs.add(dir);
    return dir;
  }

  addTearDown(() {
    for (final dir in dirs) {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  });

  final runStore = LocalRunStore();
  await runStore.init(overrideDirectory: temp('home_screen_test_'));
  final routeStore = LocalRouteStore();
  final gearStore = LocalGearStore();
  await gearStore.init(overrideDirectory: temp('gear_store_test_'));
  final gymStore = LocalGymStore();
  await gymStore.init(overrideDirectory: temp('gym_store_test_'));
  final foodStore = LocalFoodStore();
  await foodStore.init(overrideDirectory: temp('food_store_test_'));
  final socialService = social ?? SocialService();

  return ShellStores._(
    runStore: runStore,
    routeStore: routeStore,
    gearStore: gearStore,
    gymStore: gymStore,
    foodStore: foodStore,
    prefs: prefs,
    social: socialService,
    training: training ?? TrainingService(),
    heartRate: BleHeartRate(),
    treadmill: BleTreadmill(),
    audioCues: AudioCues(),
    raceController: RaceController(socialService),
  );
}

/// The recorder opens the geolocator's position stream when it comes forward.
/// No plugin answers under `flutter test`, and its `MissingPluginException`
/// lands on the real event loop, in whichever `runAsync` is turning it at the
/// time, so the shell under test answers the channel with a stream that
/// never emits.
const _geolocatorUpdates = EventChannel('flutter.baseflow.com/geolocator_updates');

/// Mounts `HomeScreen` as the app's home. One pump only: `pumpAndSettle`
/// hangs when the Run page's refresh tasks fail against an uninitialised
/// Supabase and reschedule their timers.
Future<void> pumpShell(
  WidgetTester tester,
  ShellStores s, {
  ApiClient? api,
  UnreadMessages? socialUnread,
  ThemeData? theme,
}) async {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockStreamHandler(
    _geolocatorUpdates,
    MockStreamHandler.inline(onListen: (arguments, events) {}),
  );
  addTearDown(() => messenger.setMockStreamHandler(_geolocatorUpdates, null));
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: theme,
      home: HomeScreen(
        apiClient: api,
        runStore: s.runStore,
        routeStore: s.routeStore,
        gearStore: s.gearStore,
        gymStore: s.gymStore,
        foodStore: s.foodStore,
        preferences: s.prefs,
        audioCues: s.audioCues,
        social: s.social,
        raceController: s.raceController,
        training: s.training,
        heartRate: s.heartRate,
        treadmill: s.treadmill,
        socialUnread: socialUnread,
      ),
    ),
  );
  await tester.pump();
}

/// The shell's page index: 0 Home, 1 Fitness, 2 Run, 3 Social.
double shellPage(WidgetTester tester) {
  final controller =
      tester.widget<PageView>(find.byType(PageView).first).controller!;
  return controller.hasClients
      ? controller.page!
      : controller.initialPage.toDouble();
}

/// The shell's page index for the recorder.
const int shellRunPage = 2;

/// The navigator the shell sits in, for pushing a page over it the way the
/// app does.
NavigatorState shellNavigator(WidgetTester tester) =>
    Navigator.of(tester.element(find.byType(HomeScreen)));

/// Pushes [page] over the shell and lets its transition run.
Future<void> pushOverShell(WidgetTester tester, Widget page) async {
  shellNavigator(tester).push(MaterialPageRoute<void>(builder: (_) => page));
  await settleShell(tester);
}

/// Lets a hand-off run to its end without `pumpAndSettle`: the pop
/// transitions of the pages the shell walks back through, the shell's page
/// jump and the recorder's first frames, with the fake clock advanced in
/// steps so a `Future.delayed` on the way is honoured.
Future<void> settleShell(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// The id of every route the shell asks the recorder to follow, in order.
/// Call it before the shell is pumped; the recorder still takes each request.
List<String> captureRouteRequests() {
  final asked = <String>[];
  void listener() {
    final route = runRouteRequests.pending;
    if (route != null) asked.add(route.id);
  }

  runRouteRequests.addListener(listener);
  addTearDown(() {
    runRouteRequests.removeListener(listener);
    runRouteRequests.take();
  });
  return asked;
}

/// Takes every start request the shell makes, so a test can read them in
/// order; the recorder never sees them and so starts no countdown.
List<RunStartRequest> captureStartRequests() {
  final taken = <RunStartRequest>[];
  void listener() {
    final r = runStartRequests.take();
    if (r != null) taken.add(r);
  }

  runStartRequests.addListener(listener);
  addTearDown(() {
    runStartRequests.removeListener(listener);
    runIdleShowing.value = true;
    runCountdownShowing.value = false;
  });
  return taken;
}
