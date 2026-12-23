/// What the Waiting for you screen says about a request (issue #1684 P3.4,
/// decisions § 3223): what differs between before and after, and what a deleted
/// item held. The rules are web's, in `settings/change_requests.ts`; the calls
/// are in `api_client`.
library;

import 'dart:math' as math;

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show parseIsoStrictValue;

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
      _ => l10n.waitingKindOther,
    };

String changeRequestName(AppLocalizations l10n, ChangeRequest r) {
  final title = r.before['title'];
  return r.itemName ??
      (title is String && title.trim().isNotEmpty
          ? title.trim()
          : changeRequestKind(l10n, r));
}

DateTime? changeRequestDate(ChangeRequest r) =>
    r.itemDate ?? parseIsoStrictValue(r.before['started_at']);

const _fieldOrder = [
  'title',
  'started_at',
  'duration_s',
  'notes',
  'exercise_count',
  'set_count',
];

String _label(AppLocalizations l10n, String key) => switch (key) {
      'title' => l10n.waitingFieldName,
      'started_at' => l10n.waitingFieldStart,
      'duration_s' => l10n.waitingFieldLength,
      'notes' => l10n.waitingFieldNotes,
      'exercise_count' => l10n.waitingFieldExercises,
      'set_count' => l10n.waitingFieldSets,
      _ => l10n.waitingFieldOther,
    };

/// Null for a value that cannot be put in words.
List<String>? _fieldText(
    AppLocalizations l10n, String tag, String key, Object? v) {
  if (v == null) return const [];
  if (v is String) {
    if (key == 'started_at') {
      final at = parseIsoStrictValue(v);
      return at == null ? null : [formatDateTime(at, tag)];
    }
    return v.trim().isEmpty ? const [] : [v.trim()];
  }
  if (v is num) {
    return key == 'duration_s'
        ? [formatSpokenDuration(l10n, spokenDuration(v))]
        : [formatTrimmed(v.toDouble(), tag)];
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

/// What a waiting or applied edit changes, and nothing it leaves alone.
ChangeText changeText(AppLocalizations l10n, String tag, ChangeRequest r) {
  final after = r.after ?? const <String, dynamic>{};
  final lines = <ChangeLine>[];
  var partial = r.after == null || r.action != 'edit';
  for (final key in {..._fieldOrder, ...r.before.keys, ...after.keys}) {
    final from = r.before[key];
    final to = after[key];
    if (_same(from, to)) continue;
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
      facts.add((label: _label(l10n, key), value: value.first));
    }
  }
  return (facts: facts, partial: partial);
}
