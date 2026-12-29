/// What the Waiting for you screen says about a request (issue #1684 P3.4,
/// decisions § 3223): what differs between before and after, and what a deleted
/// item held. The rules are web's, in `settings/change_requests.ts`; the calls
/// are in `api_client`.
library;

import 'dart:math' as math;

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart'
    show ActivityType, parseIsoStrictValue;

import 'activity_type_labels.dart';
import 'gym_prs.dart';
import 'l10n/date_format.dart';
import 'l10n/gen/app_localizations.dart';
import 'l10n/list_format.dart';
import 'l10n/number_format.dart';
import 'preferences.dart';
import 'workout_summary.dart';
import 'workout_summary_format.dart';

/// One thing that differs. A side with no lines had, or will have, nothing.
typedef ChangeLine = ({String label, List<String> before, List<String> after});

/// [partial]: something also differs that [lines] cannot show, which the screen
/// says, since the runner is asked to approve it.
typedef ChangeText = ({List<ChangeLine> lines, bool partial});

typedef DeleteFacts = ({
  List<({String label, String value})> facts,
  bool partial,
});

String changeRequestKind(AppLocalizations l10n, ChangeRequest r) =>
    switch (r.itemKind) {
      'gym_workout' => l10n.recentlyDeletedKindWorkout,
      'water_day' => l10n.nutritionWater,
      'saved_meal' => l10n.waitingKindSavedMeal,
      'recipe' => l10n.waitingKindRecipe,
      'run' => l10n.recentlyDeletedKindRun,
      'setting' => l10n.waitingKindSetting,
      'gym_routine' => l10n.recentlyDeletedKindRoutine,
      'food' => l10n.recentlyDeletedKindFood,
      'training_plan' => l10n.waitingKindPlan,
      _ => l10n.waitingKindOther,
    };

/// The line under "Changed by" for a change the runner approved in the chat.
/// One approved on this screen needs no line: the runner did it here.
String? changeRequestAnsweredIn(AppLocalizations l10n, ChangeRequest r) =>
    !r.isApplied
        ? null
        : switch (r.answeredIn) {
            'chat' => l10n.waitingApprovedInChat,
            'app' => null,
            _ => null,
          };

String changeRequestName(AppLocalizations l10n, ChangeRequest r) {
  final title = r.before['title'];
  return r.itemName ??
      (title is String && title.trim().isNotEmpty
          ? title.trim()
          : changeRequestKind(l10n, r));
}

DateTime? changeRequestDate(ChangeRequest r) =>
    r.itemDate ??
    parseIsoStrictValue(r.before['started_at']) ??
    changeRequestDay(r);

/// The calendar day a request about water is for.
DateTime? changeRequestDay(ChangeRequest r) => _day(r.before['day']);

DateTime? _day(Object? day) =>
    day is String && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day)
        // zone-verbatim: as an instant it would show as the day before out west.
        ? DateTime.tryParse(day)
        : null;

/// What a request to end a training plan says: the plan's two days and how it
/// would end, `completed` or `abandoned`. [ending] is null when the row does
/// not say, and then there is nothing to approve.
typedef PlanEndText = ({DateTime? start, DateTime? end, String? ending});

PlanEndText planEndText(ChangeRequest r) {
  final status = r.after?['status'];
  return (
    start: _day(r.before['start_date']),
    end: _day(r.before['end_date']),
    ending: r.isEnd &&
            r.itemKind == 'training_plan' &&
            (status == 'completed' || status == 'abandoned')
        ? status as String
        : null,
  );
}

/// Whether Approve is offered. Ending a plan cannot be undone, so it is only
/// offered when the screen can say how the plan would end.
bool canApproveChangeRequest(ChangeRequest r) =>
    !r.isEnd || planEndText(r).ending != null;

const _fieldOrder = [
  'title',
  'name',
  'item_name',
  'meal_slot',
  'servings',
  'per_serving',
  'water_ml',
  'started_at',
  'duration_s',
  'distance_m',
  'notes',
  'activity_type',
  'is_dnf',
  'exercise_count',
  'set_count',
  'photo_count',
  'comment_count',
  'kudos_count',
  'workouts_kept',
  'calories',
  'protein_g',
  'carbs_g',
  'fat_g',
  'fiber_g',
  'sugar_g',
  'sodium_mg',
  'saturated_fat_g',
  'cholesterol_mg',
  'is_estimate',
];

