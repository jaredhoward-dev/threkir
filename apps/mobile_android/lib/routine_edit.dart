/// What the routine builder holds for each exercise and set, and the two ways
/// between that and a stored routine (decisions § 3161, § 3233).
///
/// Dart twin of `apps/web/src/lib/gym/routine_edit.ts`: keep the algorithm,
/// edge cases and outputs in lockstep. Web's `reshowWeights` has no twin,
/// because the phone reads its weight unit before any form can open.
///
/// A stored value the form only shows rounded (a load in the runner's unit, a
/// share of a max) keeps its exact stored figure until the runner types in
/// that field: 60 kg shown as 132.3 lbs must not come back as 60.01 kg because
/// the title was edited. The same comparison decides whether the form is dirty.
library;

import 'gym_prs.dart' show namesAnExercise, normaliseExerciseName;
import 'gym_routine.dart' show rpeInputString;
import 'local_routine_store.dart';
import 'routine_editor_build.dart';
import 'typed_decimal.dart';

enum RoutineSetField { reps, repsMax, weight, rest, duration, distance, rpe }

enum RoutineParamField { incrementKg, percent, oneRm, targetRpe }

class RoutineEditSet {
  RoutineEditSet({
    this.setType = 'working',
    Map<RoutineSetField, String>? fields,
    this.stored,
    this.shown,
  }) : fields = {for (final f in RoutineSetField.values) f: '', ...?fields};

  String setType;
  final Map<RoutineSetField, String> fields;

  /// The stored set this row was filled from, and what each field showed.
  final StoredRoutineSet? stored;
  final Map<RoutineSetField, String>? shown;
}

class RoutineEditExercise {
  RoutineEditExercise({
    this.name = '',
    this.modality = 'weight_reps',
    this.progression = 'none',
    this.supersetWithNext = false,
    Map<RoutineParamField, String>? params,
    List<RoutineEditSet>? sets,
    this.stored,
    this.shown,
  })  : params = {for (final f in RoutineParamField.values) f: '', ...?params},
        sets = sets ?? [RoutineEditSet()];

  String name;
  String modality;
  String progression;

  /// Brackets this exercise into a superset with the one below it; a run of
  /// flagged exercises forms one group at build time.
  bool supersetWithNext;
  final Map<RoutineParamField, String> params;
  final List<RoutineEditSet> sets;
  final StoredRoutineExercise? stored;
  final Map<RoutineParamField, String>? shown;
}

class RoutineWeightFormat {
  const RoutineWeightFormat({required this.show, required this.parse});
  final String Function(double? kg) show;
  final double? Function(String raw) parse;
}

num? _numberIn(Map<String, dynamic> params, String key) {
  final v = params[key];
  return v is num && v.isFinite ? v : null;
}

bool _byReps(String modality) =>
    modality == 'weight_reps' || modality == 'bodyweight_reps';

int? _int(String raw) => int.tryParse(raw.trim());

Map<RoutineSetField, String> _shownSet(
  StoredRoutineSet s,
  RoutineWeightFormat weight,
) =>
    {
      RoutineSetField.reps: rpeInputString(s.targetRepsMin),
      // A connected app stores a single rep target as an equal pair. Shown as a
      // range, raising the first number alone would leave max below min.
      RoutineSetField.repsMax: s.targetRepsMax == s.targetRepsMin
          ? ''
          : rpeInputString(s.targetRepsMax),
      RoutineSetField.weight: weight.show(s.targetWeightKg),
      RoutineSetField.rest: rpeInputString(s.restS),
      RoutineSetField.duration: rpeInputString(s.targetDurationS),
      RoutineSetField.distance: rpeInputString(s.targetDistanceM),
      RoutineSetField.rpe: rpeInputString(s.targetRpe),
    };

Map<RoutineParamField, String> _shownParams(
  Map<String, dynamic> params,
  RoutineWeightFormat weight,
) {
  final percent = _numberIn(params, 'percent');
  return {
    RoutineParamField.incrementKg:
        weight.show(_numberIn(params, 'incrementKg')?.toDouble()),
    RoutineParamField.percent: percent == null
        ? ''
        : rpeInputString((percent * 10000).round() / 100),
    RoutineParamField.oneRm:
        weight.show(_numberIn(params, 'oneRmKg')?.toDouble()),
    RoutineParamField.targetRpe: rpeInputString(_numberIn(params, 'targetRpe')),
  };
}

