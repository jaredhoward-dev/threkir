import 'package:api_client/api_client.dart' show AppVersionPolicy;
import 'package:core_models/core_models.dart' show Run, RunSource;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/app_update_gate.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/orphaned_recording.dart';
import '../lib/preferences.dart';
import '../lib/screens/app_update_required_screen.dart';
import '../lib/screens/run_screen.dart'
    show
        runCountdownShowing,
        runRecordingActive,
        runResumePending,
        runSessionBusy,
        runStartPending,
        runSummaryShowing;
import 'worst_case_layout.dart';

const _requiredTitle = 'Update required';
const _prompt = 'A new version of Threkir is available.';
const _storeFailed =
    "Couldn't open the store. Update Threkir from the store app.";

class _Harness {
  final navigatorKey = GlobalKey<NavigatorState>();
  final recording = ValueNotifier<bool>(false);
  late Preferences preferences;
  AppVersionPolicy? policy;
  Object? readError;
  String? installed = '1.30.0';
  int requiredCalls = 0;
  int recommendedCalls = 0;
  Object? requiredError;
  Object? recommendedError;
  DateTime clock = DateTime.utc(2026, 12, 5, 9);
  late AppUpdateGate gate;

  Future<void> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    preferences = Preferences();
    await preferences.init();
    gate = AppUpdateGate(
      navigatorKey: navigatorKey,
      preferences: preferences,
      readPolicy: () async {
        final error = readError;
        if (error != null) throw error;
        return policy;
      },
      installedVersion: () async => installed,
      requiredUpdate: () async {
        requiredCalls++;
        final error = requiredError;
        if (error != null) throw error;
      },
      recommendedUpdate: () async {
        recommendedCalls++;
        final error = recommendedError;
        if (error != null) throw error;
      },
      recording: recording,
      now: () => clock,
    );
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Text('home'),
      ),
    );
  }

  Future<void> check(WidgetTester tester) async {
    await gate.check();
    await tester.pumpAndSettle();
  }
}

/// Lets a top banner run out so the test leaves no pending timer.
Future<void> _drainBanner(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 7));

