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
  String? notes,
}) =>
    GymWorkoutCopy(
      row: {
        'title': title,
        'duration_s': durationS,
        'notes': notes,
        'metadata': metadata,
      },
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
    sets('of two equal sets, one changed there and one deleted here are both kept',
        base: [bench, bench],
        local: [bench],
        server: [s('Bench', 4, 60), bench],
        want: ['Bench 4x60', 'Bench 5x60'],
        both: true);
    sets('one deleted and one added here is not two changed',
        base: [bench, s('Bench', 9, 60), s('Bench', 7, 60)],
        local: [bench, s('Bench', 7, 60), s('Bench', 3, 60)],
        server: [bench, s('Bench', 7, 60), s('Bench', 7, 60)],
        want: ['Bench 5x60', 'Bench 7x60', 'Bench 7x60', 'Bench 3x60'],
        both: true);
    sets('an equal set further off is not in doubt',
        base: [bench, squat, bench],
        local: [bench, squat],
        server: [s('Bench', 4, 60), squat, bench],
        want: ['Bench 4x60', 'Squat 5x100']);
    sets('a name spelled right here and a weight changed there go together',
        base: [bench],
        local: [{...bench, 'exercise_name': 'BENCH', 'exercise_id': 'b'}],
        server: [s('Bench', 5, 65)],
        want: ['BENCH 5x65']);
    sets('a set deleted here while another device moved it stays, and that is said',
        base: [bench, squat],
        local: [squat],
        server: [squat, bench],
        want: ['Squat 5x100', 'Bench 5x60'],
        both: true);
    sets('a set deleted on each side is gone, whatever else was logged',
        base: [bench, squat],
        local: [squat],
        server: [squat, row],
        want: ['Squat 5x100', 'Row 8x50']);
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

    void note(
      String name,
      String? base,
      String? local,
      String? server,
      String want, {
      bool both = false,
    }) =>
        test('a note $name', () {
          final m = mergeGymWorkout(
            base: copy([], notes: base),
            local: copy([], notes: local),
            server: copy([], notes: server),
          );
          expect(m.copy.row['notes'], want);
          expect(m.keptBoth, both);
        });
    note('written on each side', null, 'Mine', 'Theirs', 'Theirs\n\nMine',
        both: true);
    note('rewritten on each side', 'Old', 'Mine', 'Theirs', 'Theirs\n\nMine',
        both: true);
    note('cleared here and rewritten there', 'Old', null, 'Theirs', 'Theirs',
        both: true);
    note('rewritten here and cleared there', 'Old', 'Mine', null, 'Mine',
        both: true);
    note('one of them already in the other', 'Old', 'Mine', 'Theirs\n\nMine',
        'Theirs\n\nMine',
        both: true);
    note('corrected here and added to there', 'Old', 'New', 'Old\n\nTheirs',
        'New\n\nTheirs');
    note('added to here and corrected there', 'Old', 'Old\n\nMine', 'New',
        'New\n\nMine');
    note('cleared here and added to there', 'Old', null, 'Old\n\nTheirs',
        'Theirs');
    note('a word of it is not a paragraph', 'Old', 'Mine', 'Older',
        'Older\n\nMine',
        both: true);
    note('changed alike on each side', 'Old', 'New', 'New', 'New');
    note('changed there alone', 'Old', 'Old', 'New', 'New');

    test(
        'a title or a length changed on each side is the one here, and that is '
        'said', () {
      GymMerge onto(GymWorkoutCopy local) => mergeGymWorkout(
            base: copy([bench], title: 'A', durationS: 60),
            local: local,
            server: copy([bench], title: 'C', durationS: 80),
          );
      final title = onto(copy([bench], title: 'B', durationS: 60));
      expect(title.copy.row['title'], 'B');
      expect(title.copy.row['duration_s'], 80);
      expect(title.keptBoth, isTrue);
      final length = onto(copy([bench], title: 'A', durationS: 70));
      expect(length.copy.row['title'], 'C');
      expect(length.copy.row['duration_s'], 70);
      expect(length.keptBoth, isTrue);
      final cleared = onto(copy([bench], durationS: 60));
      expect(cleared.copy.row['title'], 'C');
      expect(cleared.keptBoth, isTrue);
    });

    test('the clock of a session open on both sides is not a change to speak of',
        () {
      final m = mergeGymWorkout(
        base: copy([bench], metadata: draft, durationS: 60),
        local: copy([bench], metadata: draft, durationS: 90),
        server: copy([bench], metadata: draft, durationS: 95),
      );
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

    test('a name\'s capitals or the exercise it is bound to are worth saving',
        () {
      expect(
          identicalGymSets(
              [bench], [{...bench, 'exercise_name': ' Bench', 'exercise_id': null}]),
          isTrue);
      expect(identicalGymSets([bench], [{...bench, 'exercise_name': 'bench'}]),
          isFalse);
      expect(identicalGymSets([bench], [{...bench, 'exercise_id': 'b'}]),
          isFalse);
    });

    test('with no record of the start, one finished on either side is finished',
        () {
      const done = {'routine_id': 'r', 'gym_adherence': 'completed'};
      for (final (local, server) in [(done, draft), (draft, done)]) {
        final m = mergeGymWorkout(
          base: null,
          local: copy([bench], metadata: local),
          server: copy([bench], metadata: server),
        );
        expect(m.copy.metadata, done);
      }
    });
  });

  group('sentGymBase', () {
    void base(
      String name, {
      required List<Map<String, dynamic>> from,
      required List<List<Map<String, dynamic>>> sent,
      required List<Map<String, dynamic>> held,
      required List<String> want,
      bool unsure = false,
    }) =>
        test('what a save sent before stored: $name', () {
          final b = sentGymBase(
            from: copy(from),
            sent: [for (final x in sent) copy(x)],
            held: copy(held, title: 'New'),
          );
          expect(show(b.base.sets), want);
          expect(b.unsure, unsure);
        });

    base('it landed alone',
        from: [bench, bench],
        sent: [[bench]],
        held: [bench],
        want: ['Bench 5x60']);
    base('it landed and more was logged on top',
        from: [bench],
        sent: [[bench, row]],
        held: [bench, row, squat],
        want: ['Bench 5x60', 'Row 8x50']);
    base('another device wrote and it never landed',
        from: [bench],
        sent: [[bench, row]],
        held: [bench, squat],
        want: ['Bench 5x60']);
    base('only the columns changed, so it never landed',
        from: [bench],
        sent: [[squat]],
        held: [bench],
        want: ['Bench 5x60']);
    base('a set taken away is there again',
        from: [bench, bench],
        sent: [[bench]],
        held: [bench, bench, row],
        want: ['Bench 5x60'],
        unsure: true);
    base('the last landed and a set it took away was logged again',
        from: [bench, bench],
        sent: [[bench, row], [row]],
        held: [bench, row],
        want: ['Row 8x50'],
        unsure: true);
    base('the first of two landed',
        from: [bench],
        sent: [[bench, row], [bench, squat]],
        held: [bench, row, s('Curl', 1, 1)],
        want: ['Bench 5x60', 'Row 8x50']);

    void known(
      String name, {
      required List<Map<String, dynamic>> from,
      required List<(String?, List<Map<String, dynamic>>)> sent,
      required List<Map<String, dynamic>> held,
      required Set<String> landed,
      required List<String> want,
    }) =>
        test('the account says which save it stored: $name', () {
          final b = sentGymBase(
            from: copy(from),
            sent: [for (final (id, x) in sent) copy(x).sentAs(id)],
            held: copy(held, title: 'New'),
            landed: landed,
          );
          expect(show(b.base.sets), want);
          expect(b.unsure, isFalse);
        });
    known('the first of two',
        from: [bench],
        sent: [('a', [bench, row]), ('b', [bench, squat])],
        held: [bench, s('Curl', 1, 1)],
        landed: {'a'},
        want: ['Bench 5x60', 'Row 8x50']);
    known('none of them',
        from: [bench],
        sent: [('a', [bench, row])],
        held: [bench, row],
        landed: {},
        want: ['Bench 5x60']);
    known('one that took a set away',
        from: [bench, bench],
        sent: [('a', [bench])],
        held: [bench, bench, row],
        landed: {'a'},
        want: ['Bench 5x60']);
    known('not one that took a set away',
        from: [bench, bench],
        sent: [('a', [bench])],
        held: [bench, row],
        landed: {},
        want: ['Bench 5x60', 'Bench 5x60']);
    known('none, but for one sent without an id',
        from: [bench],
        sent: [(null, [bench, row]), ('b', [bench, squat])],
        held: [bench, row, squat],
        landed: {},
        want: ['Bench 5x60', 'Row 8x50']);

    test('a column a save sent before stored is where the next edit starts',
        () {
      final b = sentGymBase(
        from: copy([bench],
            title: 'A', durationS: 1, metadata: {'gone': 1, 'x': 1}),
        sent: [
          copy([bench],
              title: 'B', durationS: 2, metadata: {'x': 2, 'mine': 3}),
        ],
        held: copy([bench, row],
            title: 'B', durationS: 9, metadata: {'x': 9, 'mine': 3}),
      ).base;
      expect(b.row['title'], 'B');
      expect(b.row['duration_s'], 1);
      expect(b.metadata, {'x': 1, 'mine': 3});
    });
  });

  group('landedGymCreate', () {
    String at(int i) => '2026-12-26T10:00:0$i.000Z';
    void made(
      String name, {
      required List<List<Map<String, dynamic>>> sent,
      required List<Map<String, dynamic>> held,
      required int by,
      required List<String> want,
      bool unsure = false,
    }) =>
        test('which first save is stored: $name', () {
          final b = landedGymCreate(
            sent: [
              for (final (i, x) in sent.indexed)
                GymWorkoutCopy(row: const {}, sets: x, version: at(i)),
            ],
            held: GymWorkoutCopy(
                row: const {},
                sets: held,
                version: at(by).replaceFirst('Z', '+00:00')),
          );
          expect(show(b.base!.sets), want);
          expect(b.unsure, unsure);
        });

    made('the only one, whatever the account shows',
        sent: [[bench, row]],
        held: [bench],
        by: 9,
        want: ['Bench 5x60', 'Row 8x50']);
    made('the one whose stamp the account has',
        sent: [[bench], [bench, row], [bench, squat]],
        held: [bench, row],
        by: 1,
        want: ['Bench 5x60', 'Row 8x50']);
    made('a set of an older one is left to the runner once more was logged',
        sent: [[bench, row], [bench, squat]],
        held: [bench, row],
        by: 9,
        want: ['Bench 5x60'],
        unsure: true);
    made('a set the account does not show was not stored',
        sent: [[bench], [bench, row]],
        held: [bench, squat],
        by: 9,
        want: ['Bench 5x60']);

    void named(
      String name, {
      required List<(String?, List<Map<String, dynamic>>)> sent,
      required Set<String> landed,
      required List<String>? want,
    }) =>
        test('the account says which first save it stored: $name', () {
          final b = landedGymCreate(
            sent: [
              for (final (saveId, x) in sent)
                GymWorkoutCopy(
                    row: const {}, sets: x, version: at(0), saveId: saveId),
            ],
            held: GymWorkoutCopy(
                row: const {}, sets: [bench, row], version: at(9)),
            landed: landed,
          );
          expect(b.base == null ? null : show(b.base!.sets), want);
          expect(b.unsure, isFalse);
        });

    named('the one it names, whatever it shows',
        sent: [('a', [bench]), ('b', [bench, row])],
        landed: {'a'},
        want: ['Bench 5x60']);
    named('one without an id, when it names none',
        sent: [(null, [bench]), ('b', [bench, row])],
        landed: {},
        want: ['Bench 5x60']);
    named('none, when each had an id',
        sent: [('a', [bench]), ('b', [bench, row])],
        landed: {},
        want: null);
  });
}
