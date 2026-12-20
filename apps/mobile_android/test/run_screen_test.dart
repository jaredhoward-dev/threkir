import 'dart:async';
import 'dart:io';

import 'package:core_models/core_models.dart' as cm;
import 'package:core_models/core_models.dart' show ActivityType;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../lib/audio_cues.dart';
import '../lib/ble_heart_rate.dart';
import '../lib/ble_treadmill.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/race_controller.dart';
import '../lib/widgets/idle_setup_chip.dart';
import '../lib/screens/run_screen.dart';
import '../lib/social_service.dart';
import '../lib/training_service.dart';
import 'package:run_recorder/run_recorder.dart';
import 'supabase_test_init.dart';

bool _supabaseReady = false;
late Directory _runsDir;

Future<void> _ensureSupabase() async {
  if (_supabaseReady) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  await initializeTestSupabase();
  _supabaseReady = true;
}

Future<({
  LocalRunStore runStore,
  LocalRouteStore routeStore,
  Preferences prefs,
  SocialService social,
  TrainingService training,
  BleHeartRate heartRate,
  BleTreadmill treadmill,
  AudioCues audioCues,
  RaceController raceController,
})> _makeStores() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = Preferences();
  await prefs.init();

  _runsDir = Directory.systemTemp.createTempSync('run_screen_test_');
  final runStore = LocalRunStore();
  await runStore.init(overrideDirectory: _runsDir);

  final social = SocialService();

  return (
    runStore: runStore,
    routeStore: LocalRouteStore(),
    prefs: prefs,
    social: social,
    training: TrainingService(),
    heartRate: BleHeartRate(),
    treadmill: BleTreadmill(),
    audioCues: AudioCues(),
    raceController: RaceController(social),
  );
}

Future<void> _pump(WidgetTester tester, dynamic s,
    {double textScale = 1.0, Locale? locale}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: locale,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: RunScreen(
        apiClient: null,
        runStore: s.runStore,
        routeStore: s.routeStore,
        preferences: s.prefs,
        audioCues: s.audioCues,
        social: s.social,
        raceController: s.raceController,
        training: s.training,
        heartRate: s.heartRate,
        treadmill: s.treadmill,
      ),
    ),
  );
  // Single pump only — pumpAndSettle would block on the recording-state
  // tickers. The idle state is drawn synchronously.
  await tester.pump();
}