String _label(AppLocalizations l10n, String key) => switch (key) {
      'title' || 'name' || 'item_name' => l10n.waitingFieldName,
      'meal_slot' => l10n.nutritionMealSlot,
      'servings' => l10n.waitingFieldServings,
      'per_serving' => l10n.waitingFieldPerServing,
      'water_ml' => l10n.waitingFieldWater,
      'started_at' => l10n.waitingFieldStart,
      'duration_s' => l10n.waitingFieldLength,
      'distance_m' => l10n.runDetailFieldDistance,
      'notes' => l10n.waitingFieldNotes,
      'activity_type' => l10n.addRunSectionActivity,
      'is_dnf' => l10n.planRecapRaceDnf,
      'exercise_count' => l10n.waitingFieldExercises,
      'set_count' => l10n.waitingFieldSets,
      'photo_count' => l10n.runPhotosTitle,
      'comment_count' => l10n.waitingFieldComments,
      'kudos_count' => l10n.waitingFieldKudos,
      'workouts_kept' => l10n.waitingFieldWorkoutsKept,
      'calories' => l10n.nutritionCalories,
      'protein_g' => l10n.nutritionProtein,
      'carbs_g' => l10n.nutritionCarbs,
      'fat_g' => l10n.nutritionFat,
      'fiber_g' => l10n.nutritionFiber,
      'sugar_g' => l10n.nutritionSugar,
      'sodium_mg' => l10n.nutritionSodium,
      'saturated_fat_g' => l10n.nutritionSaturatedFat,
      'cholesterol_mg' => l10n.nutritionCholesterol,
      'is_estimate' => l10n.nutritionEstimate,
      _ => l10n.waitingFieldOther,
    };

String _slot(AppLocalizations l10n, String slot) => switch (slot) {
      'breakfast' => l10n.nutritionSlotBreakfast,
      'lunch' => l10n.nutritionSlotLunch,
      'dinner' => l10n.nutritionSlotDinner,
      'snack' => l10n.nutritionSlotSnack,
      _ => slot,
    };

const _amounts = {'calories', 'protein_g', 'carbs_g', 'fat_g'};

/// The amounts that are known, in the order the diary shows them.
List<String> _amountParts(
    AppLocalizations l10n, String tag, Map<Object?, Object?> v) {
  String? n(String key) =>
      v[key] is num ? formatTrimmed((v[key]! as num).toDouble(), tag) : null;
  return [
    if (n('calories') case final kcal?) '$kcal ${l10n.runUnitKcal}',
    if (n('protein_g') case final g?) l10n.waitingProtein(g),
    if (n('carbs_g') case final g?) l10n.waitingCarbs(g),
    if (n('fat_g') case final g?) l10n.waitingFat(g),
  ];
}

/// Every millilitre shows, so two different totals never read the same.
String _litres(num ml, String tag) {
  final litres = ml / 1000;
  return '${ml % 10 == 0 ? formatTrimmed(litres, tag) : formatFixed(litres, 3, tag)} L';
}

/// Null for a value that cannot be put in words.
List<String>? _fieldText(
    AppLocalizations l10n, String tag, String key, Object? v) {
  if (v == null) return const [];
  if (v is String) {
    if (key == 'started_at') {
      final at = parseIsoStrictValue(v);
      return at == null ? null : [formatDateTime(at, tag)];
    }
    if (key == 'meal_slot') return [_slot(l10n, v)];
    if (key == 'activity_type') {
      return [
        ActivityType.values.any((t) => t.name == v)
            ? activityTypeLabelFor(l10n, v)
            : v
      ];
    }
    return v.trim().isEmpty ? const [] : [v.trim()];
  }
  if (v is bool) {
    return key == 'is_dnf' || key == 'is_estimate'
        ? [v ? l10n.waitingYes : l10n.waitingNo]
        : null;
  }
  if (v is num) {
    return switch (key) {
      'duration_s' => [formatSpokenDuration(l10n, spokenDuration(v))],
      'water_ml' => [_litres(v, tag)],
      'distance_m' => [
          UnitFormat.shortDistance(v.toDouble(), activeDistanceUnit, tag)
        ],
      'calories' => ['${formatTrimmed(v.toDouble(), tag)} ${l10n.runUnitKcal}'],
      _ when key.endsWith('_mg') => ['${formatTrimmed(v.toDouble(), tag)} mg'],
      _ when key.endsWith('_g') => ['${formatTrimmed(v.toDouble(), tag)} g'],
      _ => [formatTrimmed(v.toDouble(), tag)],
    };
  }
  if (key == 'per_serving' && v is Map && v.keys.every(_amounts.contains)) {
    return _amountParts(l10n, tag, v);
  }
  return null;
}

