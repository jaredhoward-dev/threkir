// Parity mirror of `apps/web/src/lib/gym/routine_edit.test.ts`, less the case
// for a weight unit that arrives after the form is drawn, which cannot happen
// here.
import 'package:flutter_test/flutter_test.dart';

import '../lib/local_routine_store.dart';
import '../lib/preferences.dart';
import '../lib/routine_edit.dart';

RoutineWeightFormat _format(WeightUnit unit) => RoutineWeightFormat(
      show: (kg) => kg == null
          ? ''
          : WeightFormat.toDisplay(kg, unit)
              .toStringAsFixed(1)
              .replaceFirst(RegExp(r'\.0$'), ''),
      parse: (raw) => WeightFormat.parseToKg(raw, unit),
    );
final _kg = _format(WeightUnit.kg);
final _lbs = _format(WeightUnit.lbs);

StoredRoutineSet _set(
  String id, {
  String type = 'working',
  int? min = 5,
  int? max,
  double? kg = 60,
  double? percent,
  double? rpe,
  num? rest = 90,
  int? seconds,
}) =>
    StoredRoutineSet(
      id: id,
      setType: type,
      targetRepsMin: min,
      targetRepsMax: max,
      targetWeightKg: kg,
      targetPercent1rm: percent,
      targetRpe: rpe,
      restS: rest,
      targetDurationS: seconds,
    );

StoredRoutineExercise _exercise(
  String id, {
  int? group,
  int? order,
  String modality = 'weight_reps',
  String progression = 'none',
  Map<String, dynamic> params = const {},
  List<StoredRoutineSet>? sets,
}) =>
    StoredRoutineExercise(
      id: id,
      exerciseName: 'Lift $id',
      exerciseKey: 'lift $id',
      supersetGroup: group,
      supersetOrder: order,
      modality: modality,
      progression: progression,
      progressionParams: params,
      sets: sets ?? [_set('$id-s0')],
    );

List<Map<String, dynamic>> _json(List<StoredRoutineExercise> exercises) =>
    [for (final e in exercises) e.toJson()];