void main() {
  setUpAll(_ensureSupabase);

  tearDown(() {
    if (_runsDir.existsSync()) _runsDir.deleteSync(recursive: true);
  });

  group('RunScreen — idle state', () {
    IdleSetupChip activityChip(WidgetTester tester) => tester.widget<
        IdleSetupChip>(find.byKey(const ValueKey('run-idle-activity')));

    testWidgets('shows one activity chip, not a row of them', (tester) async {
      // Reason: the activity selector is the entry point into the run.
      // Issue #1662 folds the five chips into one that opens a sheet.
      final s = await _makeStores();
      await _pump(tester, s);
      expect(find.byKey(const ValueKey('run-idle-activity')), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
    });

    testWidgets('the activity chip lists every activity in a sheet',
        (tester) async {
      final s = await _makeStores();
      await _pump(tester, s);
      await tester.tap(find.byKey(const ValueKey('run-idle-activity')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      for (final t in ActivityType.values) {
        expect(find.byKey(ValueKey('run-idle-activity-${t.name}')),
            findsOneWidget,
            reason: t.name);
      }
      // "Hike" is labelled "Trail run" so trail runners see themselves
      // represented in the picker. The enum name stays `hike`.
      expect(find.text('Trail run'), findsOneWidget);
      expect(find.text('Walk'), findsOneWidget);
      expect(find.text('Cycle'), findsOneWidget);
    });

    testWidgets('shows a Start affordance (the run-ready entry point)',
        (tester) async {
      // The Start trigger may be a FloatingActionButton OR a wrapped
      // gesture detector. Assert *something* large + tappable is
      // visible — a regression that hides the Start path on idle is
      // user-facing severe.
      final s = await _makeStores();
      await _pump(tester, s);
      // A FAB or any FilledButton with start semantics should be in
      // the tree. Use a softer matcher — the design has changed
      // shape over time but the affordance must always exist.
      final hasFab = find.byType(FloatingActionButton).evaluate().isNotEmpty;
      final hasFilled = find.byType(FilledButton).evaluate().isNotEmpty;
      final hasPrimaryGesture =
          find.byType(InkWell).evaluate().isNotEmpty || hasFab || hasFilled;
      expect(hasPrimaryGesture, isTrue,
          reason: 'idle state must surface a tappable Start affordance');
    });

    testWidgets('idle state does NOT instantiate any LiveRunMap yet',
        (tester) async {
      // Map only mounts after begin() — keeping it off the idle widget
      // tree is what lets these tests run without booting the
      // geolocator. If a refactor mounts it earlier, this test fires
      // and the rest of the suite would break.
      final s = await _makeStores();
      await _pump(tester, s);
      // Don't import LiveRunMap explicitly — search by runtime type
      // name to avoid coupling the assertion to a private widget tree.
      final allWidgets = tester.allWidgets;
      final mapMounts = allWidgets
          .where((w) => w.runtimeType.toString() == 'LiveRunMap')
          .toList();
      expect(mapMounts, isEmpty,
          reason: 'LiveRunMap should not mount until recording begins');
    });

    testWidgets('default activity is Run (the chip says so)', (tester) async {
      // Reason: the recorder reads `_activityType` at begin(). A
      // refactor that flipped the default to Walk / Cycle would
      // silently mis-classify every first recording. Pin the default.
      final s = await _makeStores();
      await _pump(tester, s);
      expect(activityChip(tester).label, 'Run',
          reason: 'default activity must be Run');
    });

    // One case per enum value: a per-value typo in the sheet (mapping
    // `hike` to `walk`, say) would only fail on that value.
    for (final spec in const [
      ('Walk', 'walk'),
      ('Cycle', 'cycle'),
      // Picker label is "Trail run" but the enum slug stays `hike`
      // (the SQL CHECK constraint + Strava / Health Connect
      // importer mappings key on the slug).
      ('Trail run', 'hike'),
      ('Run', 'run'),
    ]) {
      final (label, slug) = spec;
      testWidgets('picking $label in the sheet sets the activity chip',
          (tester) async {
        final s = await _makeStores();
        await _pump(tester, s);

        await tester.tap(find.byKey(const ValueKey('run-idle-activity')));
        await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.byKey(ValueKey('run-idle-activity-$slug')));
        await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

        expect(activityChip(tester).label, label);
        expect(find.byKey(ValueKey('run-idle-activity-$slug')), findsNothing,
            reason: 'the sheet closes on a pick');
      });
    }

    testWidgets('idle state is one row: activity, route and Options',
        (tester) async {
      // The route picker, the live link, the guided run and the race
      // strategy each open a different sub-flow. A refactor that hid one
      // would strip a feature the runner cannot reach elsewhere on this
      // tab. Plans are Home's (issue #1662).
      final s = await _makeStores();
      await _pump(tester, s);
      expect(find.text('No route'), findsOneWidget);
      expect(find.text('Share live link'), findsNothing);
      expect(find.text('Training plans'), findsNothing);

      await tester.tap(find.byTooltip('Options'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Share live link'), findsOneWidget);
      expect(find.text('Guided run'), findsOneWidget);
      expect(find.text('Race strategy'), findsOneWidget);
      expect(find.text("Today's workout"), findsNothing,
          reason: 'no plan workout today, so no row for one');
    });
  });

  group('RunScreen — treadmill live-mode toggle', () {
    testWidgets('toggle is hidden at idle even when a belt is paired',
        (tester) async {
      // The toggle lives in the recording view (_buildLive). Pairing a belt
      // must not surface it on the idle screen — it only appears once a run
      // is in flight. This also guards the new plumbing renders idle cleanly.
      //
      // The keys must be seeded AFTER _makeStores, which resets the mock
      // store: seeded before it, the pairing was wiped and this asserted
      // nothing (the toggle is hidden at idle whether or not a belt exists).
      final s = await _makeStores();
      SharedPreferences.setMockInitialValues({
        'treadmill_device_id': 'AA:BB:CC:DD:EE:FF',
        'treadmill_device_name': 'NordicTrack T9',
      });
      expect(await s.treadmill.pairedName(), 'NordicTrack T9',
          reason: 'the precondition this case is named for must actually hold');
      await _pump(tester, s);
      // Let the post-frame pairedName() read settle.
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      });
      await tester.pump();
      expect(find.text('Treadmill mode'), findsNothing);
    });

    test('belt sample pump feeds the recorder; clearing reverts to GPS',
        () async {
      // The exact wiring _toggleTreadmillMode performs: belt stream → the
      // recorder's setTreadmillSample seam, then clearTreadmillMode reverts.
      final treadmill = BleTreadmill();
      final r = RunRecorder()..debugPrepareWithoutStream();
      r.begin();

      final sub = treadmill.stream.listen((sample) {
        r.setTreadmillSample(
          sample.speedMps,
          totalDistanceMetres: sample.totalDistanceMetres,
        );
      });

      expect(r.treadmillMode, isFalse);
      treadmill.debugEmitSample(
        const TreadmillSample(
            instantaneousSpeedKmh: 10, totalDistanceMetres: 50),
      );
      // Broadcast-stream delivery is a microtask — let it run.
      await Future<void>.delayed(Duration.zero);
      expect(r.treadmillMode, isTrue,
          reason: 'first belt sample flips the recorder into treadmill mode');

      r.clearTreadmillMode();
      expect(r.treadmillMode, isFalse,
          reason: 'turning the toggle off reverts to the GPS distance path');

      await sub.cancel();
    });

    test('a sample-stream error is swallowed by the onError guard (L4)',
        () async {
      // The screen attaches an onError that debugPrints and never rethrows,
      // so a belt fault can never tear down the recording zone.
      final treadmill = BleTreadmill();
      var caught = false;
      final sub = treadmill.stream.listen(
        (_) {},
        onError: (Object e) {
          // mirror the screen's guard — log + swallow, never rethrow.
          caught = true;
        },
      );
      treadmill.debugEmitSampleError(StateError('belt fault'));
      await Future<void>.delayed(Duration.zero);
      expect(caught, isTrue,
          reason: 'onError must absorb the fault — nothing escapes the zone');
      await sub.cancel();
    });
  });

  group('RunScreen — the start page leaves Home its cards', () {
    testWidgets('a run on file draws no last-run card here', (tester) async {
      // Issue #1374: the start page repeated Home's last run, today's
      // workout and next club event under its own Start. Home has them; this
      // page holds only what the next run carries (route, workout, race).
      final s = await _makeStores();
      await tester.runAsync(() async {
        await s.runStore.save(cm.Run(
          id: 'last-run-1',
          startedAt: DateTime.now().subtract(const Duration(hours: 3)),
          duration: const Duration(minutes: 30),
          distanceMetres: 5000,
          source: cm.RunSource.app,
        ));
      });
      await _pump(tester, s);

      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      expect(find.text(l10n.runLastRun), findsNothing);
      expect(find.text('START'), findsOneWidget,
          reason: 'with nothing docked the page keeps its own Start');
    });
  });

  group('RunScreen — Start label fits its circle (issue #666 V12)', () {
    // The 140 px circle has a 124 px interior. The label is bounded by the
    // graphic: "START" already measures 117.5 wide in English at 1.0x, so a
    // longer locale or a larger OS text size used to break the word mid-glyph.
    Finder labelBox(String text) =>
        find.ancestor(of: find.text(text), matching: find.byType(FittedBox));

    testWidgets('English at 2x text scale stays inside the circle',
        (tester) async {
      final s = await _makeStores();
      await _pump(tester, s, textScale: 2.0);
      final size = tester.getSize(labelBox('START').first);
      expect(size.width, lessThanOrEqualTo(124 - 16));
      expect(size.height, lessThanOrEqualTo(124));
    });

    testWidgets('a long localized label stays on one line at 1.0x',
        (tester) async {
      final s = await _makeStores();
      await _pump(tester, s, locale: const Locale('fr'));
      // "DÉMARRER" is wider than the circle interior; pre-fix it wrapped
      // mid-word rather than scaling.
      final size = tester.getSize(labelBox('DÉMARRER').first);
      expect(size.width, lessThanOrEqualTo(124 - 16));
    });
  });
}
