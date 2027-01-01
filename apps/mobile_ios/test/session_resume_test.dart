import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import '../lib/session_pacing.dart';
import '../lib/session_resume.dart';
import '../lib/session_steps.dart';

SessionPlanItemInput _item({
  String id = 'a',
  int position = 0,
  String movementName = 'Plank',
  SessionItemKind kind = SessionItemKind.hold,
  int? durationS = 30,
  int? reps,
  bool perSide = false,
}) =>
    SessionPlanItemInput(
      id: id,
      blockId: null,
      position: position,
      movementName: movementName,
      kind: kind,
      durationS: durationS,
      reps: reps,
      perSide: perSide,
    );

final _plan = expandSessionSteps(SessionPlanInput(blocks: const [], items: [
  _item(id: 'a', position: 0),
  _item(
    id: 'b',
    position: 1,
    kind: SessionItemKind.reps,
    durationS: null,
    reps: 10,
    movementName: 'Squat',
  ),
  _item(id: 'c', position: 2, perSide: true, movementName: 'Pigeon'),
]));

SessionResumeRecord _record({
  int stepIndex = 1,
  String stepKey = 'b:1',
  PacingPhase phase = PacingPhase.running,
  ResumeCheckin? checkin,
  ResumeCatchUp? catchUp,
}) =>
    SessionResumeRecord(
      planId: 'p1',
      planUpdatedAt: '2026-12-18T10:00:00Z',
      planTitle: 'Morning flow',
      stepIndex: stepIndex,
      stepKey: stepKey,
      phase: phase,
      startedAtMs: 1000,
      savedAtMs: 61000,
      activeMs: 45000,
      results: resumeResults(
        _plan.steps,
        const [PacingOutcome(PacingStatus.completed, 30)],
      ),
      checkin: checkin,
      workoutId: 'w1',
      catchUp: catchUp,
    );

Map<String, Object?> _json(SessionResumeRecord r) =>
    jsonDecode(serializeResume(r)) as Map<String, Object?>;

String _with(Map<String, Object?> over) =>
    jsonEncode({..._json(_record()), ...over});