/// Exercises in the order a session runs them. The form can only say "with the
/// next one", so a superset stored with another lift between its members is
/// pulled together where the group first appears, which is where
/// `expandRoutineSteps` already runs it.
List<StoredRoutineExercise> _inRunningOrder(
  List<StoredRoutineExercise> exercises,
) {
  final seen = <int>{};
  final out = <StoredRoutineExercise>[];
  for (final ex in exercises) {
    final group = ex.supersetGroup;
    if (group == null) {
      out.add(ex);
    } else if (seen.add(group)) {
      // List.sort is not stable, and two members may share an order.
      final members = [
        for (final (i, e) in exercises.indexed)
          if (e.supersetGroup == group) (i, e),
      ]..sort((a, b) {
          final by =
              (a.$2.supersetOrder ?? 0).compareTo(b.$2.supersetOrder ?? 0);
          return by != 0 ? by : a.$1.compareTo(b.$1);
        });
      out.addAll([for (final (_, e) in members) e]);
    }
  }
  return out;
}

List<RoutineEditExercise> editExercisesFrom(
  List<StoredRoutineExercise> exercises,
  RoutineWeightFormat weight,
) {
  final ordered = _inRunningOrder(exercises);
  if (ordered.isEmpty) return [RoutineEditExercise()];
  return [
    for (final (i, ex) in ordered.indexed)
      () {
        final shown = _shownParams(ex.progressionParams, weight);
        return RoutineEditExercise(
          name: ex.exerciseName,
          modality: ex.modality,
          progression: ex.progression,
          supersetWithNext: ex.supersetGroup != null &&
              i + 1 < ordered.length &&
              ordered[i + 1].supersetGroup == ex.supersetGroup,
          params: shown,
          sets: ex.sets.isEmpty
              ? null
              : [
                  for (final s in ex.sets)
                    () {
                      final shownSet = _shownSet(s, weight);
                      return RoutineEditSet(
                        setType: s.setType,
                        fields: shownSet,
                        stored: s,
                        shown: shownSet,
                      );
                    }(),
                ],
          stored: ex,
          shown: shown,
        );
      }(),
  ];
}

/// What the dirty check compares, "as stored" standing in for any field that
/// still shows what it was filled with. Rows are told apart by the stored copy
/// they came from, since one read before ids were kept has none.
String exercisesSnapshot(List<RoutineEditExercise> exercises) => [
      for (final ex in exercises)
        [
          if (ex.stored != null) identityHashCode(ex.stored),
          ex.name,
          ex.modality,
          ex.progression,
          ex.supersetWithNext,
          for (final f in RoutineParamField.values)
            ex.params[f] == ex.shown?[f] ? '\u0002' : ex.params[f],
          for (final s in ex.sets)
            [
              if (s.stored != null) identityHashCode(s.stored),
              s.setType,
              for (final f in RoutineSetField.values)
                s.fields[f] == s.shown?[f] ? '\u0002' : s.fields[f],
            ].join('\u0000'),
        ].join('\u0001'),
    ].join('\u0003');

/// The share of a max a set is prescribed at, while it has no typed load. The
/// form has no field for it, so it shows as the empty weight field's hint.
double? percentTarget(RoutineEditSet s) => s.stored?.targetPercent1rm;

Map<String, dynamic> _buildParams(
  RoutineEditExercise ex,
  RoutineWeightFormat weight,
) {
  final stored = ex.stored?.progressionParams ?? const <String, dynamic>{};
  // A key the form has no field for (a deload factor) belongs to its scheme.
  final params = <String, dynamic>{
    if (ex.stored?.progression == ex.progression) ...stored,
  };
  void put(RoutineParamField field, String key, num? Function(String) parse) {
    final raw = ex.params[field]!;
    final value =
        raw == ex.shown?[field] ? _numberIn(stored, key) : parse(raw);
    if (value == null) {
      params.remove(key);
    } else {
      params[key] = value;
    }
  }

  put(RoutineParamField.incrementKg, 'incrementKg', weight.parse);
  if (ex.progression == 'percent_cycle') {
    put(RoutineParamField.percent, 'percent', (raw) {
      final pct = parseTypedDecimal(raw);
      return pct == null ? null : pct / 100;
    });
    put(RoutineParamField.oneRm, 'oneRmKg', weight.parse);
  }
  if (ex.progression == 'rpe_autoreg') {
    put(RoutineParamField.targetRpe, 'targetRpe', parseTypedDecimal);
  }
  return params;
}