/// An absent value and a null one are the same.
bool _same(Object? a, Object? b) {
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_same(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map && b is Map) {
    return {...a.keys, ...b.keys}.every((k) => _same(a[k], b[k]));
  }
  return a == b;
}

typedef _Set = ({String exercise, String text, Map<Object?, Object?> raw});

const _setKeys = {
  'exercise',
  'reps',
  'weight_kg',
  'duration_s',
  'rpe',
  'set_type',
  'target_reps_min',
  'target_reps_max',
  'target_weight_kg',
  'target_percent_1rm',
  'target_rpe',
  'rest_s',
  'tempo',
  'target_duration_s',
  'target_distance_m',
};

/// Whether a set holds a value [_readSets] leaves out of its text.
bool _hasMore(_Set s) =>
    s.raw.entries.any((e) => e.value != null && !_setKeys.contains(e.key));

String _setType(AppLocalizations l10n, String type) => switch (type) {
      'warmup' => l10n.gymRoutineSetTypeWarmup,
      'dropset' => l10n.gymRoutineSetTypeDropset,
      'amrap' => l10n.gymRoutineSetTypeAmrap,
      'failure' => l10n.gymRoutineSetTypeFailure,
      'backoff' => l10n.gymRoutineSetTypeBackoff,
      _ => type,
    };

String _modality(AppLocalizations l10n, String modality) => switch (modality) {
      'weight_reps' => l10n.gymRoutineModalityWeightReps,
      'time' => l10n.gymRoutineModalityTime,
      'distance' => l10n.gymRoutineModalityDistance,
      'bodyweight_reps' => l10n.gymRoutineModalityBodyweightReps,
      _ => modality,
    };

/// Null when it is not a list of sets.
List<_Set>? _readSets(AppLocalizations l10n, String tag, Object? v) {
  if (v == null) return const [];
  if (v is! List) return null;
  final out = <_Set>[];
  for (final s in v) {
    if (s is! Map) return null;
    final reps = s['reps'];
    final kg = s['weight_kg'];
    final load =
        kg is num ? WeightFormat.format(kg.toDouble(), activeWeightUnit) : null;
    final seconds = s['duration_s'];
    final rpe = s['rpe'];
    final type = s['set_type'];
    final exercise = s['exercise'];
    final parts = [
      if (reps is num)
        load == null ? l10n.waitingReps(reps) : '${formatTrimmed(reps.toDouble(), tag)} × $load'
      else
        ?load,
      if (seconds is num) formatSpokenDuration(l10n, spokenDuration(seconds)),
      if (rpe is num) '${l10n.gymRpe} ${formatTrimmed(rpe.toDouble(), tag)}',
      if (type is String && type.trim().isNotEmpty && type != 'working')
        _setType(l10n, type),
    ];
    out.add((
      exercise: exercise is String && exercise.trim().isNotEmpty
          ? exercise.trim()
          : l10n.waitingFieldOther,
      text: parts.isEmpty
          ? l10n.waitingEmptySet
          : formatList(l10n, parts, kind: ListKind.plain),
      raw: s,
    ));
  }
  return out;
}

typedef _Routine = ({
  List<_Set> sets,
  Map<String, String> notes,

  /// What each exercise is measured by, in the order they are done.
  List<({String exercise, String? modality})> modalities,
});

