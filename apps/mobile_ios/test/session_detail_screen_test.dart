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

import '../lib/exercise_demo_gate.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/screens/session_detail_screen.dart';
import '../lib/session_outline.dart';
import '../lib/widgets/session_progress_strip.dart';

import 'exercise_demo_gate_on.dart';
import 'pump_until.dart';
import 'store_write_watch.dart';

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
            repeats: 1,
            sideOrder: 'alternate',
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
              repeats: 1,
              sideOrder: 'alternate',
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
            repeats: 1,
            sideOrder: 'alternate',
          ),
          SessionPlanItemRow(
            id: 'i1',
            planId: id,
            position: 1,
            movementName: 'Child pose',
            kind: 'hold',
            durationS: 2,
            perSide: false,
            repeats: 1,
            sideOrder: 'alternate',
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
            repeats: 1,
            sideOrder: 'alternate',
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
            repeats: 1,
            sideOrder: 'alternate',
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

/// Puts the runner on a clock that moves only when the returned function is
/// called, in milliseconds.
void Function(int) useFakeRunnerClock() {
  var now = 1000000;
  final real = sessionRunnerClock;
  sessionRunnerClock = () => now;
  addTearDown(() => sessionRunnerClock = real);
  return (ms) => now += ms;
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

  testWidgets('the plan page offers a how-to for a movement with a drawing, '
      'only behind the gate', (tester) async {
    final gym = LocalGymStore();
    await tester.pumpWidget(_wrap(SessionDetailScreen(
        api: _CircuitFakeApi(), gymStore: gym, planId: 'p1')));
    await tester.pumpAndSettle();
    expect(find.text('Squat'), findsOneWidget);
    expect(find.text('Lunge'), findsOneWidget);
    expect(exerciseHowToEntry, findsNothing);

    exerciseDemosOnFor(['Squat']);
    await tester.pump();
    expect(exerciseHowToEntry, findsOneWidget);
    expect(find.byKey(const Key('exercise-demo-figure')), findsNothing);

    exerciseDemosGateValue.value = false;
    await tester.pump();
    expect(exerciseHowToEntry, findsNothing);
  });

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

  testWidgets('the plan page lists a circuit once, with its rounds and rests',
      (tester) async {
    final gym = LocalGymStore();
    await tester.pumpWidget(_wrap(SessionDetailScreen(
        api: _CircuitFakeApi(), gymStore: gym, planId: 'p1')));
    await tester.pumpAndSettle();

    expect(find.text('Block 1'), findsOneWidget);
    expect(find.text('2 rounds · 15 s rest between movements · 15 s between rounds'),
        findsOneWidget);
    expect(find.text('Squat'), findsOneWidget);
    expect(find.text('Lunge'), findsOneWidget);
    expect(find.text('10 reps'), findsNWidgets(2));
    expect(find.text('Repeat 2 times, resting 15 s in between'), findsOneWidget);
    expect(find.text('Runs on by itself'), findsOneWidget);
    expect(find.text('Private'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Start session'), findsOneWidget);
  });

  testWidgets('a per-side hold says so in its amount', (tester) async {
    await tester.pumpWidget(
        _wrap(SessionDetailScreen(api: _PacingFakeApi(), planId: 'p1')));
    await tester.pumpAndSettle();
    expect(find.text('2 s each side'), findsOneWidget);
    expect(find.text('2 s'), findsOneWidget);
    expect(find.text('Waits for Start'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing,
        reason: 'no gym store, so nowhere to log a run');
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
      expect(find.text('End session?'), findsOneWidget);
      expect(find.textContaining('nothing to save'), findsOneWidget);
      expect(find.text('Review and save'), findsNothing);
      await tester.tap(find.text('Keep going'));
      await tester.pumpAndSettle();
      expect(find.text('Cat-Cow'), findsOneWidget,
          reason: 'Keep going keeps the session running');

      await tester.tap(find.byTooltip('End session'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('session-step-name')), findsNothing);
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

      final next = find.byKey(const Key('session-next'));
      Finder inNext(String text) =>
          find.descendant(of: next, matching: find.textContaining(text));
      Future<void> press(String label) async {
        now += 800;
        await tester.tap(find.widgetWithText(FilledButton, label));
        await tester.pump();
      }

      expect(inNext('Rest · 15\u00A0s · Then Lunge'), findsOneWidget);
      expect(find.text('Movement 1 of 2'), findsOneWidget);
      await press('Finish move');
      expect(find.byKey(const Key('session-step-name')), findsOneWidget);
      expect(find.text('Then Lunge'), findsOneWidget);
      expect(inNext('Lunge'), findsOneWidget);
      expect(find.byKey(const Key('session-skip')), findsNothing,
          reason: 'ending a rest is skipping it');
      expect(find.text('Movement 2 of 2'), findsOneWidget,
          reason: 'on a rest the movement coming next is the current one');

      await press('End rest');
      expect(find.text('Lunge'), findsOneWidget);
      await press('Finish move');
      expect(find.text('Then Squat'), findsOneWidget);
      await press('End rest');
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
      expect(tester.widget<Text>(find.byKey(const Key('session-step-name'))).data,
          'Pigeon');
      expect(find.text('Left side'), findsOneWidget);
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
      expect(find.text('Paused'), findsNothing);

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
      expect(find.text('Hold'), findsOneWidget);
      expect(
          tester.widget<Text>(find.byKey(const Key('session-remaining'))).data,
          '2');

      await advance(2000);
      expect(find.text('Switch sides'), findsOneWidget);
      expect(find.text('Right side'), findsOneWidget);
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
      expect(find.byKey(const Key('session-step-name')), findsNothing);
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
      expect(await seconds(3), ['2', '1', 'Hold']);
      expect(await seconds(10),
          ['3', '2', '1', 'Rest. 10 seconds. Next: Curl-up']);
      expect(await seconds(10),
          ['3', '2', '1', 'Hold. Round 2 of 2. 10 seconds']);
      expect(find.byKey(const Key('session-start-step')), findsNothing);
      expect(await seconds(10), ['3', '2', '1', 'Session complete']);
      await tester.pumpAndSettle();
      expect(gym.workouts, isEmpty, reason: 'nothing is logged before Save');
      expect(find.text('Session complete'), findsOneWidget);
      expect(find.text('20 / 20 s'), findsOneWidget);
      await tester.tap(find.byKey(const Key('session-summary-save')));
      // Closing the player needs the fake clock; saving needs the real one.
      await tester.pumpAndSettle();
      await pumpUntil(
        tester,
        () => find.text('Session saved').evaluate().isNotEmpty,
        describe: 'the session to be saved',
      );
      expect(gym.workouts, hasLength(1));
      await pumpUntilStoreWritesSettle(tester);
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
      expect(find.text('End session?'), findsOneWidget);
      await tester.tap(find.text('Keep going'));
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

      for (final control in [
        // The fixture has one step, so the button ends the session.
        find.widgetWithText(FilledButton, 'Finish session'),
        find.widgetWithText(OutlinedButton, 'Skip'),
        find.byKey(const Key('session-next')),
      ]) {
        expect(tester.getRect(control).bottom, lessThanOrEqualTo(640 - 48),
            reason: '$control sits under the navigation bar');
      }
    });

    testWidgets('nothing is cut or out of reach at 2x text on a 320 dp phone',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final advance = useFakeRunnerClock();
      await _openRunner(tester, gym, scale: 2);
      advance(800);
      expect(tester.takeException(), isNull);

      final heading = find.descendant(
          of: find.byType(PageHeading), matching: find.text('Movement 1 of 1'));
      expect(heading, findsOneWidget);
      expect(tester.renderObject<RenderParagraph>(heading).didExceedMaxLines,
          isFalse);
      for (final control in [
        find.widgetWithText(FilledButton, 'Finish session'),
        find.widgetWithText(OutlinedButton, 'Skip'),
      ]) {
        final rect = tester.getRect(control);
        expect(rect.bottom, lessThanOrEqualTo(640));
        expect(rect.height, greaterThanOrEqualTo(48));
      }
      final count = tester.getRect(find.byKey(const Key('session-target')));
      expect(count.top, greaterThanOrEqualTo(0));
      expect(
          count.bottom,
          lessThanOrEqualTo(tester
              .getRect(find.widgetWithText(FilledButton, 'Finish session'))
              .top),
          reason: 'the number is in sight without scrolling');
      await tester.ensureVisible(find.byKey(const Key('session-next')));
      await tester.pumpAndSettle();

      // The summary at the same size.
      await tester.tap(find.widgetWithText(FilledButton, 'Finish session'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('session-summary-save')), findsOneWidget);
      await tester.drag(find.byKey(const Key('session-summary')),
          const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(find.text('Cat-Cow'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Back and Restart are in the menu, each saying what it does',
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
      now += 800;
      await tester.tap(find.byKey(const Key('session-done')));
      await tester.pump();
      now += 800;
      await tester.tap(find.byKey(const Key('session-done')));
      await tester.pump();
      expect(find.text('Lunge'), findsOneWidget);
      expect(find.text('Back to the one before'), findsNothing);

      now += 800;
      await tester.tap(find.byKey(const Key('session-menu')));
      await tester.pumpAndSettle();
      expect(find.text('Restart this movement'), findsOneWidget);
      expect(find.text('Start it again from the countdown.'), findsOneWidget);
      await tester.tap(find.text('Back to the one before'));
      await tester.pumpAndSettle();
      expect(find.text('Rest'), findsWidgets);
    });

    testWidgets(
        'ending early opens a summary that can be left, and saves a partial',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      var now = 1000000;
      final realClock = sessionRunnerClock;
      sessionRunnerClock = () => now;
      addTearDown(() => sessionRunnerClock = realClock);
      await tester.pumpWidget(_wrap(SessionDetailScreen(
          api: _CircuitFakeApi(), gymStore: gym, planId: 'p1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start session'));
      await tester.pumpAndSettle();
      now += 60000;
      await tester.tap(find.byKey(const Key('session-done')));
      await tester.pump();

      Future<void> review() async {
        await tester.tap(find.byTooltip('End session'));
        await tester.pumpAndSettle();
        expect(find.textContaining('You have done all or part of 1 of 2 movements.'),
            findsOneWidget);
        await tester.tap(find.byKey(const Key('session-end-review')));
        await tester.pumpAndSettle();
      }

      await review();
      expect(find.text('Partly done'), findsWidgets);
      expect(find.text('1:00 of 0:45 planned'), findsOneWidget);
      // Time spent reading the summary is not training time.
      now += 300000;
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Then Lunge'), findsOneWidget,
          reason: 'back on the rest the session was ended on');

      await review();
      expect(find.text('1:00 of 0:45 planned'), findsOneWidget);
      // One round of two done: the movement opens to show which.
      await tester.tap(find.text('Squat'));
      await tester.pumpAndSettle();
      expect(find.text('Round 1 of 2 · Done'), findsOneWidget);
      expect(find.text('Round 2 of 2 · Not reached'), findsOneWidget);

      await tester.tap(find.byKey(const Key('session-summary-save')));
      await tester.pumpAndSettle();
      await pumpUntil(
        tester,
        () => find.text('Partial workout saved').evaluate().isNotEmpty,
        describe: 'the session to be saved',
      );
      final metadata = gym.workouts.single.row['metadata'] as Map;
      expect(metadata['session_adherence'], 'partial');
      expect(gym.workouts.single.row['duration_s'], 60);
      await pumpUntilStoreWritesSettle(tester);
    });

    testWidgets('leaving a finished run asks before it is thrown away',
        (tester) async {
      final advance = useFakeRunnerClock();
      await _openRunner(tester, gym);
      advance(800);
      await tester.tap(find.byKey(const Key('session-done')));
      await tester.pumpAndSettle();
      expect(find.text('Session complete'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Discard session?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('session-summary-discard')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Discard').last);
      await tester.pumpAndSettle();
      expect(find.text('Start session'), findsOneWidget);
      expect(gym.workouts, isEmpty);
    });

    testWidgets('a demonstration sits above the name when there is one',
        (tester) async {
      await tester.pumpWidget(_wrap(SessionDetailScreen(
        api: _PlanFakeApi(),
        gymStore: gym,
        planId: 'p1',
        demonstration: (_, step) => Text('how to ${step.movementName}'),
      )));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start session'));
      await tester.pumpAndSettle();
      expect(
          tester.getBottomLeft(find.text('how to Cat-Cow')).dy,
          lessThanOrEqualTo(tester
              .getTopLeft(find.byKey(const Key('session-step-name')))
              .dy));
    });
  });

  testWidgets('the progress strip is one sentence, and each status one mark',
      (tester) async {
    final semantics = tester.ensureSemantics();
    MovementProgress movement(String id, MovementStatus status) =>
        MovementProgress(
          id: id,
          name: id,
          status: status,
          steps: const [],
          completedSteps: 0,
          plannedS: 0,
          actualS: 0,
        );
    await tester.pumpWidget(_wrap(Scaffold(
      body: SessionProgressStrip(
        progress: SessionProgress(
          blocks: [
            SessionProgressBlock(id: 'w', name: 'Warm-up', movements: [
              movement('a', MovementStatus.done),
              movement('b', MovementStatus.skipped),
            ]),
            SessionProgressBlock(id: 'c', name: 'Circuit', movements: [
              movement('c', MovementStatus.partial),
              movement('d', MovementStatus.current),
              movement('e', MovementStatus.upcoming),
            ]),
          ],
          total: 5,
          currentNumber: 4,
          done: 1,
          partial: 1,
          skipped: 1,
          notReached: 1,
        ),
      ),
    )));
    expect(
        find.bySemanticsLabel(
            'Movement 4 of 5. 1 completed, 1 skipped. 1 partly done.'),
        findsOneWidget);
    expect(find.text('Warm-up'), findsOneWidget);
    expect(
        tester
            .widgetList<MovementMark>(find.byType(MovementMark))
            .map((m) => m.status),
        [
          MovementStatus.done,
          MovementStatus.skipped,
          MovementStatus.partial,
          MovementStatus.current,
          MovementStatus.upcoming,
        ]);
    semantics.dispose();
  });
}
