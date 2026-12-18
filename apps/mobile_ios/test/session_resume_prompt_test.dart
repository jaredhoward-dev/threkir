import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/screens/session_detail_screen.dart';
import '../lib/session_pacing.dart';
import '../lib/session_resume.dart';
import '../lib/session_resume_store.dart';
import '../lib/session_steps.dart';
import '../lib/widgets/undo_bar.dart';
import 'pump_until.dart';

class _MemoryResumeStore extends SessionResumeStore {
  final Map<String, SessionResumeRecord> records = {};

  @override
  Future<SessionResumeRecord?> load(String userId) async => records[userId];

  @override
  Future<void> save(String userId, SessionResumeRecord record) async =>
      records[userId] = record;

  @override
  Future<void> clear(String userId) async => records.remove(userId);
}

final _updatedAt = DateTime.utc(2026, 12, 18, 10);

/// Two timed holds then a reps move, waiting for Start between steps.
class _PlanApi extends ApiClient {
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
          title: 'Hips',
          isPublic: false,
          waitBetweenSteps: true,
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
          ),
          SessionPlanItemRow(
            id: 'i1',
            planId: id,
            position: 1,
            movementName: 'Frog',
            kind: 'hold',
            durationS: 30,
            perSide: false,
          ),
          SessionPlanItemRow(
            id: 'i2',
            planId: id,
            position: 2,
            movementName: 'Squat',
            kind: 'reps',
            reps: 10,
            perSide: false,
          ),
        ],
        isOfficial: false,
      );
}

const _wallNow = 1797600000000;

SessionResumeRecord _record({int savedAtMs = _wallNow - 60000}) =>
    SessionResumeRecord(
      planId: 'p1',
      planUpdatedAt: _updatedAt.toIso8601String(),
      planTitle: 'Hips',
      stepIndex: 1,
      stepKey: 'i1:1',
      phase: PacingPhase.running,
      startedAtMs: _wallNow - 600000,
      savedAtMs: savedAtMs,
      activeMs: 95400,
      results: const [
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
      checkin: null,
    );

Widget _wrap(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    );

void main() {
  late Directory dir;
  late LocalGymStore gym;
  late _MemoryResumeStore resume;
  var monotonic = 0;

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

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(_wrap(SessionDetailScreen(
        api: _PlanApi(), gymStore: gym, planId: 'p1', resumeStore: resume)));
    await pumpUntil(tester, () => find.text('Hips').evaluate().isNotEmpty,
        describe: 'the plan to load');
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('Resume lands on the recorded step, waiting for Start',
      (tester) async {
    resume.records['me'] = _record();
    await open(tester);
    await pumpUntil(
        tester,
        () => find.text('Resume Hips at step 2?').evaluate().isNotEmpty,
        describe: 'the resume prompt');

    await tester.tap(find.byKey(const ValueKey('session-resume')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Frog'), findsOneWidget);
    expect(find.byKey(const Key('session-start-step')), findsOneWidget,
        reason: 'a resumed step waits for Start, never mid-countdown');
    expect(find.byKey(const Key('session-lead-in')), findsNothing);
  });

  testWidgets('Save as partial logs the steps done and the time spent',
      (tester) async {
    resume.records['me'] = _record();
    await open(tester);
    await pumpUntil(
        tester,
        () => find
            .byKey(const ValueKey('session-resume-save-partial'))
            .evaluate()
            .isNotEmpty,
        describe: 'the resume prompt');

    await tester.tap(find.byKey(const ValueKey('session-resume-save-partial')));
    await pumpUntil(tester, () => gym.workouts.isNotEmpty,
        describe: 'the partial workout to be logged');

    final logged = gym.workouts.single;
    expect(logged.row['duration_s'], 95,
        reason: 'the measured time, not the plan estimate');
    expect(logged.sets.map((s) => s['exercise_name']), ['Pigeon']);
    expect((logged.row['metadata'] as Map)['session_adherence'], 'partial');
    await pumpUntil(tester, () => resume.records.isEmpty,
        describe: 'the record to be cleared');
    expect(find.byKey(const ValueKey('session-resume-offer')), findsNothing);
  });

  testWidgets('an expired record offers Save as partial and Discard only',
      (tester) async {
    resume.records['me'] = _record(savedAtMs: _wallNow - sessionResumeTtlMs - 1);
    await open(tester);
    await pumpUntil(
        tester,
        () => find
            .textContaining('more than 12 hours ago')
            .evaluate()
            .isNotEmpty,
        describe: 'the expired prompt');
    expect(find.byKey(const ValueKey('session-resume')), findsNothing);
    expect(find.byKey(const ValueKey('session-resume-save-partial')),
        findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('session-resume-discard')));
    await tester.pump();
    expect(find.byKey(const ValueKey('session-resume-offer')), findsNothing);
    await tester.runAsync(undoQueue.flush);
    await pumpUntil(tester, () => resume.records.isEmpty,
        describe: 'the discarded record to be cleared');
  });

  testWidgets('the runner records its progress after every step',
      (tester) async {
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
}
