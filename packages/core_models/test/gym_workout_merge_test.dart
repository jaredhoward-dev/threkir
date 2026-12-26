import 'dart:math';

import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

/// Same cases, in the same order, as web's `gym/gym_workout_merge.test.ts`.
Map<String, dynamic> s(String name, num? reps, num? kg, {num? rpe}) => {
      'exercise_name': name,
      'reps': reps,
      'weight_kg': kg,
      'rpe': rpe,
      'set_type': 'working',
      'duration_s': null,
    };

List<String> show(List<Map<String, dynamic>> sets) => [
      for (final x in sets)
        '${x['exercise_name']} ${x['reps']}x${x['weight_kg']}'
            '${x['rpe'] == null ? '' : ' @${x['rpe']}'}',
    ];

GymWorkoutCopy copy(
  List<Map<String, dynamic>> sets, {
  String? title,
  Map<String, dynamic> metadata = const {},
  int? durationS,
}) =>
    GymWorkoutCopy(
      row: {'title': title, 'duration_s': durationS, 'metadata': metadata},
      sets: sets,
      version: 'v',
    );

const draft = {
  'routine_id': 'r',
  'gym_session_draft': {'results': <Object?>[]},
};

void main() {
  final bench = s('Bench', 5, 60);
  final squat = s('Squat', 5, 100);
  final row = s('Row', 8, 50);

  void sets(
    String name, {
    required List<Map<String, dynamic>> base,
    required List<Map<String, dynamic>> local,
    required List<Map<String, dynamic>> server,
    required List<String> want,
    bool both = false,
  }) =>
      test(name, () {
        final m = mergeGymSets(base: base, local: local, server: server);
        expect(show(m.sets), want);
        expect(m.keptBoth, both);
      });

  group('mergeGymSets', () {
    sets('different sets edited on each side',
        base: [bench, squat],
        local: [s('Bench', 5, 62.5), squat],
        server: [bench, s('Squat', 5, 105)],
        want: ['Bench 5x62.5', 'Squat 5x105']);
    sets('sets added on each side stay with their exercise',
        base: [bench, squat],
        local: [bench, s('Bench', 4, 60), squat, row],
        server: [bench, squat, s('Squat', 3, 110), s('Curl', 10, 10)],
        want: [
          'Bench 5x60', 'Bench 4x60', 'Squat 5x100', 'Squat 3x110', //
          'Curl 10x10', 'Row 8x50',
        ]);
    sets('a set added on each side to the same exercise is two sets',
        base: [bench],
        local: [bench, s('Bench', 4, 60)],
        server: [bench, s('Bench', 3, 65), squat],
        want: ['Bench 5x60', 'Bench 3x65', 'Bench 4x60', 'Squat 5x100']);
    sets('the same set edited on each side is kept twice',
        base: [bench],
        local: [s('Bench', 5, 62.5)],
        server: [s('Bench', 6, 60)],
        want: ['Bench 6x60', 'Bench 5x62.5'],
        both: true);
    sets('an effort rating and a weight on one set go together',
        base: [bench],
        local: [s('Bench', 5, 60, rpe: 8)],
        server: [s('Bench', 5, 65)],
        want: ['Bench 5x65 @8']);
    sets('one of several equal sets edited on each side',
        base: [bench, bench, bench],
        local: [bench, s('Bench', 4, 60), bench],
        server: [bench, bench, s('Bench', 3, 60)],
        want: ['Bench 5x60', 'Bench 4x60', 'Bench 3x60']);
    sets('a set deleted here and left alone there goes',
        base: [bench, squat],
        local: [squat],
        server: [bench, squat, row],
        want: ['Squat 5x100', 'Row 8x50']);
    sets('a set deleted there and edited here stays',
        base: [bench, squat],
        local: [s('Bench', 5, 62.5), squat],
        server: [squat],
        want: ['Bench 5x62.5', 'Squat 5x100'],
        both: true);
    sets('a save that landed with its answer lost is not logged twice',
        base: [bench],
        local: [s('Bench', 5, 62.5), row, squat],
        server: [s('Bench', 5, 62.5), row],
        want: ['Bench 5x62.5', 'Row 8x50', 'Squat 5x100']);
    sets('a weight the column rounded is the same weight',
        base: [],
        local: [s('Bench', 5, 61.2349), squat],
        server: [s('bench ', 5, 61.23)],
        want: ['bench  5x61.23', 'Squat 5x100']);
    sets('two equal sets added here and one there are two',
        base: [],
        local: [bench, bench],
        server: [bench],
        want: ['Bench 5x60', 'Bench 5x60']);
  });

  test('no set either side changed or added is ever missing', () {
    final rand = Random(7);
    final names = ['Bench', 'Squat', 'Row'];
    Map<String, dynamic> any() =>
        s(names[rand.nextInt(3)], rand.nextInt(4), rand.nextInt(3) * 10);
    List<Map<String, dynamic>> edited(List<Map<String, dynamic>> from) => [
          for (final x in from)
            if (rand.nextInt(5) > 0)
              rand.nextInt(3) == 0 ? {...x, 'reps': rand.nextInt(4)} : x,
          for (var i = rand.nextInt(3); i > 0; i--) any(),
        ];
    for (var round = 0; round < 3000; round++) {
      final base = [for (var i = rand.nextInt(6); i > 0; i--) any()];
      final local = edited(base), server = edited(base);
      final out = mergeGymSets(base: base, local: local, server: server).sets;
      for (final x in [...local, ...server]) {
        if (base.any((b) => sameGymSet(b, x))) continue;
        expect(out.any((o) => sameGymSet(o, x)), isTrue,
            reason: '$round: ${show(base)} / ${show(local)} / '
                '${show(server)} gave ${show(out)}');
      }
      expect(
          show(mergeGymSets(base: base, local: base, server: server).sets),
          show(server));
      expect(show(mergeGymSets(base: base, local: local, server: base).sets),
          show(local));
      expect(show(mergeGymSets(base: base, local: local, server: local).sets),
          show(local));
    }
  });

  group('mergeGymWorkout', () {
    test('columns and metadata keys changed on each side are all kept', () {
      final m = mergeGymWorkout(
        base: copy([bench], title: 'A', metadata: {'x': 1, 'gone': 1}),
        local: copy([bench], title: 'B', metadata: {'x': 1, 'mine': 2}),
        server: copy([bench], title: 'A', metadata: {'x': 3, 'gone': 1}),
      );
      expect(m.copy.row['title'], 'B');
      expect(m.copy.metadata, {'x': 3, 'mine': 2});
      expect(m.keptBoth, isFalse);
    });

    test('a session finished elsewhere stays finished and gains the sets here',
        () {
      final m = mergeGymWorkout(
        base: copy([bench], metadata: draft, durationS: 60),
        local: copy([bench, row], metadata: draft, durationS: 90),
        server: copy([bench, squat],
            metadata: {'routine_id': 'r', 'gym_adherence': 'completed'},
            durationS: 1800),
      );
      expect(m.copy.metadata,
          {'routine_id': 'r', 'gym_adherence': 'completed'});
      expect(m.copy.row['duration_s'], 1800);
      expect(show(m.copy.sets), ['Bench 5x60', 'Squat 5x100', 'Row 8x50']);
    });

    test('finished on both sides, the first verdict stands', () {
      final m = mergeGymWorkout(
        base: copy([bench], metadata: draft),
        local: copy([bench, row], metadata: {'gym_adherence': 'partial'}),
        server: copy([bench, squat], metadata: {'gym_adherence': 'completed'}),
      );
      expect(m.copy.metadata, {'gym_adherence': 'completed'});
      expect(m.copy.sets, hasLength(3));
    });

    test('finished here while still open elsewhere is finished', () {
      final m = mergeGymWorkout(
        base: copy([bench], metadata: draft),
        local: copy([bench, row],
            metadata: {'routine_id': 'r', 'gym_adherence': 'completed'}),
        server: copy([bench, squat], metadata: {
          ...draft,
          'gym_session_draft': {'results': [1]},
        }),
      );
      expect(m.copy.metadata,
          {'routine_id': 'r', 'gym_adherence': 'completed'});
      expect(m.copy.sets, hasLength(3));
    });

    test('sets missing from a save caught half way are not deletions', () {
      final m = mergeGymWorkout(
        base: copy([bench, squat]),
        local: copy([bench, squat, row]),
        server: copy([]),
      );
      expect(m.copy.sets, hasLength(3));
    });

    test('with no record of the start, every set of both is kept', () {
      final m = mergeGymWorkout(
        base: null,
        local: copy([bench, row], title: 'Mine'),
        server: copy([bench, squat], title: 'Theirs', metadata: {'k': 1}),
      );
      expect(show(m.copy.sets), ['Bench 5x60', 'Squat 5x100', 'Row 8x50']);
      expect(m.copy.row['title'], 'Mine');
      expect(m.copy.metadata, {'k': 1});
      expect(m.keptBoth, isTrue);
    });

    test('an edit is sent as the columns it changed', () {
      expect(
        gymWorkoutPatch(
          copy([bench], title: 'A', metadata: {'a': 1}),
          copy([bench], title: null, metadata: {'a': 1}),
        ),
        {'title': null},
      );
    });
  });
}