StoredRoutineSet _buildSet(
  RoutineEditExercise ex,
  RoutineEditSet s,
  RoutineWeightFormat weight,
) {
  final row = s.stored;
  bool untouched(RoutineSetField f) =>
      row != null && s.fields[f] == s.shown?[f];
  T? kept<T>(RoutineSetField f, T? stored, T? Function(String) parse) =>
      untouched(f) ? stored : parse(s.fields[f]!);
  // A target the chosen measure does not show is dropped when the measure
  // changes, and otherwise left as it was stored.
  final sameMeasure = row != null && ex.stored?.modality == ex.modality;
  T? hidden<T>(T? stored) => sameMeasure ? stored : null;

  final byReps = _byReps(ex.modality);
  final byWeight = ex.modality == 'weight_reps';
  final weightKg = byWeight
      ? kept(RoutineSetField.weight, row?.targetWeightKg, weight.parse)
      : null;
  return StoredRoutineSet(
    id: row?.id,
    setType: s.setType,
    targetRepsMin: byReps
        ? kept(RoutineSetField.reps, row?.targetRepsMin, _int)
        : hidden(row?.targetRepsMin),
    targetRepsMax: !byReps
        ? hidden(row?.targetRepsMax)
        : untouched(RoutineSetField.reps) && untouched(RoutineSetField.repsMax)
            ? row?.targetRepsMax
            : _int(s.fields[RoutineSetField.repsMax]!),
    targetWeightKg: weightKg,
    targetPercent1rm: byWeight && weightKg == null ? percentTarget(s) : null,
    targetRpe: kept(RoutineSetField.rpe, row?.targetRpe, parseTypedDecimal),
    restS: kept<num>(RoutineSetField.rest, row?.restS, _int),
    targetDurationS: ex.modality == 'time'
        ? kept(RoutineSetField.duration, row?.targetDurationS, _int)
        : hidden(row?.targetDurationS),
    targetDistanceM: ex.modality == 'distance'
        ? kept(
            RoutineSetField.distance, row?.targetDistanceM, parseTypedDecimal)
        : hidden(row?.targetDistanceM),
  );
}

enum RoutineProblem { needExercise, needExerciseName, repsRange }

/// What stops the form being saved, or null.
RoutineProblem? routineProblem(List<RoutineEditExercise> exercises) {
  // A blank row the runner never filled in is dropped, but a saved exercise
  // whose name was cleared is not a request to delete it.
  if (exercises.any((e) => e.stored != null && !namesAnExercise(e.name))) {
    return RoutineProblem.needExerciseName;
  }
  final named = exercises.where((e) => namesAnExercise(e.name)).toList();
  if (named.isEmpty) return RoutineProblem.needExercise;
  final backwards = named.any((e) =>
      _byReps(e.modality) &&
      e.sets.any((s) {
        final min = _int(s.fields[RoutineSetField.reps]!);
        final max = _int(s.fields[RoutineSetField.repsMax]!);
        return min != null && max != null && max < min;
      }));
  return backwards ? RoutineProblem.repsRange : null;
}

List<StoredRoutineExercise> buildRoutineExercises(
  List<RoutineEditExercise> exercises,
  RoutineWeightFormat weight,
) {
  // Drop blank-named exercises first so superset linking only sees real rows
  // (a blank row between two flagged blocks must not bridge them). Blank on
  // the KEY: gym_routine_exercises.exercise_key carries `length(...) between 1
  // and 120`, so a name the canonical fold empties is a 23514.
  final named = exercises.where((e) => namesAnExercise(e.name)).toList();
  final groups =
      assignSupersetGroups([for (final e in named) e.supersetWithNext]);
  return [
    for (final (i, ex) in named.indexed)
      StoredRoutineExercise(
        id: ex.stored?.id,
        exerciseName: ex.name.trim(),
        exerciseKey: normaliseExerciseName(ex.name.trim()),
        supersetGroup: groups[i].supersetGroup,
        supersetOrder: groups[i].supersetOrder,
        modality: ex.modality,
        progression: ex.progression,
        progressionParams: _buildParams(ex, weight),
        sets: [for (final s in ex.sets) _buildSet(ex, s, weight)],
      ),
  ];
}

List<T> moveExercise<T>(List<T> exercises, int from, int to) {
  final out = [...exercises];
  if (from < 0 || from >= out.length || to < 0 || to >= out.length) return out;
  out.insert(to, out.removeAt(from));
  return out;
}
