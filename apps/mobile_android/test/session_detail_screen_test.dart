import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show ListSkeleton, PageHeading;
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/screens/session_detail_screen.dart';

/// The real channel throws under flutter_test once a test runs real async work.
class _NoOpWakelock extends WakelockPlusPlatformInterface {
  bool _on = false;

  @override
  bool get isMock => true;

  @override
  Future<void> toggle({required bool enable}) async {
    _on = enable;
  }

  @override
  Future<bool> get enabled async => _on;
}

class _ThrowingFakeApi extends ApiClient {
  int calls = 0;

  @override
  String? get userId => 'me';

  @override
  Future<({
    SessionPlanRow plan,
    List<SessionPlanBlockRow> blocks,
    List<SessionPlanItemRow> items,
    bool isOfficial,
  })?> fetchSessionPlan(String id) async {
    calls++;
    throw Exception('network blip');
  }
}

class _NotFoundFakeApi extends ApiClient {
  @override
  String? get userId => 'me';

  @override
  Future<({
    SessionPlanRow plan,
    List<SessionPlanBlockRow> blocks,
    List<SessionPlanItemRow> items,
    bool isOfficial,
  })?> fetchSessionPlan(String id) async => null;
}

/// Never resolves, so the loading frame is observable.
class _HangingFakeApi extends ApiClient {
  @override
  String? get userId => 'me';

  @override
  Future<({
    SessionPlanRow plan,
    List<SessionPlanBlockRow> blocks,
    List<SessionPlanItemRow> items,
    bool isOfficial,
  })?> fetchSessionPlan(String id) => Completer<
      ({
        SessionPlanRow plan,
        List<SessionPlanBlockRow> blocks,
        List<SessionPlanItemRow> items,
        bool isOfficial,
      })?>().future;
}

const _longTitle =
    'Séance de mobilité du matin pour les hanches et le dos du club';

/// One reps step, so the runner waits on Done and starts no ticker.
class _PlanFakeApi extends ApiClient {
  @override
  String? get userId => 'me';

  @override
  Future<({
    SessionPlanRow plan,
    List<SessionPlanBlockRow> blocks,
    List<SessionPlanItemRow> items,
    bool isOfficial,
  })?> fetchSessionPlan(String id) async => (
        plan: SessionPlanRow(
          id: id,
          authorId: 'me',
          title: _longTitle,
          isPublic: false,
          waitBetweenSteps: false,
          fromClubTemplate: false,
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
        blocks: const <SessionPlanBlockRow>[],
        items: [
          SessionPlanItemRow(
            id: 'i0',
            planId: id,
            position: 0,
            movementName: 'Cat-Cow',
            kind: 'reps',
            reps: 10,
            perSide: false,
            cue: 'Move with the breath, slowly and evenly',
          ),
        ],
        isOfficial: false,
      );
}

/// A two-round circuit of reps moves with a 15 s rest between them, so the
/// runner shows the round and a rest previews the next move.
class _CircuitFakeApi extends ApiClient {
  @override
  String? get userId => 'me';

  @override
  Future<({
    SessionPlanRow plan,
    List<SessionPlanBlockRow> blocks,
    List<SessionPlanItemRow> items,
    bool isOfficial,
  })?> fetchSessionPlan(String id) async => (
        plan: SessionPlanRow(
          id: id,
          authorId: 'me',
          title: 'Circuit',
          isPublic: false,
          waitBetweenSteps: false,
          fromClubTemplate: false,
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
        blocks: [
          SessionPlanBlockRow(
            id: 'b0',
            planId: id,
            position: 0,
            rounds: 2,
            restBetweenS: 15,
          ),
        ],
        items: [
          for (final (i, name) in const ['Squat', 'Lunge'].indexed)
            SessionPlanItemRow(
              id: 'i$i',
              planId: id,
              blockId: 'b0',
              position: i,
              movementName: name,
              kind: 'reps',
              reps: 10,
              perSide: false,
            ),
        ],
        isOfficial: false,
      );
}

/// A per-side hold then a plain hold, on a plan that waits between steps.
class _PacingFakeApi extends ApiClient {
  @override
  String? get userId => 'me';

