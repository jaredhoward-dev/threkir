import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/screens/session_detail_screen.dart';
import '../lib/session_pacing.dart';
import '../lib/session_resume.dart';
import '../lib/session_resume_store.dart';
import '../lib/session_steps.dart';
import '../lib/widgets/undo_bar.dart';
import 'app_font.dart';
import 'pump_until.dart';
import 'store_write_watch.dart';

class _NoOpWakelock extends WakelockPlusPlatformInterface {
  bool _on = false;

  @override
  bool get isMock => true;

  @override
  Future<void> toggle({required bool enable}) async => _on = enable;

  @override
  Future<bool> get enabled async => _on;
}

class _MemoryResumeStore extends SessionResumeStore {
  final Map<String, SessionResumeRecord> records = {};
  int loads = 0;

  /// The phone will not store anything.
  bool full = false;

  @override
  Future<SessionResumeRecord?> load(String userId) async {
    loads++;
    return records[userId];
  }

  @override
  Future<bool> save(String userId, SessionResumeRecord record) async {
    if (full) return false;
    records[userId] = record;
    return true;
  }

  @override
  Future<void> clear(String userId) async => records.remove(userId);
}

final _updatedAt = DateTime.utc(2026, 12, 18, 10);

/// Two timed holds then a reps move, waiting for Start between steps.
class _PlanApi extends ApiClient {
  _PlanApi({this.checkinLabel, this.consented = false, this.discipline});

  final String? checkinLabel;
  final String? discipline;
  final bool consented;

  @override
  String? get userId => 'me';

  @override
  Future<bool> fetchHealthDataConsented() async => consented;