void main() {
  test('a record round-trips through serialize and parse', () {
    final r = _record(checkin: const ResumeCheckin(label: 'Energy', score: 4));
    expect(_json(parseResume(serializeResume(r))!), _json(r));
  });

  test('null, corrupt JSON, a non-object and a wrong version parse as null',
      () {
    expect(parseResume(null), isNull);
    expect(parseResume('{not json'), isNull);
    expect(parseResume('[1,2]'), isNull);
    expect(parseResume(_with({'v': 2})), isNull);
  });

  test('a missing or mistyped field parses as null', () {
    expect(parseResume(_with({'planId': ''})), isNull);
    expect(parseResume(_with({'stepIndex': -1})), isNull);
    expect(parseResume(_with({'activeMs': 1.5})), isNull);
    expect(parseResume(_with({'phase': 'sprinting'})), isNull);
    final result = Map<String, Object?>.of(
        (_json(_record())['results'] as List).first as Map<String, Object?>);
    result['status'] = 'done';
    expect(
        parseResume(_with({
          'results': [result]
        })),
        isNull);
  });

  test('a malformed check-in reads as null without failing the record', () {
    final parsed = parseResume(_with({
      'checkin': {'label': 'Energy', 'score': 'high'}
    }));
    expect(parsed, isNotNull);
    expect(parsed!.checkin, isNull);
    final missing = _json(_record())..remove('checkin');
    expect(parseResume(jsonEncode(missing))!.checkin, isNull);
  });

  test('the workout id round-trips, and an absent or mistyped one reads as null',
      () {
    expect(parseResume(serializeResume(_record()))!.workoutId, 'w1');
    final missing = _json(_record())..remove('workoutId');
    expect(parseResume(jsonEncode(missing))!.workoutId, isNull);
    expect(parseResume(_with({'workoutId': 7}))!.workoutId, isNull);
  });

  test('a done record resolves to finish, even when expired or the plan changed',
      () {
    final r = _record(phase: PacingPhase.done, stepIndex: 4, stepKey: '');
    expect(resolveResume(r, _plan.steps, r.planUpdatedAt, r.savedAtMs),
        isA<ResumeFinish>());
    expect(
      resolveResume(
          r, _plan.steps, 'changed', r.savedAtMs + sessionResumeTtlMs + 1),
      isA<ResumeFinish>(),
    );
  });

  test('a record expires 12 h after it was last saved', () {
    final r = _record();
    expect(isResumeExpired(r, r.savedAtMs + sessionResumeTtlMs), isFalse);
    expect(isResumeExpired(r, r.savedAtMs + sessionResumeTtlMs + 1), isTrue);
  });

  test('an unchanged plan resumes at the recorded step with its outcomes', () {
    final r = _record();
    final out = resolveResume(r, _plan.steps, r.planUpdatedAt, r.savedAtMs);
    expect(out, isA<ResumeAt>());
    out as ResumeAt;
    expect(out.index, 1);
    expect(out.outcomes, [
      const PacingOutcome(PacingStatus.completed, 30),
      null,
      null,
      null,
    ]);
    expect(out.catchUp, isNull);
  });

  test('an expired record offers Save as partial only', () {
    final r = _record();
    final out = resolveResume(
        r, _plan.steps, r.planUpdatedAt, r.savedAtMs + sessionResumeTtlMs + 1);
    expect(out, isA<ResumePartialOnly>());
  });

  test('a changed plan resumes by step key when every key is still there', () {
    final changed = expandSessionSteps(SessionPlanInput(blocks: const [], items: [
      _item(id: 'z', position: 0, movementName: 'New warm-up'),
      _item(id: 'a', position: 1),
      _item(
        id: 'b',
        position: 2,
        kind: SessionItemKind.reps,
        durationS: null,
        reps: 10,
      ),
    ]));
    final r = _record();
    final out =
        resolveResume(r, changed.steps, '2026-12-18T11:00:00Z', r.savedAtMs);
    expect(out, isA<ResumeAt>());
    out as ResumeAt;
    expect(out.index, 2);
    expect(out.outcomes, [
      null,
      const PacingOutcome(PacingStatus.completed, 30),
      null,
    ]);
  });

  test(
      'a changed plan that lost the current step or a done step offers Save as partial only',
      () {
    final r = _record();
    final noCurrent = expandSessionSteps(
        SessionPlanInput(blocks: const [], items: [_item(id: 'a')]));
    expect(resolveResume(r, noCurrent.steps, 'x', r.savedAtMs),
        isA<ResumePartialOnly>());
    final noDone = expandSessionSteps(SessionPlanInput(blocks: const [], items: [
      _item(id: 'b', kind: SessionItemKind.reps, durationS: null, reps: 10),
    ]));
    expect(resolveResume(r, noDone.steps, 'x', r.savedAtMs),
        isA<ResumePartialOnly>());
  });

  test('a moved step index on the same version still resolves by key', () {
    final r = _record(stepIndex: 3);
    final out = resolveResume(r, _plan.steps, r.planUpdatedAt, r.savedAtMs);
    expect((out as ResumeAt).index, 1);
  });

  test(
      'resume enters a timed step waiting and a reps step running, never mid-countdown',
      () {
    final steps = [for (final s in _plan.steps) PacingStep.of(s)];
    const outcomes = <PacingOutcome?>[null, null, null, null];
    final timed = resumePacing(steps, 0, outcomes, 500);
    expect(timed.phase, PacingPhase.waiting);
    expect(timed.lastTapMs, isNull);
    expect(resumePacing(steps, 1, outcomes, 500).phase, PacingPhase.running);
    expect(resumePacing(steps, 4, outcomes, 500).phase, PacingPhase.done);
  });

  test('resume results carry each done step and its key, in step order', () {
    final results = resumeResults(_plan.steps, const [
      PacingOutcome(PacingStatus.completed, 30),
      PacingOutcome(PacingStatus.skipped, null),
      null,
      null,
    ]);
    expect(
      [
        for (final r in results)
          [r.key, r.status.name, r.actualDurationS, r.targetDurationS]
      ],
      [
        ['a:1', 'completed', 30, 30],
        ['b:1', 'skipped', null, null],
      ],
    );
  });

  test('active time accrues except over a pause or after done', () {
    expect(accrueActiveMs(1000, PacingPhase.running, 0, 250), 1250);
    expect(accrueActiveMs(1000, PacingPhase.waiting, 0, 250), 1250);
    expect(accrueActiveMs(1000, PacingPhase.leadIn, 0, 250), 1250);
    expect(accrueActiveMs(1000, PacingPhase.paused, 0, 250), 1000);
    expect(accrueActiveMs(1000, PacingPhase.done, 0, 250), 1000);
    expect(accrueActiveMs(1000, PacingPhase.running, 250, 0), 1000);
  });

  test(
      'an idle interval counts at most the idle cap from when it began, a backwards clock nothing',
      () {
    const cap = sessionIdleCapMs;
    expect(accrueActiveMs(0, PacingPhase.waiting, 0, 3 * cap, 0), cap);
    expect(
        accrueActiveMs(0, PacingPhase.waiting, cap - 1000, cap + 5000, 0), 1000);
    expect(accrueActiveMs(0, PacingPhase.waiting, cap + 1000, cap + 5000, 0), 0);
    expect(accrueActiveMs(0, PacingPhase.running, 0, 3 * cap, null), 3 * cap);
    expect(accrueActiveMs(500, PacingPhase.waiting, 9000, 2000, 0), 500);
  });

  test('the idle interval is a wait or an untimed step running, from its phase start',
      () {
    final steps = [for (final s in _plan.steps) PacingStep.of(s)];
    final base = resumePacing(
        steps, 0, List<PacingOutcome?>.filled(steps.length, null), 100);
    expect(sessionIdleSinceMs(base, steps), 100);
    expect(sessionIdleSinceMs(base.copyWith(phase: PacingPhase.running), steps),
        isNull);
    expect(
        sessionIdleSinceMs(
            base.copyWith(phase: PacingPhase.running, index: 1), steps),
        100);
    expect(sessionIdleSinceMs(base.copyWith(phase: PacingPhase.leadIn), steps),
        isNull);
  });

  test('only a completed movement is something to save', () {
    SessionStepResult result(SessionItemKind kind, SessionStepStatus status) =>
        SessionStepResult(
          itemId: 'i',
          movementName: 'Plank',
          kind: kind,
          side: null,
          round: 1,
          targetDurationS: 30,
          actualDurationS: 30,
          status: status,
        );
    final skipped = result(SessionItemKind.hold, SessionStepStatus.skipped);
    final rest = result(SessionItemKind.rest, SessionStepStatus.completed);
    final done = result(SessionItemKind.hold, SessionStepStatus.completed);
    expect(hasCompletedMovement(const []), isFalse);
    expect(hasCompletedMovement([skipped, rest]), isFalse);
    expect(hasCompletedMovement([skipped, rest, done]), isTrue);
  });

  test('the measured duration is whole seconds of active time, null when none ran',
      () {
    expect(measuredDurationS(0), isNull);
    expect(measuredDurationS(400), isNull);
    expect(measuredDurationS(1500), 2);
    expect(measuredDurationS(754400), 754);
  });

  test('the measured duration is bounded at twice the estimate plus the margin',
      () {
    expect(measuredDurationS(10000000, 600), 2 * 600 + 1800);
    expect(measuredDurationS(900000, 600), 900);
    expect(measuredDurationS(10000000, 0), 10000);
  });

  test('a record the released version wrote, with no catch-up, still loads and resumes',
      () {
    const released =
        '{"v":1,"planId":"p1","planUpdatedAt":"2026-12-18T10:00:00Z","planTitle":"Morning flow",'
        '"stepIndex":1,"stepKey":"b:1","phase":"running","startedAtMs":1000,"savedAtMs":61000,'
        '"activeMs":45000,"results":[{"key":"a:1","itemId":"a","movementName":"Plank","kind":"hold",'
        '"side":null,"round":1,"targetDurationS":30,"actualDurationS":30,"status":"completed"}],'
        '"checkin":null,"workoutId":"w1"}';
    final r = parseResume(released)!;
    expect(_json(r), _json(_record()));
    final out = resolveResume(r, _plan.steps, r.planUpdatedAt, r.savedAtMs);
    expect((out as ResumeAt).index, 1);
  });

  test('a catch-up round-trips by step key and resumes inside it', () {
    final catchUp = recordCatchUp(
        _plan.steps, const CatchUpPlace(order: [2, 3], returnIndex: 1))!;
    expect(catchUp.toJson(), {
      'stepKeys': ['c:1:left', 'c:1:right'],
      'returnKey': 'b:1',
    });
    final r = _record(stepIndex: 3, stepKey: 'c:1:right', catchUp: catchUp);
    expect(_json(parseResume(serializeResume(r))!), _json(r));
    final out = resolveResume(r, _plan.steps, r.planUpdatedAt, r.savedAtMs)
        as ResumeAt;
    expect(out.index, 3);
    expect(out.catchUp!.order, [2, 3]);
    expect(out.catchUp!.returnIndex, 1);
    expect(sessionHadEnded(r), isFalse);
  });

  test(
      'a catch-up opened from a finished session goes back to its end, or finishes when it cannot resume',
      () {
    final catchUp = recordCatchUp(
        _plan.steps, const CatchUpPlace(order: [1], returnIndex: 4))!;
    expect(catchUp.toJson(), {
      'stepKeys': ['b:1'],
      'returnKey': null,
    });
    final r = _record(catchUp: catchUp);
    expect(sessionHadEnded(r), isTrue);
    final out = resolveResume(r, _plan.steps, r.planUpdatedAt, r.savedAtMs)
        as ResumeAt;
    expect(out.catchUp!.order, [1]);
    expect(out.catchUp!.returnIndex, 4);
    final late = r.savedAtMs + sessionResumeTtlMs + 1;
    expect(resolveResume(r, _plan.steps, r.planUpdatedAt, late),
        isA<ResumeFinish>());
    final without = [
      for (final s in _plan.steps)
        if (s.itemId != 'b') s,
    ];
    expect(resolveResume(r, without, 'changed', r.savedAtMs),
        isA<ResumeFinish>());
  });

  test(
      'a catch-up whose steps the plan no longer has offers Save as partial only',
      () {
    for (final catchUp in const [
      ResumeCatchUp(stepKeys: ['c:1:left', 'gone:1'], returnKey: 'b:1'),
      ResumeCatchUp(stepKeys: ['c:1:left'], returnKey: 'gone:1'),
    ]) {
      final r = _record(stepIndex: 2, stepKey: 'c:1:left', catchUp: catchUp);
      expect(resolveResume(r, _plan.steps, r.planUpdatedAt, r.savedAtMs),
          isA<ResumePartialOnly>());
    }
  });

  test('a malformed catch-up fails the record rather than losing the place',
      () {
    for (final catchUp in [
      7,
      <String, Object?>{},
      {'stepKeys': <String>[], 'returnKey': null},
      {
        'stepKeys': [1],
        'returnKey': null
      },
      {
        'stepKeys': ['a:1'],
        'returnKey': 3
      },
      {
        'stepKeys': ['a:1']
      },
    ]) {
      expect(parseResume(_with({'catchUp': catchUp})), isNull,
          reason: '$catchUp');
    }
  });
}