  @override
  Future<({
    SessionPlanRow plan,
    List<SessionPlanBlockRow> blocks,
    List<SessionPlanItemRow> items,
    bool isOfficial,
  })?> fetchSessionPlan(String id) async => (
        plan: SessionPlanRow(
          id: id,
          authorId: 'me',
          title: 'Floor',
          isPublic: false,
          waitBetweenSteps: true,
          fromClubTemplate: false,
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
        blocks: const <SessionPlanBlockRow>[],
        items: [
          SessionPlanItemRow(
            id: 'i0',
            planId: id,
            position: 0,
            movementName: 'Pigeon',
            kind: 'hold',
            durationS: 2,
            perSide: true,
          ),
          SessionPlanItemRow(
            id: 'i1',
            planId: id,
            position: 1,
            movementName: 'Child pose',
            kind: 'hold',
            durationS: 2,
            perSide: false,
          ),
        ],
        isOfficial: false,
      );
}

/// One cued per-side flow on a plan that runs on by itself.
class _CuedFakeApi extends ApiClient {
  @override
  String? get userId => 'me';

  @override
  Future<({
    SessionPlanRow plan,
    List<SessionPlanBlockRow> blocks,
    List<SessionPlanItemRow> items,
    bool isOfficial,
  })?> fetchSessionPlan(String id) async => (
        plan: SessionPlanRow(
          id: id,
          authorId: 'me',
          title: 'Warm-up',
          isPublic: false,
          waitBetweenSteps: false,
          fromClubTemplate: false,
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
        blocks: const <SessionPlanBlockRow>[],
        items: [
          SessionPlanItemRow(
            id: 'i0',
            planId: id,
            position: 0,
            movementName: 'Leg swings',
            kind: 'flow',
            durationS: 10,
            perSide: true,
            cue: 'Hold a wall',
          ),
        ],
        isOfficial: false,
      );
}

/// Hold 10 s, rest 10 s, twice, on a plan that waits between movements.
class _RepeatsFakeApi extends _CuedFakeApi {
  @override
  Future<({
    SessionPlanRow plan,
    List<SessionPlanBlockRow> blocks,
    List<SessionPlanItemRow> items,
    bool isOfficial,
  })?> fetchSessionPlan(String id) async => (
        plan: SessionPlanRow(
          id: id,
          authorId: 'me',
          title: 'Core',
          isPublic: false,
          waitBetweenSteps: true,
          fromClubTemplate: false,
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
        blocks: [
          SessionPlanBlockRow(
            id: 'b0',
            planId: id,
            position: 0,
            rounds: 2,
            restBetweenRoundsS: 10,
          ),
        ],
        items: [
          SessionPlanItemRow(
            id: 'i0',
            planId: id,
            blockId: 'b0',
            position: 0,
            movementName: 'Curl-up',
            kind: 'hold',
            durationS: 10,
            perSide: false,
            cue: 'Low back stays put',
          ),
        ],
        isOfficial: false,
      );
}

/// The lines the speech engine was asked for, `stop` included. Each one is
/// reported finished when [finish] is called.
class _SpokenLines {
  _SpokenLines(this.tester) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'speak') {
        final args = call.arguments;
        lines.add('${args is Map ? args['text'] : args}');
      } else if (call.method == 'stop') {
        lines.add('<stop>');
      }
      return 1;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  static const channel = MethodChannel('flutter_tts');
  final WidgetTester tester;
  final List<String> lines = [];

  TestDefaultBinaryMessenger get messenger =>
      tester.binding.defaultBinaryMessenger;

  Future<void> finish() async {
    await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec()
            .encodeMethodCall(const MethodCall('speak.onComplete')),
        (_) {});
    await tester.pump();
  }

  /// What was asked for since the last call.
  List<String> take() {
    final out = [...lines];
    lines.clear();
    return out;
  }
}

Widget _scaled(Widget child, double scale) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, c) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: c!,
      ),
      home: child,
    );

/// Opens the follow-along runner from the plan's detail page.
Future<void> _openRunner(WidgetTester tester, LocalGymStore gym,
    {double scale = 1}) async {
  await tester.pumpWidget(_scaled(
      SessionDetailScreen(api: _PlanFakeApi(), gymStore: gym, planId: 'p1'),
      scale));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Start session'));
  await tester.pumpAndSettle();
  expect(find.text('Cat-Cow'), findsOneWidget);
}

Widget _wrap(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    );

Future<LocalGymStore> _gymStore(Directory dir) async {
  final store = LocalGymStore();
  await store.init(overrideDirectory: dir);
  return store;
}