/// A routine's exercises as one list of sets, worded as targets. Null when it
/// is not a list of exercises.
_Routine? _readRoutine(AppLocalizations l10n, String tag, Object? v) {
  final sets = <_Set>[];
  final notes = <String, String>{};
  final modalities = <({String exercise, String? modality})>[];
  if (v == null) return (sets: sets, notes: notes, modalities: modalities);
  if (v is! List) return null;
  String? words(Object? s) =>
      s is String && s.trim().isNotEmpty ? s.trim() : null;
  String n(num x) => formatTrimmed(x.toDouble(), tag);
  for (final e in v) {
    if (e is! Map) return null;
    final list = e['sets'];
    if (list is! List) return null;
    final exercise = words(e['exercise_name']) ?? l10n.waitingFieldOther;
    if (words(e['notes']) case final note?) {
      notes[exercise] =
          notes.containsKey(exercise) ? '${notes[exercise]}\n$note' : note;
    }
    modalities.add((exercise: exercise, modality: words(e['modality'])));
    for (final s in list) {
      if (s is! Map) return null;
      final min = s['target_reps_min'];
      final top = s['target_reps_max'];
      final max = top is num && top != min ? top : null;
      final kg = s['target_weight_kg'];
      final percent = s['target_percent_1rm'];
      final load = kg is num
          ? WeightFormat.format(kg.toDouble(), activeWeightUnit)
          : percent is num
              ? '${n(percent)} ${l10n.gymRoutineProgressionPercentLabel}'
              : null;
      final reps =
          min is! num ? null : (max == null ? n(min) : '${n(min)}–${n(max)}');
      final seconds = s['target_duration_s'];
      final metres = s['target_distance_m'];
      final rpe = s['target_rpe'];
      final rest = s['rest_s'];
      final type = s['set_type'];
      final parts = [
        if (reps != null && load != null)
          '$reps × $load'
        else if (min is num)
          max == null
              ? l10n.waitingReps(min)
              : '${l10n.gymRoutineTargetReps} $reps'
        else
          ?load,
        if (seconds is num) formatSpokenDuration(l10n, spokenDuration(seconds)),
        if (metres is num)
          UnitFormat.shortDistance(metres.toDouble(), activeDistanceUnit, tag),
        if (rpe is num) '${l10n.gymRpe} ${n(rpe)}',
        if (rest is num) '${l10n.gymRoutineRestLabel} ${n(rest)}',
        if (words(s['tempo']) case final tempo?)
          '${l10n.waitingFieldTempo} $tempo',
        if (type is String && type.trim().isNotEmpty && type != 'working')
          _setType(l10n, type),
      ];
      sets.add((
        exercise: exercise,
        text: parts.isEmpty
            ? l10n.waitingEmptySet
            : formatList(l10n, parts, kind: ListKind.plain),
        // The app stores one rep target with no top; a connected app's has
        // the top equal to it. They are the same set.
        raw: {...s, 'exercise': exercise, 'target_reps_max': top ?? min},
      ));
    }
  }
  return (sets: sets, notes: notes, modalities: modalities);
}

ChangeText _routineLines(
    AppLocalizations l10n, _Routine before, _Routine after) {
  final sets = _setLines(l10n, before.sets, after.sets);
  final lines = [...sets.lines];
  bool there(_Routine side, String exercise) =>
      side.sets.any((s) => sameExerciseName(s.exercise, exercise));
  List<String> measured(_Routine side, String exercise) => [
        for (final e in side.modalities)
          if (sameExerciseName(e.exercise, exercise) && e.modality != null)
            _modality(l10n, e.modality!),
      ];
  final listed = <String, String>{};
  for (final e in before.modalities) {
    listed.putIfAbsent(normaliseExerciseName(e.exercise), () => e.exercise);
  }
  for (final exercise in listed.values) {
    final a = measured(before, exercise);
    final b = measured(after, exercise);
    if (!after.modalities.any((e) => sameExerciseName(e.exercise, exercise)) ||
        _same(a, b)) {
      continue;
    }
    lines.add((
      label: formatList(l10n, [exercise, l10n.gymRoutineModality],
          kind: ListKind.plain),
      before: a,
      after: b,
    ));
  }
  for (final exercise in {...before.notes.keys, ...after.notes.keys}) {
    final a = before.notes[exercise];
    final b = after.notes[exercise];
    if (a == b || !there(after, exercise)) continue;
    lines.add((
      label: formatList(l10n, [exercise, l10n.waitingFieldNotes],
          kind: ListKind.plain),
      before: [?a],
      after: [?b],
    ));
  }
  final setsDiffer = !_same(
      [for (final s in before.sets) s.raw], [for (final s in after.sets) s.raw]);
  List<String> names(_Routine side) =>
      [for (final e in side.modalities) e.exercise];
  // No set line can show an exercise that has no sets.
  bool setlessGone(_Routine side, _Routine other) => names(side).any((e) =>
      !there(side, e) && !names(other).any((o) => sameExerciseName(o, e)));
  return (
    lines: lines,
    partial: (setsDiffer && sets.partial) ||
        setlessGone(before, after) ||
        setlessGone(after, before) ||
        (sets.lines.isEmpty && !_same(names(before), names(after))) ||
        lines.isEmpty,
  );
}