  @override
  Future<
    ({
      SessionPlanRow plan,
      List<SessionPlanBlockRow> blocks,
      List<SessionPlanItemRow> items,
      bool isOfficial,
    })?
  >
  fetchSessionPlan(String id) async => (
    plan: SessionPlanRow(
      id: id,
      authorId: 'me',
      title: 'Hips',
      discipline: discipline,
      isPublic: false,
      waitBetweenSteps: true,
      fromClubTemplate: false,
      checkinLabel: checkinLabel,
      createdAt: _updatedAt,
      updatedAt: _updatedAt,
    ),
    blocks: const <SessionPlanBlockRow>[],
    items: [
      SessionPlanItemRow(
        id: 'i0',
        planId: id,
        position: 0,
        movementName: 'Pigeon',
        kind: 'hold',
        durationS: 30,
        perSide: false,
        repeats: 1,
        sideOrder: 'alternate',
      ),
      SessionPlanItemRow(
        id: 'i1',
        planId: id,
        position: 1,
        movementName: 'Frog',
        kind: 'hold',
        durationS: 30,
        perSide: false,
        repeats: 1,
        sideOrder: 'alternate',
      ),
      SessionPlanItemRow(
        id: 'i2',
        planId: id,
        position: 2,
        movementName: 'Squat',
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

class _SwitchingApi extends _PlanApi {
  String? user = 'me';

  @override
  String? get userId => user;
}

const _wallNow = 1797600000000;

ResumeResult _done(String itemId, String name, int? seconds) => ResumeResult(
  key: '$itemId:1',
  itemId: itemId,
  movementName: name,
  kind: seconds == null ? SessionItemKind.reps : SessionItemKind.hold,
  side: null,
  round: 1,
  targetDurationS: seconds,
  actualDurationS: seconds,
  status: SessionStepStatus.completed,
);

SessionResumeRecord _record({
  int savedAtMs = _wallNow - 60000,
  String planId = 'p1',
  PacingPhase phase = PacingPhase.running,
  ResumeCheckin? checkin,
  List<ResumeResult>? results,
}) => SessionResumeRecord(
  planId: planId,
  planUpdatedAt: _updatedAt.toIso8601String(),
  planTitle: 'Hips',
  stepIndex: 1,
  stepKey: 'i1:1',
  phase: phase,
  startedAtMs: _wallNow - 600000,
  savedAtMs: savedAtMs,
  activeMs: 95400,
  results:
      results ??
      const [
        ResumeResult(
          key: 'i0:1',
          itemId: 'i0',
          movementName: 'Pigeon',
          kind: SessionItemKind.hold,
          side: null,
          round: 1,
          targetDurationS: 30,
          actualDurationS: 30,
          status: SessionStepStatus.completed,
        ),
      ],
  checkin: checkin,
  workoutId: 'w-rec',
);

Widget _wrap(Widget child, [ThemeData? theme]) => MaterialApp(
  theme: theme,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: child,
);

void main() {
  late Directory dir;
  late LocalGymStore gym;
  late _MemoryResumeStore resume;
  var monotonic = 0;

  const tts = MethodChannel('flutter_tts');
  setUp(() {
    WakelockPlusPlatformInterface.instance = _NoOpWakelock();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(tts, (call) async => 1);
  });
  tearDown(() => TestDefaultBinaryMessengerBinding
      .instance.defaultBinaryMessenger
      .setMockMethodCallHandler(tts, null));

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('session_resume_prompt');
    gym = LocalGymStore();
    await gym.init(overrideDirectory: dir);
    resume = _MemoryResumeStore();
    monotonic = 1000000;
    final realClock = sessionRunnerClock;
    final realWall = sessionWallClock;
    sessionRunnerClock = () => monotonic;
    sessionWallClock = () => _wallNow;
    addTearDown(() {
      sessionRunnerClock = realClock;
      sessionWallClock = realWall;
      dir.deleteSync(recursive: true);
    });
  });

  Future<void> open(
    WidgetTester tester, {
    ApiClient? api,
    ThemeData? theme,
  }) async {
    await tester.pumpWidget(
      _wrap(
        SessionDetailScreen(
          api: api ?? _PlanApi(),
          gymStore: gym,
          planId: 'p1',
          resumeStore: resume,
        ),
        theme,
      ),
    );
    await pumpUntil(
      tester,
      () => find.text('Hips').evaluate().isNotEmpty,
      describe: 'the plan to load',
    );
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('Resume lands on the recorded step, waiting for Start', (
    tester,
  ) async {
    resume.records['me'] = _record();
    await open(tester);
    await pumpUntil(
      tester,
      () => find.text('Resume Hips at step 2?').evaluate().isNotEmpty,
      describe: 'the resume prompt',
    );

    await tester.tap(find.byKey(const ValueKey('session-resume')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(
        tester.widget<Text>(find.byKey(const Key('session-step-name'))).data,
        'Frog');
    expect(
      find.byKey(const Key('session-start-step')),
      findsOneWidget,
      reason: 'a resumed step waits for Start, never mid-countdown',
    );
    expect(find.byKey(const Key('session-lead-in')), findsNothing);
  });

  testWidgets('a session open over a sign-out is filed for nobody else', (
    tester,
  ) async {
    resume.records['me'] = _record();
    final api = _SwitchingApi();
    await open(tester, api: api);
    await pumpUntil(
      tester,
      () => find.byKey(const ValueKey('session-resume')).evaluate().isNotEmpty,
      describe: 'the resume prompt',
    );
    await tester.tap(find.byKey(const ValueKey('session-resume')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    resume.records.clear();
    api.user = 'them';
    await tester.tap(find.byKey(const Key('session-start-step')));
    await tester.pump();
    monotonic += 6000;
    await tester.pump(const Duration(seconds: 6));
    expect(resume.records, isEmpty);

    api.user = 'me';
    monotonic += 6000;
    await tester.pump(const Duration(seconds: 6));
    expect(resume.records.keys, ['me']);
  });

  testWidgets('an offer left from before a sign-out is not taken up', (
    tester,
  ) async {
    resume.records['me'] = _record();
    final api = _SwitchingApi();
    await open(tester, api: api);
    await pumpUntil(
      tester,
      () => find.byKey(const ValueKey('session-resume')).evaluate().isNotEmpty,
      describe: 'the resume prompt',
    );
    api.user = 'them';
    await tester.tap(find.byKey(const ValueKey('session-resume')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('session-step-name')), findsNothing);
    expect(find.byKey(const ValueKey('session-resume-offer')), findsNothing);
    expect(resume.records.keys, ['me']);
  });

  testWidgets('Save as partial logs the steps done and the time spent', (
    tester,
  ) async {
    resume.records['me'] = _record();
    await open(tester);
    await pumpUntil(
      tester,
      () => find
          .byKey(const ValueKey('session-resume-save-partial'))
          .evaluate()
          .isNotEmpty,
      describe: 'the resume prompt',
    );

    await tester.tap(find.byKey(const ValueKey('session-resume-save-partial')));
    await pumpUntil(
      tester,
      () => gym.workouts.isNotEmpty,
      describe: 'the partial workout to be logged',
    );

    final logged = gym.workouts.single;
    expect(
      logged.row['duration_s'],
      95,
      reason: 'the measured time, not the plan estimate',
    );
    expect(logged.id, 'w-rec', reason: 'logged under the record\'s id');
    expect(
      logged.row['started_at'],
      DateTime.fromMillisecondsSinceEpoch(
        _wallNow - 600000,
        isUtc: true,
      ).toIso8601String(),
      reason: 'the day it ran, not the day it was saved',
    );
    expect(logged.sets.map((s) => s['exercise_name']), ['Pigeon']);
    expect((logged.row['metadata'] as Map)['session_adherence'], 'partial');
    await pumpUntil(
      tester,
      () => resume.records.isEmpty,
      describe: 'the record to be cleared',
    );
    expect(find.byKey(const ValueKey('session-resume-offer')), findsNothing);
    await pumpUntilStoreWritesSettle(tester);
  });

  testWidgets('an expired record offers Save as partial and Discard only', (
    tester,
  ) async {
    resume.records['me'] = _record(
      savedAtMs: _wallNow - sessionResumeTtlMs - 1,
    );
    await open(tester);
    await pumpUntil(
      tester,
      () => find.textContaining('more than 12 hours ago').evaluate().isNotEmpty,
      describe: 'the expired prompt',
    );
    expect(find.byKey(const ValueKey('session-resume')), findsNothing);
    expect(
      find.byKey(const ValueKey('session-resume-save-partial')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('session-resume-discard')));
    await tester.pump();
    expect(find.byKey(const ValueKey('session-resume-offer')), findsNothing);
    await tester.runAsync(undoQueue.flush);
    await pumpUntil(
      tester,
      () => resume.records.isEmpty,
      describe: 'the discarded record to be cleared',
    );
  });

  testWidgets('the runner records its progress after every step', (
    tester,
  ) async {
    await open(tester);
    expect(find.byKey(const ValueKey('session-resume-offer')), findsNothing);
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();
    expect(find.text('Pigeon'), findsWidgets);

    monotonic += 800;
    await tester.tap(find.byKey(const Key('session-start-step')));
    await tester.pump();
    monotonic += 5000;
    await tester.tap(find.widgetWithText(OutlinedButton, 'Skip'));
    await tester.pump();

    final saved = resume.records['me'];
    expect(saved, isNotNull);
    expect(saved!.stepIndex, 1);
    expect(saved.stepKey, 'i1:1');
    expect(saved.results.single.status, SessionStepStatus.skipped);
    expect(saved.activeMs, 5800);
    expect(saved.planUpdatedAt, _updatedAt.toIso8601String());
  });

  testWidgets(
    'a finished run whose save failed offers Finish saving, logs its verdict and the asked question, and only once',
    (tester) async {
      final all = [
        _done('i0', 'Pigeon', 30),
        _done('i1', 'Frog', 30),
        _done('i2', 'Squat', null),
      ];
      resume.records['me'] = _record(
        phase: PacingPhase.done,
        checkin: const ResumeCheckin(label: 'Old question', score: 6),
        results: all,
      );
      await open(
        tester,
        api: _PlanApi(checkinLabel: 'New question', consented: true),
      );
      await pumpUntil(
        tester,
        () => find
            .byKey(const ValueKey('session-resume-finish-saving'))
            .evaluate()
            .isNotEmpty,
        describe: 'the finish-saving prompt',
      );
      expect(find.textContaining("wasn't saved"), findsOneWidget);
      expect(find.byKey(const ValueKey('session-resume')), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey('session-resume-finish-saving')),
      );
      await pumpUntil(
        tester,
        () => gym.workouts.isNotEmpty,
        describe: 'the finished workout to be logged',
      );
      final logged = gym.workouts.single;
      final metadata = logged.row['metadata'] as Map;
      expect(
        metadata['session_adherence'],
        'completed',
        reason: 'a done record logs the verdict it earned',
      );
      expect(
        metadata['session_checkin'],
        {'label': 'Old question', 'score': 6},
        reason: 'the score keeps the question it answered',
      );
      await pumpUntil(
        tester,
        () => resume.records.isEmpty,
        describe: 'the record to be cleared',
      );

      resume.records['me'] = _record(phase: PacingPhase.done, results: all);
      await tester.pumpWidget(const SizedBox());
      await open(tester);
      await pumpUntil(
        tester,
        () => find
            .byKey(const ValueKey('session-resume-finish-saving'))
            .evaluate()
            .isNotEmpty,
        describe: 'the prompt again',
      );
      await tester.tap(
        find.byKey(const ValueKey('session-resume-finish-saving')),
      );
      await pumpUntil(
        tester,
        () => resume.records.isEmpty,
        describe: 'the retried save to clear the record',
      );
      expect(
        gym.workouts,
        hasLength(1),
        reason: 'a retry under the same id is not a second workout',
      );
      await pumpUntilStoreWritesSettle(tester);
    },
  );

  String? shownSeconds(WidgetTester tester) => tester
      .widget<Text>(find.byKey(const Key('session-remaining')))
      .data;

  Future<void> startPigeon(WidgetTester tester) async {
    await open(tester);
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();
    monotonic += 800;
    await tester.tap(find.byKey(const Key('session-start-step')));
    await tester.pump();
    monotonic += 3000;
    await tester.pump(const Duration(milliseconds: 300));
    expect(shownSeconds(tester), '30');
  }

  testWidgets('ending early saves what was done as partial', (tester) async {
    await startPigeon(tester);
    monotonic += 20000;
    await tester.tap(find.widgetWithText(FilledButton, 'Finish move'));
    await tester.pump();
    monotonic += 800;
    await tester.tap(find.widgetWithText(OutlinedButton, 'Skip'));
    await tester.pump();
    expect(find.text('Squat'), findsOneWidget);

    await tester.tap(find.byTooltip('End session'));
    await tester.pumpAndSettle();
    expect(find.text('End session?'), findsOneWidget);
    expect(find.text('Keep going'), findsOneWidget);
    expect(find.text('Discard'), findsOneWidget);
    await tester.tap(find.byKey(const Key('session-end-review')));
    await tester.pumpAndSettle();
    expect(gym.workouts, isEmpty, reason: 'the summary comes first');
    expect(find.text('Stopped early'), findsOneWidget);
    expect(find.text('20 / 30 s'), findsOneWidget);
    await tester.tap(find.byKey(const Key('session-summary-save')));
    await pumpUntil(
      tester,
      () => gym.workouts.isNotEmpty,
      describe: 'the partial workout to be logged',
    );

    final logged = gym.workouts.single;
    final metadata = logged.row['metadata'] as Map;
    expect(metadata['session_adherence'], 'partial');
    expect(
      [
        for (final r in metadata['session_step_results'] as List)
          (r['movement_name'], r['status'], r['actual_duration_s']),
      ],
      [('Pigeon', 'completed', 20), ('Frog', 'skipped', 0)],
      reason: 'a step never reached has no row, a skipped one says so',
    );
    expect(
      logged.sets.map((s) => s['exercise_name']),
      ['Pigeon'],
      reason: 'only what was completed is logged as an exercise',
    );
    expect(logged.row['duration_s'], 25, reason: 'the time spent');
    await pumpUntil(
      tester,
      () => resume.records.isEmpty,
      describe: 'the record to be cleared',
    );
    await pumpUntilStoreWritesSettle(tester);
  });

  testWidgets('with nothing completed there is nothing to save', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Skip'));
    await tester.pump();
    await tester.tap(find.byTooltip('End session'));
    await tester.pumpAndSettle();
    expect(find.textContaining('nothing to save'), findsOneWidget);
    expect(find.byKey(const Key('session-end-review')), findsNothing);
  });

  testWidgets('the clock holds while the end dialog is open', (tester) async {
    await startPigeon(tester);
    monotonic += 5000;
    await tester.tap(find.byTooltip('End session'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    monotonic += 60000;
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Pigeon'), findsOneWidget,
        reason: 'the step must not run out behind the dialog');

    await tester.tap(find.text('Keep going'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(shownSeconds(tester), '25');
    expect(find.widgetWithText(OutlinedButton, 'Pause'), findsOneWidget,
        reason: 'keeping going picks the clock back up');
  });

  testWidgets('a finished run left on its summary is offered back to save', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      monotonic += 800;
      await tester.tap(find.byKey(const Key('session-skip')));
      await tester.pump();
    }
    monotonic += 800;
    await tester.tap(find.byKey(const Key('session-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('session-summary')), findsOneWidget);
    expect(resume.records['me']!.phase, PacingPhase.done);

    // The app is closed here and the plan opened again.
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    await pumpUntil(
      tester,
      () => find
          .byKey(const ValueKey('session-resume-finish-saving'))
          .evaluate()
          .isNotEmpty,
      describe: 'the finish-saving prompt',
    );
    expect(find.byType(FilledButton), findsOneWidget,
        reason: 'Finish saving is the page\'s one filled button');
  });

  for (final consented in [true, false]) {
    testWidgets(
      'the summary ${consented ? 'shows' : 'hides'} the check-in ${consented ? 'with' : 'without'} health-data consent',
      (tester) async {
        resume.records['me'] = _record(
          checkin: const ResumeCheckin(label: 'Energy', score: 6),
        );
        await open(
          tester,
          api: _PlanApi(checkinLabel: 'Energy', consented: consented),
        );
        await pumpUntil(
          tester,
          () => find
              .byKey(const ValueKey('session-resume'))
              .evaluate()
              .isNotEmpty,
          describe: 'the resume prompt',
        );
        await tester.tap(find.byKey(const ValueKey('session-resume')));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('End session'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('session-end-review')));
        await tester.pumpAndSettle();
        expect(
          find.text('6 out of 10'),
          consented ? findsOneWidget : findsNothing,
        );
      },
    );
  }

  testWidgets('an unfinished run with nothing completed offers no save', (
    tester,
  ) async {
    const skipped = ResumeResult(
      key: 'i0:1',
      itemId: 'i0',
      movementName: 'Pigeon',
      kind: SessionItemKind.hold,
      side: null,
      round: 1,
      targetDurationS: 30,
      actualDurationS: 0,
      status: SessionStepStatus.skipped,
    );
    resume.records['me'] = _record(results: const [skipped]);
    await open(tester);
    await pumpUntil(
      tester,
      () =>
          find.byKey(const ValueKey('session-resume')).evaluate().isNotEmpty,
      describe: 'the resume prompt',
    );
    expect(
      find.byKey(const ValueKey('session-resume-save-partial')),
      findsNothing,
    );

    resume.records['me'] = _record(
      results: const [skipped],
      savedAtMs: _wallNow - sessionResumeTtlMs - 1,
    );
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    await pumpUntil(
      tester,
      () => resume.records.isEmpty,
      describe: 'the empty expired record to be dropped',
    );
    expect(find.byKey(const ValueKey('session-resume-offer')), findsNothing);
  });

  testWidgets('cancelling a run leaves another plan\'s unfinished record', (
    tester,
  ) async {
    resume.records['me'] = _record(planId: 'other');
    await open(tester);
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();
    final loadsBefore = resume.loads;
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard').last);
    await tester.pumpAndSettle();
    // The cancel path reads the record before deciding; wait for that read
    // so the check below is not made before the code under test ran.
    await pumpUntil(
      tester,
      () => resume.loads > loadsBefore,
      describe: 'the cancel path to read the unfinished record',
    );
    expect(resume.records['me']?.planId, 'other');
  });

  group('a movement done from the summary, and stopping for now', () {
    Future<void> press(WidgetTester tester, String key) async {
      monotonic += 1000;
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    Finder doIt(String id) => find.byKey(ValueKey('session-catch-up-$id'));

    Future<void> pressDoIt(WidgetTester tester, String id) async {
      monotonic += 1000;
      await tester.ensureVisible(doIt(id));
      await tester.pumpAndSettle();
      await tester.tap(doIt(id));
      await tester.pumpAndSettle();
    }

    String? step(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const Key('session-step-name'))).data;

    /// Pigeon done, Frog skipped, and on Squat.
    Future<void> toSquat(WidgetTester tester, {ThemeData? theme}) async {
      await open(tester, theme: theme);
      await tester.tap(find.text('Start session'));
      await tester.pumpAndSettle();
      await press(tester, 'session-start-step');
      monotonic += 20000;
      await tester.pump(const Duration(milliseconds: 300));
      await press(tester, 'session-done');
      await press(tester, 'session-skip');
      expect(step(tester), 'Squat');
    }

    Future<void> endEarly(WidgetTester tester) async {
      await tester.tap(find.byTooltip('End session'));
      await tester.pumpAndSettle();
      await press(tester, 'session-end-review');
    }

    testWidgets('a skipped movement is done, and is saved as done', (
      tester,
    ) async {
      await toSquat(tester);
      await press(tester, 'session-done');
      expect(find.text('Partly done'), findsOneWidget);
      expect(doIt('i0'), findsNothing);
      expect(doIt('i2'), findsNothing);
      expect(find.bySemanticsLabel('Do it now. Frog'), findsOneWidget);

      await pressDoIt(tester, 'i1');
      expect(step(tester), 'Frog');
      expect(find.text('Movement 2 of 3'), findsOneWidget);
      expect(find.byTooltip('End session'), findsNothing);
      expect(FocusManager.instance.primaryFocus?.debugLabel,
          'session main button');
      await press(tester, 'session-start-step');
      expect(find.widgetWithText(FilledButton, 'Finish move'), findsOneWidget,
          reason: 'it ends the movement, not the session');
      for (var i = 0; i < 34; i++) {
        monotonic += 1000;
        await tester.pump(const Duration(milliseconds: 300));
      }
      await tester.pumpAndSettle();

      expect(find.text('Session complete'), findsOneWidget);
      expect(find.text('30 / 30 s'), findsOneWidget);
      expect(doIt('i1'), findsNothing);
      await press(tester, 'session-summary-save');
      await pumpUntil(
        tester,
        () => gym.workouts.isNotEmpty,
        describe: 'the session to be logged',
      );
      final logged = gym.workouts.single;
      final metadata = logged.row['metadata'] as Map;
      expect(metadata['session_adherence'], 'completed');
      expect([
        for (final r in metadata['session_step_results'] as List)
          (r['movement_name'], r['status'], r['actual_duration_s']),
      ], [
        ('Pigeon', 'completed', 18),
        ('Frog', 'completed', 30),
        ('Squat', 'completed', null),
      ]);
      expect(logged.sets.map((s) => s['exercise_name']),
          ['Pigeon', 'Frog', 'Squat']);
      await pumpUntil(
        tester,
        () => resume.records.isEmpty,
        describe: 'the record to be cleared',
      );
      await pumpUntilStoreWritesSettle(tester);
    });

    testWidgets('a session run to its end logs only what was done', (
      tester,
    ) async {
      await toSquat(tester);
      await press(tester, 'session-done');
      await press(tester, 'session-summary-save');
      await pumpUntil(
        tester,
        () => gym.workouts.isNotEmpty,
        describe: 'the session to be logged',
      );
      final logged = gym.workouts.single;
      expect(
        [
          for (final s in logged.sets)
            (s['exercise_name'], s['duration_s'], s['reps']),
        ],
        [('Pigeon', 18, null), ('Squat', null, 10)],
        reason: 'the hold was cut short at 18 s, and Frog was skipped',
      );
      final metadata = logged.row['metadata'] as Map;
      expect(
        [for (final r in metadata['session_step_results'] as List) r['status']],
        ['completed', 'skipped', 'completed'],
      );
      await pumpUntil(
        tester,
        () => resume.records.isEmpty,
        describe: 'the record to be cleared',
      );
      await pumpUntilStoreWritesSettle(tester);
    });

    Future<void> skipAll(WidgetTester tester, {ThemeData? theme}) async {
      await open(tester, theme: theme);
      await tester.tap(find.text('Start session'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 3; i++) {
        await press(tester, 'session-skip');
      }
    }

    testWidgets('with everything skipped there is nothing to save, only to do', (
      tester,
    ) async {
      await skipAll(tester);
      expect(find.text('Session summary'), findsOneWidget);
      expect(find.text('Nothing is done yet, so there is nothing to save.'),
          findsOneWidget);
      expect(find.byKey(const Key('session-summary-save')), findsNothing);

      await pressDoIt(tester, 'i2');
      await press(tester, 'session-done');
      expect(find.byKey(const Key('session-summary-save')), findsOneWidget);
      expect(find.byKey(const Key('session-summary-nothing')), findsNothing);
    });

    testWidgets('leaving with everything skipped asks nothing and logs nothing', (
      tester,
    ) async {
      await skipAll(tester);
      await press(tester, 'session-summary-discard');
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byKey(const Key('session-summary-page')), findsNothing);
      expect(gym.workouts, isEmpty);
      expect(resume.records, isEmpty);
    });

    testWidgets('a finished run with everything skipped is not offered back', (
      tester,
    ) async {
      await skipAll(tester);
      expect(resume.records, isNotEmpty);
      await tester.pumpWidget(const SizedBox());
      await open(tester);
      await pumpUntil(
        tester,
        () => resume.records.isEmpty,
        describe: 'the empty finished record to be dropped',
      );
      expect(find.byKey(const ValueKey('session-resume-offer')), findsNothing);
    });

    testWidgets('nothing to save fits a 320 dp phone at 2x text', (
      tester,
    ) async {
      await tester.runAsync(loadAppFont);
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await skipAll(tester, theme: AppTheme.light);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('session-summary-nothing')).hitTestable(),
          findsOneWidget);
      expect(find.byKey(const Key('session-summary-discard')).hitTestable(),
          findsOneWidget);
    });

    testWidgets('Save is ignored for a moment after the movement runs out', (
      tester,
    ) async {
      await toSquat(tester);
      await endEarly(tester);
      await pressDoIt(tester, 'i2');
      await press(tester, 'session-done');
      expect(find.byKey(const Key('session-summary-save')), findsOneWidget);
      monotonic += 300;
      await tester.tap(find.byKey(const Key('session-summary-save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('session-summary-save')), findsOneWidget);
      expect(gym.workouts, isEmpty);
    });

    testWidgets('the system back leaves it for the summary, nothing changed', (
      tester,
    ) async {
      await toSquat(tester);
      await endEarly(tester);
      await pressDoIt(tester, 'i1');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('End session?'), findsNothing);
      expect(find.byKey(const Key('session-summary')), findsOneWidget);
      expect(doIt('i1'), findsOneWidget);

      await press(tester, 'session-summary-back');
      expect(step(tester), 'Squat', reason: 'the session kept its place');
    });

    testWidgets('closed in the middle of one, it comes back to it', (
      tester,
    ) async {
      await toSquat(tester);
      await press(tester, 'session-done');
      await pressDoIt(tester, 'i1');

      await tester.pumpWidget(const SizedBox());
      await open(tester);
      await pumpUntil(
        tester,
        () =>
            find.byKey(const ValueKey('session-resume')).evaluate().isNotEmpty,
        describe: 'the resume prompt',
      );
      expect(find.byKey(const ValueKey('session-resume-finish-saving')),
          findsOneWidget,
          reason: 'the session itself had ended');
      await tester.tap(find.byKey(const ValueKey('session-resume')));
      await tester.pumpAndSettle();
      expect(step(tester), 'Frog');
      expect(find.byKey(const Key('session-catch-up-back')), findsOneWidget);
      await press(tester, 'session-skip');
      expect(find.byKey(const Key('session-summary')), findsOneWidget);
      expect(doIt('i1'), findsOneWidget);
      expect(resume.records['me']!.phase, PacingPhase.done);
    });

    testWidgets('Stop for now logs nothing and Resume carries on', (
      tester,
    ) async {
      await toSquat(tester);
      await tester.tap(find.byTooltip('End session'));
      await tester.pumpAndSettle();
      expect(find.textContaining('on this phone for 12 hours'), findsOneWidget);
      expect(find.byType(FilledButton).hitTestable(), findsOneWidget);
      await press(tester, 'session-stop-for-now');
      await pumpUntil(
        tester,
        () =>
            find.byKey(const ValueKey('session-resume')).evaluate().isNotEmpty,
        describe: 'the session to be offered back',
      );
      await tester.pumpAndSettle();
      expect(gym.workouts, isEmpty);
      expect(find.byKey(const Key('session-step-name')), findsNothing);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'session resume');

      await tester.tap(find.byKey(const ValueKey('session-resume')));
      await tester.pumpAndSettle();
      expect(step(tester), 'Squat');
      await press(tester, 'session-done');
      expect(doIt('i1'), findsOneWidget, reason: 'the skip came back too');
      expect(doIt('i0'), findsNothing);
    });

    testWidgets('a phone that cannot keep the session leaves it open', (
      tester,
    ) async {
      await toSquat(tester);
      resume.full = true;
      await tester.tap(find.byTooltip('End session'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('session-stop-for-now')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining("Couldn't keep your place"), findsOneWidget);
      expect(step(tester), 'Squat');
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    });

    testWidgets('it all fits a 320 dp phone at 2x text', (tester) async {
      await tester.runAsync(loadAppFont);
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await toSquat(tester, theme: AppTheme.light);
      await tester.tap(find.byTooltip('End session'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final label in [
        'Discard',
        'Keep going',
        'Stop for now',
        'Review and save',
      ]) {
        final button = find.ancestor(
          of: find.text(label),
          matching: find.bySubtype<ButtonStyleButton>(),
        );
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        expect(button.hitTestable(), findsOneWidget, reason: label);
        expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
      }
      await press(tester, 'session-end-review');
      await tester.scrollUntilVisible(
        doIt('i1'),
        100,
        scrollable: find.descendant(
          of: find.byKey(const Key('session-summary')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(tester.getSize(doIt('i1')).height, greaterThanOrEqualTo(48));
      expect(tester.takeException(), isNull);
    });
  });

  group('the pre-Start check-in', () {
    Future<void> runThrough(WidgetTester tester) async {
      for (var i = 0; i < 2; i++) {
        monotonic += 800;
        await tester.tap(find.widgetWithText(OutlinedButton, 'Skip'));
        await tester.pump();
      }
      monotonic += 800;
      await tester.tap(find.byKey(const Key('session-done')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('session-summary-save')));
      await pumpUntil(
        tester,
        () => gym.workouts.isNotEmpty,
        describe: 'the session to be logged',
      );
      await pumpUntil(
        tester,
        () => resume.records.isEmpty,
        describe: 'the record to be cleared after the save',
      );
    }

    testWidgets('with consent: Start, pick, score, and the log carries it', (
      tester,
    ) async {
      await open(
        tester,
        api: _PlanApi(checkinLabel: 'How is your back?', consented: true),
      );
      await tester.tap(find.text('Start session'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('session-checkin-label')), findsOneWidget);
      await tester.tap(find.byKey(const Key('session-checkin-score-7')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('session-checkin-start')));
      await tester.pumpAndSettle();
      await runThrough(tester);
      final metadata = gym.workouts.single.row['metadata'] as Map;
      expect(metadata['session_checkin'], {
        'label': 'How is your back?',
        'score': 7,
      });
      await pumpUntilStoreWritesSettle(tester);
    });

    testWidgets('without consent: no picker and no check-in key', (
      tester,
    ) async {
      await open(tester, api: _PlanApi(checkinLabel: 'How is your back?'));
      await tester.tap(find.text('Start session'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('session-checkin-label')), findsNothing);
      await runThrough(tester);
      final metadata = gym.workouts.single.row['metadata'] as Map;
      expect(metadata.containsKey('session_checkin'), isFalse);
      await pumpUntilStoreWritesSettle(tester);
    });
  });
  // The discipline is copied onto the workout when it is logged, because the
  // calorie estimate charges a session by it (decisions § 3047).
  group('the logged discipline', () {
    Future<Map> finish(WidgetTester tester, String? discipline) async {
      await open(tester, api: _PlanApi(discipline: discipline));
      await tester.tap(find.text('Start session'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        monotonic += 800;
        await tester.tap(find.widgetWithText(OutlinedButton, 'Skip'));
        await tester.pump();
      }
      monotonic += 800;
      await tester.tap(find.byKey(const Key('session-done')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('session-summary-save')));
      await pumpUntil(
        tester,
        () => gym.workouts.isNotEmpty,
        describe: 'the session to be logged',
      );
      await pumpUntil(
        tester,
        () => resume.records.isEmpty,
        describe: 'the record to be cleared after the save',
      );
      return gym.workouts.single.row['metadata'] as Map;
    }

    testWidgets('a plan with a discipline logs it, trimmed', (tester) async {
      final metadata = await finish(tester, '  Yin yoga ');
      expect(metadata[MetadataKeys.sessionDiscipline], 'Yin yoga');
      expect(metadata[MetadataKeys.sessionPlanId], 'p1');
      await pumpUntilStoreWritesSettle(tester);
    });

    testWidgets('a blank discipline logs no key', (tester) async {
      final metadata = await finish(tester, '   ');
      expect(metadata.containsKey(MetadataKeys.sessionDiscipline), isFalse);
      await pumpUntilStoreWritesSettle(tester);
    });
  });
}