void main() {
  group('below the minimum', () {
    testWidgets('the blocking page opens with no way back', (tester) async {
      final h = _Harness()
        ..policy = const AppVersionPolicy(minimum: '1.31.0');
      await h.pump(tester);
      await h.check(tester);

      expect(find.text(_requiredTitle), findsWidgets);
      expect(h.gate.blocking, isTrue);
      expect(find.byType(BackButton), findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AppUpdateRequiredScreen), findsOneWidget,
          reason: 'system back does not leave the page');
    });

    testWidgets('the update action runs the required update', (tester) async {
      final h = _Harness()
        ..policy = const AppVersionPolicy(minimum: '1.31.0');
      await h.pump(tester);
      await h.check(tester);

      await tester.tap(find.byKey(const Key('update-required-action')));
      await tester.pump();
      await tester.pump();
      expect(h.requiredCalls, 1);
    });

    testWidgets('a store that cannot open says so and keeps the page',
        (tester) async {
      final h = _Harness()
        ..policy = const AppVersionPolicy(minimum: '1.31.0')
        ..requiredError = Exception('no store');
      await h.pump(tester);
      await h.check(tester);

      await tester.tap(find.byKey(const Key('update-required-action')));
      await tester.pump();
      await tester.pump();
      expect(find.text(_storeFailed), findsOneWidget);
      expect(find.byType(AppUpdateRequiredScreen), findsOneWidget);
      await _drainBanner(tester);
    });

    testWidgets('a second check does not stack a second page', (tester) async {
      final h = _Harness()
        ..policy = const AppVersionPolicy(minimum: '1.31.0');
      await h.pump(tester);
      await h.check(tester);
      await h.check(tester);

      expect(find.byType(AppUpdateRequiredScreen), findsOneWidget);
    });

    testWidgets('the page closes when the minimum no longer covers the build',
        (tester) async {
      final h = _Harness()
        ..policy = const AppVersionPolicy(minimum: '1.31.0');
      await h.pump(tester);
      await h.check(tester);
      expect(h.gate.blocking, isTrue);

      h.policy = const AppVersionPolicy(minimum: '1.29.0');
      await h.check(tester);
      expect(h.gate.blocking, isFalse);
      expect(find.byType(AppUpdateRequiredScreen), findsNothing);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('a recording is never interrupted; the page waits for it to '
        'end', (tester) async {
      final h = _Harness()
        ..policy = const AppVersionPolicy(minimum: '1.31.0');
      await h.pump(tester);
      h.recording.value = true;
      await h.check(tester);

      expect(find.byType(AppUpdateRequiredScreen), findsNothing);
      expect(h.gate.blocking, isFalse);

      h.recording.value = false;
      await tester.pumpAndSettle();
      expect(find.byType(AppUpdateRequiredScreen), findsOneWidget);
    });
  });

  group('fail-open', () {
    testWidgets('a failed read blocks nothing and prompts nothing',
        (tester) async {
      final h = _Harness()..readError = Exception('offline');
      await h.pump(tester);
      await h.check(tester);

      expect(find.byType(AppUpdateRequiredScreen), findsNothing);
      expect(find.text(_prompt), findsNothing);
    });

    testWidgets('no policy, or an unreadable one, blocks nothing',
        (tester) async {
      final h = _Harness();
      await h.pump(tester);
      await h.check(tester);
      expect(find.byType(AppUpdateRequiredScreen), findsNothing);

      h.policy = const AppVersionPolicy(minimum: 'latest');
      await h.check(tester);
      expect(find.byType(AppUpdateRequiredScreen), findsNothing);

      h
        ..policy = const AppVersionPolicy(minimum: '9.0.0')
        ..installed = 'dev';
      await h.check(tester);
      expect(find.byType(AppUpdateRequiredScreen), findsNothing,
          reason: 'an unreadable installed version never blocks');
    });
  });

  group('below the recommended version', () {
    testWidgets('a banner offers the update once per recommended version',
        (tester) async {
      final h = _Harness()
        ..policy =
            const AppVersionPolicy(minimum: '1.20.0', recommended: '1.37.0');
      await h.pump(tester);
      await h.check(tester);

      expect(find.text(_prompt), findsOneWidget);
      expect(find.byType(AppUpdateRequiredScreen), findsNothing);
      expect(h.preferences.updatePromptDismissedVersion, '1.37.0');
      await _drainBanner(tester);

      await h.check(tester);
      expect(find.text(_prompt), findsNothing,
          reason: 'the same recommended version is not asked again');

      h.policy = const AppVersionPolicy(recommended: '1.38.0');
      await h.check(tester);
      expect(find.text(_prompt), findsOneWidget,
          reason: 'a newer recommended version asks again');
      await _drainBanner(tester);
    });

    testWidgets('the banner action runs the recommended update',
        (tester) async {
      final h = _Harness()
        ..policy = const AppVersionPolicy(recommended: '1.37.0');
      await h.pump(tester);
      await h.check(tester);

      await tester.tap(find.text('Update'));
      await tester.pump();
      expect(h.recommendedCalls, 1);
      await _drainBanner(tester);
    });

    testWidgets('a failed recommended update says so', (tester) async {
      final h = _Harness()
        ..policy = const AppVersionPolicy(recommended: '1.37.0')
        ..recommendedError = Exception('no store');
      await h.pump(tester);
      await h.check(tester);

      await tester.tap(find.text('Update'));
      await tester.pump();
      await tester.pump();
      expect(find.text(_storeFailed), findsOneWidget);
      await _drainBanner(tester);
    });

    testWidgets('no banner while recording; it shows once the run ends',
        (tester) async {
      final h = _Harness()
        ..policy = const AppVersionPolicy(recommended: '1.37.0');
      await h.pump(tester);
      h.recording.value = true;
      await h.check(tester);
      expect(find.text(_prompt), findsNothing);
      expect(h.preferences.updatePromptDismissedVersion, isNull);

      h.recording.value = false;
      await tester.pump();
      expect(find.text(_prompt), findsOneWidget);
      await _drainBanner(tester);
    });

    testWidgets('a current build sees nothing', (tester) async {
      final h = _Harness()
        ..installed = '1.37.0'
        ..policy =
            const AppVersionPolicy(minimum: '1.30.0', recommended: '1.37.0');
      await h.pump(tester);
      await h.check(tester);

      expect(find.text(_prompt), findsNothing);
      expect(find.byType(AppUpdateRequiredScreen), findsNothing);
    });
  });

  group('resume', () {
    testWidgets('only a long background reads the policy again',
        (tester) async {
      final h = _Harness();
      await h.pump(tester);
      var reads = 0;
      final gate = AppUpdateGate(
        navigatorKey: h.navigatorKey,
        preferences: h.preferences,
        readPolicy: () async {
          reads++;
          return null;
        },
        installedVersion: () async => '1.30.0',
        recording: h.recording,
        now: () => h.clock,
      );

      gate.didChangeAppLifecycleState(AppLifecycleState.paused);
      h.clock = h.clock.add(const Duration(minutes: 5));
      gate.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump();
      expect(reads, 0, reason: 'a short background is not worth a read');

      gate.didChangeAppLifecycleState(AppLifecycleState.paused);
      h.clock = h.clock.add(const Duration(minutes: 31));
      gate.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump();
      expect(reads, 1);
    });
  });

  test('whenNotRecording completes once the recording ends', () async {
    final recording = ValueNotifier<bool>(true);
    var done = false;
    final wait = whenNotRecording(recording).then((_) => done = true);
    await Future<void>.delayed(Duration.zero);
    expect(done, isFalse);
    recording.value = false;
    await wait;
    expect(done, isTrue);
  });

  worstCaseTestWidgets('the update-required page', (tester, locale) async {
    await tester.pumpWidget(
      worstCaseApp(
        locale: locale,
        home: AppUpdateRequiredScreen(onUpdate: () async {}),
      ),
    );
    await tester.pump();
    await walkScrollable(tester, primaryScrollable(), 'Update required');
  });

  group('a run in progress', () {
    // The gate waits on runSessionBusy, not only on a recording: a page
    // pushed over the countdown cancels the start, and one over the summary
    // or the recovered-run prompt leaves a run unsaved (decisions § 2874).
    final parts = <String, ValueNotifier<bool>>{
      'a start under way': runStartPending,
      'the countdown': runCountdownShowing,
      'the recording': runRecordingActive,
      'the summary': runSummaryShowing,
      'a recovered run awaiting its prompt': runResumePending,
    };
    for (final MapEntry(key: name, value: part) in parts.entries) {
      test('$name keeps the gate waiting', () {
        var heard = 0;
        void listener() => heard++;
        runSessionBusy.addListener(listener);
        addTearDown(() {
          part.value = false;
          runSessionBusy.removeListener(listener);
        });
        expect(runSessionBusy.value, isFalse);
        part.value = true;
        expect(runSessionBusy.value, isTrue);
        part.value = false;
        expect(runSessionBusy.value, isFalse);
        expect(heard, 2);
      });
    }

    test('a recording handed on by a torn-down run screen keeps it waiting',
        () {
      addTearDown(() => orphanedRecording.value = null);
      expect(runSessionBusy.value, isFalse);
      orphanedRecording.value = Run(
        id: 'orphan',
        startedAt: DateTime.utc(2026, 12, 5),
        duration: Duration.zero,
        distanceMetres: 0,
        source: RunSource.app,
      );
      expect(runSessionBusy.value, isTrue);
    });
  });
}