Map<String, List<_Set>> _byExercise(List<_Set> sets) {
  final out = <String, List<_Set>>{};
  for (final s in sets) {
    (out[s.exercise] ??= []).add(s);
  }
  return out;
}

/// The exercises in the order they are done, leaving out any [other] lacks.
List<String> _sequence(List<_Set> sets, Map<String, List<_Set>> other) => [
      for (var i = 0; i < sets.length; i++)
        if (other.containsKey(sets[i].exercise) &&
            (i == 0 || sets[i - 1].exercise != sets[i].exercise))
          sets[i].exercise,
    ];

ChangeText _setLines(
    AppLocalizations l10n, List<_Set> before, List<_Set> after) {
  final lines = <ChangeLine>[];
  var partial = [...before, ...after].any(_hasMore);
  final was = _byExercise(before);
  final becomes = _byExercise(after);
  for (final exercise in {...was.keys, ...becomes.keys}) {
    final a = was[exercise] ?? const <_Set>[];
    final b = becomes[exercise] ?? const <_Set>[];
    if (a.isEmpty || b.isEmpty) {
      lines.add((
        label: exercise,
        before: [for (final s in a) s.text],
        after: [for (final s in b) s.text],
      ));
      continue;
    }
    // Sets equal at both ends are set aside first, so taking out one set does
    // not read as a change to every set after it.
    final shorter = math.min(a.length, b.length);
    var start = 0;
    while (start < shorter && _same(a[start].raw, b[start].raw)) {
      start++;
    }
    var end = 0;
    while (end < shorter - start &&
        _same(a[a.length - 1 - end].raw, b[b.length - 1 - end].raw)) {
      end++;
    }
    for (var i = start; i < math.max(a.length, b.length) - end; i++) {
      final x = i < a.length - end ? a[i] : null;
      final y = i < b.length - end ? b[i] : null;
      if (x != null && y != null && _same(x.raw, y.raw)) continue;
      if (x?.text == y?.text) {
        partial = true;
        continue;
      }
      lines.add((
        label: l10n.waitingFieldSet(exercise, i + 1),
        before: [?x?.text],
        after: [?y?.text],
      ));
    }
  }
  final from = _sequence(before, becomes);
  final to = _sequence(after, was);
  if (!_same(from, to)) {
    lines.add((label: l10n.waitingFieldOrder, before: from, after: to));
  }
  return (lines: lines, partial: partial || lines.isEmpty);
}

typedef _Food = ({
  String? id,
  String name,
  String text,
  Map<Object?, Object?> raw,
});

const _foodKeys = {'id', 'item_name', 'meal_slot', 'quantity', ..._amounts};

/// Null when it is not a list of foods.
List<_Food>? _readFoods(AppLocalizations l10n, String tag, Object? v) {
  if (v == null) return const [];
  if (v is! List) return null;
  String? words(Object? s) =>
      s is String && s.trim().isNotEmpty ? s.trim() : null;
  final out = <_Food>[];
  for (final f in v) {
    if (f is! Map) return null;
    final parts = _amountParts(l10n, tag, f);
    final amounts = parts.isEmpty
        ? l10n.waitingEmptySet
        : formatList(l10n, parts, kind: ListKind.plain);
    final quantity = f['quantity'];
    final shown = quantity is num && quantity != 1
        ? '${formatTrimmed(quantity.toDouble(), tag)} × ($amounts)'
        : amounts;
    final slot = words(f['meal_slot']);
    out.add((
      id: words(f['id']),
      name: words(f['item_name']) ?? l10n.waitingFieldOther,
      text: slot == null
          ? shown
          : formatList(l10n, [_slot(l10n, slot), shown], kind: ListKind.plain),
      raw: f,
    ));
  }
  return out;
}