void main() {
  // The plugin keeps the instance it first sees, so this precedes every test.
  setUpAll(() => WakelockPlusPlatformInterface.instance = _NoOpWakelock());

  testWidgets('the loading frame stands step rows, not a bare spinner',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('session_detail_loading');
    try {
      final gym = await _gymStore(dir);
      await tester.pumpWidget(_wrap(SessionDetailScreen(
          api: _HangingFakeApi(),
          gymStore: gym,
          planId: 'p1',
          titleHint: 'Morning Flow')));
      await tester.pump();

      expect(find.byType(ListSkeleton), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pump(const Duration(milliseconds: 400));
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets(
      'a fetch failure shows the error state with retry instead of a stuck spinner',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('session_detail_error');
    try {
      final api = _ThrowingFakeApi();
      final gym = await _gymStore(dir);
      await tester.pumpWidget(_wrap(SessionDetailScreen(
          api: api, gymStore: gym, planId: 'p1', titleHint: 'Morning Flow')));

      // The fake rejects on its first microtask, so the error frame is
      // already up by the first pump — there is no observable mid-fetch
      // spinner to assert on here.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text("Couldn't load this session plan."), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Session plan not found.'), findsNothing);

      // Retry must re-invoke the fetch; the fake keeps throwing, so prove
      // the refetch by call count rather than a transient spinner frame.
      expect(api.calls, 1);
      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(api.calls, 2);
      expect(find.text("Couldn't load this session plan."), findsOneWidget);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a null (not-found) result stays distinct from the error state',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('session_detail_notfound');
    try {
      final api = _NotFoundFakeApi();
      final gym = await _gymStore(dir);
      await tester.pumpWidget(_wrap(SessionDetailScreen(
          api: api, gymStore: gym, planId: 'p1', titleHint: 'Morning Flow')));

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Session plan not found.'), findsOneWidget);
      expect(find.text("Couldn't load this session plan."), findsNothing);
      expect(find.text('Retry'), findsNothing);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets('the read view lists a circuit under one heading per round',
      (tester) async {
    await tester.pumpWidget(
        _wrap(SessionDetailScreen(api: _CircuitFakeApi(), planId: 'p1')));
    await tester.pumpAndSettle();

    final round1 = find.text('Round 1 of 2');
    final round2 = find.text('Round 2 of 2');
    expect(round1, findsOneWidget);
    expect(round2, findsOneWidget);
    expect(find.text('Squat · 10 reps'), findsNWidgets(2));
    expect(find.text('Rest · 15s'), findsNWidgets(3));

    final lunges = find.text('Lunge · 10 reps');
    expect(lunges, findsNWidgets(2));
    final y = (Finder f) => tester.getTopLeft(f).dy;
    expect(y(round1), lessThan(y(lunges.first)));
    expect(y(lunges.first), lessThan(y(round2)));
    expect(y(round2), lessThan(y(lunges.last)));
  });

  group('follow-along runner', () {
    late Directory dir;
    late LocalGymStore gym;
    setUp(() async {
      dir = Directory.systemTemp.createTempSync('session_runner');
      gym = await _gymStore(dir);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    testWidgets('the close button asks before abandoning', (tester) async {
      await _openRunner(tester, gym);
      expect(find.byType(BackButton), findsNothing);

      await tester.tap(find.byTooltip('End session'));
      await tester.pumpAndSettle();
      expect(find.text('Discard session?'), findsOneWidget);
      await tester.tap(find.text('Resume'));
      await tester.pumpAndSettle();
      expect(find.text('Cat-Cow'), findsOneWidget,
          reason: 'Resume keeps the session running');

      await tester.tap(find.byTooltip('End session'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('Cat-Cow'), findsNothing);
      expect(find.text('Start session'), findsOneWidget,
          reason: 'back on the plan page');
      expect(gym.workouts, isEmpty, reason: 'a discarded run is not logged');
    });

    testWidgets('a circuit shows its round, and a rest previews the next move',
        (tester) async {
      var now = 1000000;
      final realClock = sessionRunnerClock;
      sessionRunnerClock = () => now;
      addTearDown(() => sessionRunnerClock = realClock);
      await tester.pumpWidget(_wrap(SessionDetailScreen(
          api: _CircuitFakeApi(), gymStore: gym, planId: 'p1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start session'));
      await tester.pumpAndSettle();

      expect(find.text('Squat'), findsOneWidget);
      expect(find.text('Round 1 of 2'), findsOneWidget);

      now += 800;
      await tester.tap(find.widgetWithText(FilledButton, 'Finish move'));
      await tester.pump();
      expect(find.text('Rest'), findsOneWidget);
      expect(find.textContaining('Next: Lunge'), findsOneWidget);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Skip'));
      await tester.pump();
      expect(find.text('Lunge'), findsOneWidget);
      now += 800;
      await tester.tap(find.widgetWithText(FilledButton, 'Finish move'));
      await tester.pump();
      expect(find.textContaining('Next: Squat'), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Skip'));
      await tester.pump();
      expect(find.text('Squat'), findsOneWidget);
      expect(find.text('Round 2 of 2'), findsOneWidget);

      await tester.tap(find.byTooltip('End session'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
    });

    testWidgets(
        'waits for Start, leads in, ignores a double tap, and pauses to switch sides',
        (tester) async {
      var now = 1000000;
      final realClock = sessionRunnerClock;
      sessionRunnerClock = () => now;
      addTearDown(() => sessionRunnerClock = realClock);
      Future<void> advance(int ms) async {
        now += ms;
        await tester.pump(const Duration(milliseconds: 300));
      }

      await tester.pumpWidget(_wrap(SessionDetailScreen(
          api: _PacingFakeApi(), gymStore: gym, planId: 'p1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start session'));
      await tester.pumpAndSettle();

      final startStep = find.byKey(const Key('session-start-step'));
      expect(find.textContaining('Pigeon'), findsOneWidget);
      expect(startStep, findsOneWidget);
      expect(find.text('Get ready'), findsNothing);
      expect(find.byKey(const Key('session-target')), findsOneWidget,
          reason: 'a waiting step says how long it is');
      expect(find.byType(FilledButton), findsOneWidget,
          reason: 'Start is the one filled button; Done would log a skip');

      await advance(5000);
      expect(startStep, findsOneWidget, reason: 'nothing counts before Start');

      await tester.tap(startStep);
      await tester.pump();
      expect(find.text('Get ready'), findsOneWidget);
      expect(find.byKey(const Key('session-lead-in-count')), findsOneWidget);
      expect(find.text('3'), findsOneWidget);

      await advance(1000);
      expect(find.text('2'), findsOneWidget);

      final pause = find.widgetWithText(OutlinedButton, 'Pause');
      await tester.ensureVisible(pause);
      await tester.tap(pause);
      await tester.pump();
      final resume = find.widgetWithText(OutlinedButton, 'Resume');
      expect(resume, findsOneWidget);
      await tester.tap(resume);
      await tester.pump();
      expect(resume, findsOneWidget,
          reason: 'a second tap inside the guard window is ignored');

      await advance(800);
      await tester.tap(resume);
      await tester.pump();
      expect(find.widgetWithText(OutlinedButton, 'Pause'), findsOneWidget);

      await advance(2000);
      expect(find.text('Get ready'), findsNothing);
      expect(find.text('2s'), findsOneWidget);

      await advance(2000);
      expect(find.text('Switch sides'), findsOneWidget);
      expect(startStep, findsNothing,
          reason: 'the right side follows a switch pause, not a wait');

      await advance(3000);
      expect(find.text('Switch sides'), findsNothing);
      await advance(2000);
      expect(find.text('Child pose'), findsOneWidget);
      expect(startStep, findsOneWidget);

      await tester.tap(find.byTooltip('End session'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('Child pose'), findsNothing);
    });

    testWidgets('a hold, rest, repeat is followed by ear on one Start',
        (tester) async {
      // An earlier test can leave the plugin's cached instance unresolved.
      SharedPreferences.setMockInitialValues({});
      var now = 1000000;
      final realClock = sessionRunnerClock;
      sessionRunnerClock = () => now;
      addTearDown(() => sessionRunnerClock = realClock);
      final spoken = _SpokenLines(tester);
      // One second of the clock; returns what was said in it.
      Future<List<String>> second() async {
        now += 1000;
        await tester.pump(const Duration(milliseconds: 300));
        final said = spoken.take()..remove('<stop>');
        await spoken.finish();
        return said;
      }

      Future<List<String>> seconds(int count) async =>
          [for (var i = 0; i < count; i++) ...await second()];

      await tester.pumpWidget(_wrap(SessionDetailScreen(
          api: _RepeatsFakeApi(), gymStore: gym, planId: 'p1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start session'));
      await tester.pumpAndSettle();
      expect(spoken.take(),
          ['Curl-up. Round 1 of 2. 10 seconds. Low back stays put']);
      await spoken.finish();

      await tester.tap(find.byKey(const Key('session-start-step')));
      await tester.pump();
      expect(spoken.take(), ['3']);
      await spoken.finish();
      expect(await seconds(3), ['2', '1', 'Go']);
      expect(await seconds(10),
          ['3', '2', '1', 'Rest. 10 seconds. Next: Curl-up']);
      expect(await seconds(10),
          ['3', '2', '1', 'Go. Round 2 of 2. 10 seconds']);
      expect(find.byKey(const Key('session-start-step')), findsNothing);
      expect(await seconds(10), ['3', '2', '1', 'Session complete']);
      // Closing the player needs the fake clock and saving needs the real one,
      // so this alternates them, where pumpUntil moves only the real one.
      final saved = find.text('Session saved');
      for (var i = 0; i < 200 && saved.evaluate().isEmpty; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(saved, findsOneWidget);
      expect(gym.workouts, hasLength(1));
    });

    testWidgets(
        'says the switch and the name in one line, and counts without cutting it',
        (tester) async {
      var now = 1000000;
      final realClock = sessionRunnerClock;
      sessionRunnerClock = () => now;
      addTearDown(() => sessionRunnerClock = realClock);
      final spoken = _SpokenLines(tester);
      Future<void> advance(int ms) async {
        now += ms;
        await tester.pump(const Duration(milliseconds: 300));
      }

      await tester.pumpWidget(_wrap(SessionDetailScreen(
          api: _CuedFakeApi(), gymStore: gym, planId: 'p1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start session'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(spoken.take(), ['Leg swings (Left)'],
          reason: 'the name is not cut off by the count, and the cue waits');

      // The "3" waited its turn; on a phone the name outlasts it.
      await spoken.finish();
      await spoken.finish();
      spoken.take();
      await advance(1000);
      expect(spoken.take(), ['2']);
      await spoken.finish();
      await advance(1000);
      expect(spoken.take(), ['1']);
      await spoken.finish();
      await advance(1000);
      expect(spoken.take(), ['Go. 10 seconds. Hold a wall']);
      await spoken.finish();

      await advance(7000);
      expect(spoken.take(), ['3']);
      await spoken.finish();
      await advance(1000);
      expect(spoken.take(), ['2']);
      await spoken.finish();
      await advance(1000);
      expect(spoken.take(), ['1']);
      await spoken.finish();

      await advance(1000);
      expect(find.text('Switch sides'), findsOneWidget);
      expect(spoken.take(), ['Switch sides. Leg swings (Right)']);
      await spoken.finish();
      await advance(3000);
      expect(find.text('Switch sides'), findsNothing);
      expect(spoken.take(), ['Go. 10 seconds'],
          reason: 'the right side starts out loud too');

      await tester.tap(find.byTooltip('End session'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
    });

    testWidgets('the system back asks too', (tester) async {
      await _openRunner(tester, gym);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Discard session?'), findsOneWidget);
      await tester.tap(find.text('Resume'));
      await tester.pumpAndSettle();
      expect(find.text('Cat-Cow'), findsOneWidget);
    });

    testWidgets('the runner controls clear a 48 dp navigation bar',
        (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(bottom: 48);
      tester.view.viewPadding = const FakeViewPadding(bottom: 48);
      addTearDown(tester.view.reset);
      await _openRunner(tester, gym);

      final abandon = find.widgetWithText(TextButton, 'End session');
      await tester.ensureVisible(abandon);
      await tester.pumpAndSettle();
      for (final control in [
        // The fixture has one step, so the button ends the session.
        find.widgetWithText(FilledButton, 'Finish session'),
        find.widgetWithText(OutlinedButton, 'Skip'),
        abandon,
      ]) {
        expect(tester.getRect(control).bottom, lessThanOrEqualTo(640 - 48),
            reason: '$control sits under the navigation bar');
      }
    });

    testWidgets('the title is not cut at 2x text on a 320 dp phone',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _openRunner(tester, gym, scale: 2);
      expect(tester.takeException(), isNull);

      final heading = find.descendant(
          of: find.byType(PageHeading), matching: find.text(_longTitle));
      expect(heading, findsOneWidget);
      expect(tester.renderObject<RenderParagraph>(heading).didExceedMaxLines,
          isFalse);
      final abandon = find.widgetWithText(TextButton, 'End session');
      await tester.ensureVisible(abandon);
      await tester.pumpAndSettle();
      expect(tester.getRect(abandon).bottom, lessThanOrEqualTo(640));
    });
  });
}
