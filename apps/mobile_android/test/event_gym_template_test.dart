import 'package:flutter_test/flutter_test.dart';
import '../lib/event_gym_template.dart';
import '../lib/gym_routine.dart';
import '../lib/session_steps.dart';

SessionStep _step({
  String itemId = 'i',
  String movementName = 'Move',
  SessionItemKind kind = SessionItemKind.hold,
  int? durationS = 30,
  int? reps,
  SessionSide? side,
  int cumulativeS = 30,
}) {
  return SessionStep(
    key: itemId,
    itemId: itemId,
    movementName: movementName,
    kind: kind,
    durationS: durationS,
    reps: reps,
    tempo: null,
    cue: null,
    side: side,
    cumulativeS: cumulativeS,
  );
}

SessionStepResult _did(
  String itemId,
  SessionItemKind kind,
  SessionStepStatus status,
  int? actualDurationS, {
  int round = 1,
  SessionSide? side,
}) =>
    SessionStepResult(
      itemId: itemId,
      movementName: itemId,
      kind: kind,
      side: side,
      round: round,
      targetDurationS: kind == SessionItemKind.reps ? null : 30,
      actualDurationS: actualDurationS,
      status: status,
    );

void main() {
  group('parseGymTemplate', () {
    test('valid full template', () {
      final t = parseGymTemplate({'discipline': 'Vinyasa yoga', 'duration_min': 60});
      expect(t!.discipline, 'Vinyasa yoga');
      expect(t.durationMin, 60);
    });

    test('null / non-map -> null', () {
      expect(parseGymTemplate(null), isNull);
      expect(parseGymTemplate('yoga'), isNull);
      expect(parseGymTemplate(42), isNull);
      expect(parseGymTemplate(['a', 'b']), isNull);
    });

    test('empty map -> null (treated as no template)', () {
      expect(parseGymTemplate(<String, dynamic>{}), isNull);
    });

    test('discipline only', () {
      final t = parseGymTemplate({'discipline': 'Spin'});
      expect(t!.discipline, 'Spin');
      expect(t.durationMin, isNull);
    });

    test('duration only', () {
      final t = parseGymTemplate({'duration_min': 45});
      expect(t!.discipline, isNull);
      expect(t.durationMin, 45);
    });

    test('wrong-typed values are dropped', () {
      expect(parseGymTemplate({'discipline': 123, 'duration_min': 'long'}), isNull);
      expect(parseGymTemplate({'discipline': '   ', 'duration_min': 0}), isNull);
      expect(parseGymTemplate({'discipline': '  ', 'duration_min': -10}), isNull);
      final t = parseGymTemplate({'discipline': '  Pilates ', 'duration_min': 30.9});
      expect(t!.discipline, 'Pilates');
      expect(t.durationMin, 30);
    });
  });

  group('gymTemplateFromInputs', () {
    test('both empty -> null', () {
      expect(gymTemplateFromInputs('', null), isNull);
      expect(gymTemplateFromInputs('   ', null), isNull);
      expect(gymTemplateFromInputs(null, null), isNull);
      expect(gymTemplateFromInputs('', 0), isNull);
    });

    test('discipline only', () {
      final t = gymTemplateFromInputs('Strength', null);
      expect(t!.discipline, 'Strength');
      expect(t.durationMin, isNull);
    });

    test('duration only', () {
      final t = gymTemplateFromInputs('', 50);
      expect(t!.discipline, isNull);
      expect(t.durationMin, 50);
    });

    test('both, trims', () {
      final t = gymTemplateFromInputs('  Yoga  ', 60);
      expect(t!.discipline, 'Yoga');
      expect(t.durationMin, 60);
    });
  });

  group('workoutDraftFromTemplate', () {
    test('duration -> seconds, title from discipline', () {
      final d = workoutDraftFromTemplate(
        const EventGymTemplate(discipline: 'Spin', durationMin: 45),
        'Sat ride',
      );
      expect(d.title, 'Spin');
      expect(d.durationS, 45 * 60);
    });

    test('title falls back to event title when no discipline', () {
      final d = workoutDraftFromTemplate(
        const EventGymTemplate(discipline: null, durationMin: 30),
        'Morning Strength',
      );
      expect(d.title, 'Morning Strength');
      expect(d.durationS, 30 * 60);
    });

    test('null template + null title -> empty draft', () {
      final d = workoutDraftFromTemplate(null, null);
      expect(d.title, isNull);
      expect(d.durationS, isNull);
      final d2 = workoutDraftFromTemplate(null, '  ');
      expect(d2.title, isNull);
    });
  });

  group('workoutDraftFromSession', () {
    test('title from discipline when present', () {
      final d = workoutDraftFromSession(
        const ExpandedSession(steps: [], totalS: 0),
        'Morning Flow',
        'Vinyasa yoga',
      );
      expect(d.title, 'Vinyasa yoga');
    });

    test('title from planTitle when discipline null', () {
      final d = workoutDraftFromSession(
        const ExpandedSession(steps: [], totalS: 0),
        'Morning Flow',
        null,
      );
      expect(d.title, 'Morning Flow');
    });

    test('whitespace-only discipline falls back to planTitle', () {
      final d = workoutDraftFromSession(
        const ExpandedSession(steps: [], totalS: 0),
        'Morning Flow',
        '   ',
      );
      expect(d.title, 'Morning Flow');
    });

    test('duration_s = totalS when > 0', () {
      final d = workoutDraftFromSession(
        const ExpandedSession(steps: [], totalS: 600),
        'Flow',
        'Yoga',
      );
      expect(d.durationS, 600);
    });

    test('duration_s null when totalS 0', () {
      final d = workoutDraftFromSession(
        const ExpandedSession(steps: [], totalS: 0),
        'Flow',
        'Yoga',
      );
      expect(d.durationS, isNull);
    });

    test('one set per step', () {
      final expanded = ExpandedSession(
        steps: [
          _step(itemId: 'a', movementName: 'Plank', durationS: 30),
          _step(itemId: 'b', movementName: 'Bridge', durationS: 45),
        ],
        totalS: 75,
      );
      final d = workoutDraftFromSession(expanded, 'Flow', 'Yoga');
      expect(d.sets.length, 2);
      expect(d.sets[0].exerciseName, 'Plank');
      expect(d.sets[0].durationS, 30);
      expect(d.sets[0].reps, isNull);
      expect(d.sets[1].exerciseName, 'Bridge');
      expect(d.sets[1].durationS, 45);
    });

    test('a rest step logs no set', () {
      final expanded = ExpandedSession(
        steps: [
          _step(itemId: 'a', movementName: 'Squat', durationS: 45),
          _step(
              itemId: 'b:rest',
              movementName: '',
              kind: SessionItemKind.rest,
              durationS: 15),
          _step(itemId: 'c', movementName: 'Plank', durationS: 30),
        ],
        totalS: 90,
      );
      final d = workoutDraftFromSession(expanded, 'Flow', 'Yoga');
      expect(d.sets.map((s) => s.exerciseName).toList(), ['Squat', 'Plank']);
      expect(d.durationS, 90);
    });

    test('per-side step -> two sets', () {
      final expanded = ExpandedSession(
        steps: [
          _step(
              itemId: 'a',
              movementName: 'Lunge',
              durationS: 30,
              side: SessionSide.left),
          _step(
              itemId: 'a',
              movementName: 'Lunge',
              durationS: 30,
              side: SessionSide.right),
        ],
        totalS: 60,
      );
      final d = workoutDraftFromSession(expanded, 'Flow', 'Yoga');
      expect(d.sets.length, 2);
      expect(d.sets[0].exerciseName, 'Lunge');
      expect(d.sets[1].exerciseName, 'Lunge');
      expect(d.sets[0].durationS, 30);
      expect(d.sets[1].durationS, 30);
    });

    test('reps step carries reps, null duration', () {
      final expanded = ExpandedSession(
        steps: [
          _step(
            movementName: 'Push-up',
            kind: SessionItemKind.reps,
            durationS: null,
            reps: 12,
          ),
        ],
        totalS: 0,
      );
      final d = workoutDraftFromSession(expanded, 'Flow', 'Yoga');
      expect(d.sets.length, 1);
      expect(d.sets[0].exerciseName, 'Push-up');
      expect(d.sets[0].durationS, isNull);
      expect(d.sets[0].reps, 12);
    });
  });

  group('setsFromSessionResults', () {
    const done = SessionStepStatus.completed;
    const skipped = SessionStepStatus.skipped;
    const hold = SessionItemKind.hold;
    const reps = SessionItemKind.reps;
    final plank = _step(itemId: 'Plank');
    final squat =
        _step(itemId: 'Squat', kind: reps, durationS: null, reps: 10);

    test('a skipped movement logs no set', () {
      final sets = setsFromSessionResults([
        plank,
        squat,
      ], [
        _did('Plank', hold, skipped, 4),
        _did('Squat', reps, done, null),
      ]);
      expect(sets.map((s) => (s.exerciseName, s.durationS, s.reps)),
          [('Squat', null, 10)]);
    });

    test('a hold cut short logs the time it was held', () {
      final sets =
          setsFromSessionResults([plank], [_did('Plank', hold, done, 12)]);
      expect(sets.map((s) => (s.exerciseName, s.durationS, s.reps)),
          [('Plank', 12, null)]);
    });

    test('a movement partly done logs only its done sides and rounds', () {
      final sets = setsFromSessionResults([
        _step(itemId: 'Lunge'),
      ], [
        _did('Lunge', hold, done, 30, side: SessionSide.left),
        _did('Lunge', hold, skipped, 0, side: SessionSide.right),
        _did('Lunge', hold, done, 21, round: 2, side: SessionSide.left),
      ]);
      expect(sets.map((s) => s.durationS), [30, 21]);
    });

    test('a step never reached and a rest log none', () {
      final sets = setsFromSessionResults([
        plank,
        _step(itemId: 'b:rest', kind: SessionItemKind.rest),
        squat,
      ], [
        _did('Plank', hold, done, 30),
        _did('b:rest', SessionItemKind.rest, done, 30),
      ]);
      expect(sets.map((s) => s.exerciseName), ['Plank']);
    });

    test('everything skipped logs nothing', () {
      expect(
        setsFromSessionResults([
          plank,
          squat,
        ], [
          _did('Plank', hold, skipped, 0),
          _did('Squat', reps, skipped, null),
        ]),
        isEmpty,
      );
    });
  });

  group('workoutDraftFromRoutine', () {
    const routine = PlannedRoutine(
      title: 'Lower Body',
      exercises: [
        PlannedExercise(
          exerciseName: 'Romanian Deadlift',
          position: 1,
          sets: [
            PlannedSet(
              setIndex: 0,
              targetRepsMin: 8,
              targetRepsMax: 10,
              targetWeightKg: 50,
            ),
          ],
        ),
        PlannedExercise(
          exerciseName: 'Back Squat',
          position: 0,
          sets: [
            PlannedSet(
              setIndex: 1,
              targetRepsMin: 5,
              targetRepsMax: 5,
              targetWeightKg: 62.5,
              targetRpe: 8,
            ),
            PlannedSet(
              setIndex: 0,
              targetRepsMin: 5,
              targetRepsMax: 5,
              targetWeightKg: 60,
              targetRpe: 7.5,
            ),
          ],
        ),
      ],
    );

    List<(String, int?, double?, double?)> rows(RoutineWorkoutDraft d) => [
          for (final s in d.sets) (s.exerciseName, s.reps, s.weightKg, s.rpe),
        ];

    test('title from discipline when present', () {
      final d = workoutDraftFromRoutine(routine, 'Strength 101');
      expect(d.title, 'Strength 101');
      expect(d.durationS, isNull);
    });

    test('whitespace-only discipline falls back to the routine title', () {
      expect(workoutDraftFromRoutine(routine, '  ').title, 'Lower Body');
      expect(workoutDraftFromRoutine(routine, null).title, 'Lower Body');
    });

    test('one set per planned set, by position then set index', () {
      expect(rows(workoutDraftFromRoutine(routine, null)), [
        ('Back Squat', 5, 60.0, 7.5),
        ('Back Squat', 5, 62.5, 8.0),
        ('Romanian Deadlift', 8, 50.0, null),
      ]);
    });

    test('a fractional rep target reads as no reps', () {
      final d = workoutDraftFromRoutine(
        const PlannedRoutine(title: 'T', exercises: [
          PlannedExercise(
            exerciseName: 'Plank',
            position: 0,
            sets: [PlannedSet(setIndex: 0, targetRepsMin: 7.5)],
          ),
        ]),
        null,
      );
      expect(rows(d), [('Plank', null, null, null)]);
    });

    test('empty routine has no sets; a set-less exercise keeps one blank row',
        () {
      expect(
        workoutDraftFromRoutine(
          const PlannedRoutine(title: 'Empty', exercises: []),
          null,
        ).sets,
        isEmpty,
      );
      final d = workoutDraftFromRoutine(
        const PlannedRoutine(title: 'T', exercises: [
          PlannedExercise(exerciseName: '  ', position: 0, sets: []),
          PlannedExercise(exerciseName: 'Burpee', position: 1, sets: []),
        ]),
        null,
      );
      expect(rows(d), [('Burpee', null, null, null)]);
    });
  });
}