/// Foods are matched by id, so a renamed one is one change and not two.
ChangeText _foodLines(
    AppLocalizations l10n, List<_Food> before, List<_Food> after) {
  final lines = <ChangeLine>[];
  var partial = [...before, ...after].any((f) => f.raw.entries
      .any((e) => e.value != null && !_foodKeys.contains(e.key)));
  _Food? kept(_Food f, List<_Food> side) =>
      f.id == null ? null : side.where((o) => o.id == f.id).firstOrNull;
  for (final f in before) {
    final now = kept(f, after);
    if (now == null) {
      lines.add((label: f.name, before: [f.text], after: const []));
    } else if (f.name != now.name) {
      lines.add((
        label: f.name,
        before: [f.name, f.text],
        after: [now.name, now.text],
      ));
    } else if (f.text != now.text) {
      lines.add((label: f.name, before: [f.text], after: [now.text]));
    } else if (!_same(f.raw, now.raw)) {
      partial = true;
    }
  }
  for (final f in after) {
    if (kept(f, before) == null) {
      lines.add((label: f.name, before: const [], after: [f.text]));
    }
  }
  final from = [for (final f in before) if (kept(f, after) != null) f];
  final to = [for (final f in after) if (kept(f, before) != null) f];
  if (!_same([for (final f in from) f.id], [for (final f in to) f.id])) {
    lines.add((
      label: l10n.waitingFieldFoodOrder,
      before: [for (final f in from) f.name],
      after: [for (final f in to) f.name],
    ));
  }
  return (lines: lines, partial: partial || lines.isEmpty);
}

/// A display setting's name and the word for one of its values, as the
/// preferences screen says them (decisions § 3269). Null for a setting or a
/// value this build does not know. The list is the database's
/// (private.mcp_setting_choices).
String? _settingLabel(AppLocalizations l10n, String setting) =>
    switch (setting) {
      'default_activity_type' => l10n.prefsDefaultActivity,
      'preferred_unit' => l10n.waitingSettingDistanceUnit,
      'units_pace_format' => l10n.waitingSettingPaceFormat,
      'week_start_day' => l10n.prefsWeekStart,
      'weight_unit' => l10n.prefsWeightUnit,
      _ => null,
    };

String? _settingValue(AppLocalizations l10n, String setting, String value) =>
    switch ((setting, value)) {
      ('default_activity_type', 'run') => l10n.activityTypeRun,
      ('default_activity_type', 'walk') => l10n.activityTypeWalk,
      ('default_activity_type', 'hike') => l10n.activityTypeHike,
      ('default_activity_type', 'cycle') => l10n.activityTypeCycle,
      ('default_activity_type', 'stroller') => l10n.activityTypeStroller,
      ('preferred_unit', 'km') => l10n.prefsUnitMetric,
      ('preferred_unit', 'mi') => l10n.prefsUnitImperial,
      ('units_pace_format', 'min_per_km') => l10n.prefsPaceFormatMinPerKm,
      ('units_pace_format', 'min_per_mi') => l10n.prefsPaceFormatMinPerMi,
      ('units_pace_format', 'kph') => l10n.prefsPaceFormatKph,
      ('units_pace_format', 'mph') => l10n.prefsPaceFormatMph,
      ('week_start_day', 'monday') => l10n.prefsWeekStartMonday,
      ('week_start_day', 'sunday') => l10n.prefsWeekStartSunday,
      ('weight_unit', 'kg') => l10n.prefsWeightUnitKg,
      ('weight_unit', 'lbs') => l10n.prefsWeightUnitLbs,
      _ => null,
    };