void main() {
  test('a routine opened and built again is the routine that was stored, ids '
      'included', () {
    final stored = [
      _exercise('a',
          group: 1,
          order: 0,
          progression: 'five_by_five',
          params: {'incrementKg': 1.25, 'deloadFactor': 0.85},
          sets: [_set('a0', type: 'warmup', kg: 61.25), _set('a1', max: 5)]),
      _exercise('b',
          group: 1,
          order: 1,
          progression: 'percent_cycle',
          params: {'percent': 0.725, 'oneRmKg': 101.3},
          sets: [_set('b0', kg: null, percent: 72.5, max: 8)]),
      _exercise('c',
          modality: 'time',
          sets: [_set('c0', min: 3, kg: null, seconds: 45, rpe: 7.5)]),
    ];
    for (final unit in [_kg, _lbs]) {
      expect(
        _json(buildRoutineExercises(editExercisesFrom(stored, unit), unit)),
        _json(stored),
      );
    }
  });

  test('in pounds, a load nobody typed over keeps its exact kilograms and a '
      'typed one converts', () {
    final edit = editExercisesFrom([
      _exercise('a', sets: [_set('s0'), _set('s1')]),
    ], _lbs);
    expect(edit[0].sets[0].fields[RoutineSetField.weight], '132.3');
    edit[0].name = 'Renamed';
    edit[0].sets[1].fields[RoutineSetField.weight] = '135';
    final built = buildRoutineExercises(edit, _lbs).single;
    expect(built.sets[0].targetWeightKg, 60);
    expect(built.sets[1].targetWeightKg, closeTo(61.235, 0.001));
  });

  test('a number typed back to what the field showed is the stored load again',
      () {
    final edit = editExercisesFrom([_exercise('a')], _lbs);
    final clean = exercisesSnapshot(edit);
    edit[0].sets[0].fields[RoutineSetField.weight] = '140';
    expect(exercisesSnapshot(edit), isNot(clean));
    edit[0].sets[0].fields[RoutineSetField.weight] = '132.3';
    expect(exercisesSnapshot(edit), clean);
    expect(buildRoutineExercises(edit, _lbs)[0].sets[0].targetWeightKg, 60);
  });

  test('an equal rep pair shows as one number, so raising it leaves no '
      'backwards range', () {
    final edit = editExercisesFrom([
      _exercise('a', sets: [_set('s0', max: 5)]),
    ], _kg);
    expect(edit[0].sets[0].fields[RoutineSetField.repsMax], '');
    edit[0].sets[0].fields[RoutineSetField.reps] = '8';
    final s = buildRoutineExercises(edit, _kg)[0].sets[0];
    expect(s.targetRepsMin, 8);
    expect(s.targetRepsMax, isNull);
  });

  test('a share of a max stays until a load is typed', () {
    final edit = editExercisesFrom([
      _exercise('a', sets: [_set('s0', kg: null, percent: 75)]),
    ], _kg);
    expect(percentTarget(edit[0].sets[0]), 75);
    expect(buildRoutineExercises(edit, _kg)[0].sets[0].targetPercent1rm, 75);
    edit[0].sets[0].fields[RoutineSetField.weight] = '80';
    final s = buildRoutineExercises(edit, _kg)[0].sets[0];
    expect(s.targetWeightKg, 80);
    expect(s.targetPercent1rm, isNull,
        reason: 'the table refuses a load and a share together');
  });

  test('changing the measure drops the old targets, and clearing a field '
      'clears it', () {
    final edit = editExercisesFrom([_exercise('a')], _kg);
    edit[0].modality = 'time';
    edit[0].sets[0].fields[RoutineSetField.duration] = '30';
    edit[0].sets[0].fields[RoutineSetField.rest] = '';
    final s = buildRoutineExercises(edit, _kg)[0].sets[0];
    expect(s.targetDurationS, 30);
    expect(s.targetRepsMin, isNull);
    expect(s.targetWeightKg, isNull);
    expect(s.restS, isNull);
  });

  test('a new progression rule starts from its own numbers', () {
    final edit = editExercisesFrom([
      _exercise('a',
          progression: 'five_by_five',
          params: {'incrementKg': 2.5, 'deloadFactor': 0.8}),
    ], _kg);
    edit[0].progression = 'rpe_autoreg';
    edit[0].params[RoutineParamField.targetRpe] = '8';
    expect(buildRoutineExercises(edit, _kg)[0].progressionParams,
        {'incrementKg': 2.5, 'targetRpe': 8});
  });

  test('a superset stored with a lift between its members keeps the order it '
      'is run in', () {
    final stored = [
      _exercise('a', group: 4, order: 0),
      _exercise('b'),
      _exercise('c', group: 4, order: 1),
    ];
    final built = buildRoutineExercises(editExercisesFrom(stored, _kg), _kg);
    expect(built.map((e) => e.id), ['a', 'c', 'b']);
    expect(built.map((e) => e.supersetOrder), [0, 1, null]);
  });

  test('moving, adding and removing keep the ids of what stays', () {
    final edit = moveExercise(
      editExercisesFrom([_exercise('a'), _exercise('b'), _exercise('c')], _kg),
      2,
      0,
    ).where((e) => e.stored?.id != 'b').toList()
      ..add(RoutineEditExercise(name: 'New'))
      ..add(RoutineEditExercise());
    final built = buildRoutineExercises(edit, _kg);
    expect(built.map((e) => e.id), ['c', 'a', null]);
    expect(built[0].sets.map((s) => s.id), ['c-s0']);
    expect(moveExercise(edit, 0, -1), edit,
        reason: 'a move past the end is nothing');
  });

  test('a form that cannot be saved says why', () {
    expect(routineProblem([RoutineEditExercise()]), RoutineProblem.needExercise);
    final cleared = editExercisesFrom([_exercise('a'), _exercise('b')], _kg);
    cleared[0].name = ' ';
    expect(routineProblem(cleared), RoutineProblem.needExerciseName,
        reason: 'clearing a name is not a delete');
    final range = editExercisesFrom([_exercise('a')], _kg);
    range[0].sets[0].fields[RoutineSetField.repsMax] = '3';
    expect(routineProblem(range), RoutineProblem.repsRange);
    range[0].modality = 'time';
    expect(routineProblem(range), isNull,
        reason: 'a range the measure hides is not judged');
  });
}