/// The setting by its own name, and its value before and after; for the
/// distance unit also the pace format when that moves with it.
ChangeText _settingText(AppLocalizations l10n, ChangeRequest r) {
  const unknown = (lines: <ChangeLine>[], partial: true);
  final setting = r.before['setting'];
  final after = r.after;
  if (setting is! String || after == null || after['setting'] != setting) {
    return unknown;
  }
  final label = _settingLabel(l10n, setting);
  String? say(Object? v) => switch (v) {
        null => l10n.waitingSettingDefault,
        final String s => _settingValue(l10n, setting, s),
        _ => null,
      };
  final from = say(r.before['value']);
  final to = say(after['value']);
  if (label == null || from == null || to == null || from == to) {
    return unknown;
  }
  final lines = <ChangeLine>[
    (label: label, before: [from], after: [to])
  ];
  // The pace format the distance unit takes with it, as the unit picker does.
  const pace = 'units_pace_format';
  if (r.before.containsKey(pace) || after.containsKey(pace)) {
    String? sayPace(Object? v) => switch (v) {
          null => l10n.waitingSettingDefault,
          final String s => _settingValue(l10n, pace, s),
          _ => null,
        };
    final was = sayPace(r.before[pace]);
    final becomes = sayPace(after[pace]);
    if (setting != 'preferred_unit' ||
        was == null ||
        becomes == null ||
        was == becomes) {
      return (lines: lines, partial: true);
    }
    lines.add((
      label: l10n.waitingSettingPaceFormat,
      before: [was],
      after: [becomes]
    ));
  }
  return (lines: lines, partial: r.action != 'edit');
}

/// What a waiting or applied edit changes. What it leaves alone is left out,
/// but for a field of a run the app asked to set to what it already is.
ChangeText changeText(AppLocalizations l10n, String tag, ChangeRequest r) {
  final after = r.after ?? const <String, dynamic>{};
  if (r.itemKind == 'setting') return _settingText(l10n, r);
  final lines = <ChangeLine>[];
  var partial = r.after == null || r.action != 'edit';
  for (final key in {..._fieldOrder, ...r.before.keys, ...after.keys}) {
    final from = r.before[key];
    final to = after[key];
    if (_same(from, to)) {
      // A run request keeps a title or note the app sent although it matches
      // (decisions § 3248), so the runner is shown it and told it stays.
      final kept = r.itemKind == 'run' && after.containsKey(key)
          ? _fieldText(l10n, tag, key, from)
          : null;
      if (kept != null) {
        lines.add((
          label: _label(l10n, key),
          before: kept,
          after: [l10n.waitingNoChange],
        ));
      }
      continue;
    }
    if (key == 'sets') {
      final a = _readSets(l10n, tag, from);
      final b = _readSets(l10n, tag, to);
      if (a == null || b == null) {
        partial = true;
        continue;
      }
      final sets = _setLines(l10n, a, b);
      lines.addAll(sets.lines);
      partial = partial || sets.partial;
      continue;
    }
    if (key == 'exercises') {
      final a = _readRoutine(l10n, tag, from);
      final b = _readRoutine(l10n, tag, to);
      if (a == null || b == null) {
        partial = true;
        continue;
      }
      final routine = _routineLines(l10n, a, b);
      lines.addAll(routine.lines);
      partial = partial || routine.partial;
      continue;
    }
    if (key == 'foods') {
      final a = _readFoods(l10n, tag, from);
      final b = _readFoods(l10n, tag, to);
      if (a == null || b == null) {
        partial = true;
        continue;
      }
      final foods = _foodLines(l10n, a, b);
      lines.addAll(foods.lines);
      partial = partial || foods.partial;
      continue;
    }
    final a = _fieldText(l10n, tag, key, from);
    final b = _fieldText(l10n, tag, key, to);
    if (a == null || b == null || _same(a, b)) {
      partial = true;
    } else {
      lines.add((label: _label(l10n, key), before: a, after: b));
    }
  }
  return (lines: lines, partial: partial || lines.isEmpty);
}

/// What a deleted item holds, beside the name and date shown above it.
DeleteFacts deleteFacts(AppLocalizations l10n, String tag, ChangeRequest r) {
  final facts = <({String label, String value})>[];
  var partial = r.before.isEmpty;
  for (final key in {..._fieldOrder, ...r.before.keys}) {
    if (key == 'title' || key == 'started_at') continue;
    final value = _fieldText(l10n, tag, key, r.before[key]);
    if (value == null) {
      partial = true;
    } else if (value.isNotEmpty) {
      facts.add((
        label: _label(l10n, key),
        value: formatList(l10n, value, kind: ListKind.plain),
      ));
    }
  }
  return (facts: facts, partial: partial);
}
