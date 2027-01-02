// What `plan_workouts.structure` may hold. The database refuses the same
// shapes with the same words (`private.workout_structure_error`, decisions
// § 3111); this copy lets a screen read an older row without failing on it.
//
// Parity pair with apps/web/src/lib/training/workout_structure.ts — keep in
// lockstep (docs/architecture/parity_pairs.md). Shared cases:
// fixtures/workout_structure_cases.json.

import 'dart:math' as math;

import 'training.dart' show WorkoutStructure;

const int stepDistanceMaxM = 1000000;
const int stepDurationMaxS = 65535;
const int stepPaceMinS = 120;
const int stepPaceMaxS = 5940;
const int repsMax = 200;

const Map<String, List<String>> _fields = {
  'warmup': ['distance_m', 'duration_s', 'pace'],
  'repeats': [
    'count',
    'distance_m',
    'duration_s',
    'pace_sec_per_km',
    'recovery_distance_m',
    'recovery_duration_s',
    'recovery_pace',
  ],
  'steady': ['distance_m', 'duration_s', 'pace_sec_per_km'],
  'cooldown': ['distance_m', 'duration_s', 'pace'],
};
const List<String> _recoveryPaces = ['easy', 'jog', 'walk'];

// An older spelling of a repeats block, `{count, rep: {…}, recovery: {…}}`,
// that the phone's runner has always read and no writer produces. Read as the
// flat form every screen shows; refused on a new write.
Map<Object?, Object?> _flatRepeats(Map<Object?, Object?> structure) {
  final r = structure['repeats'];
  if (r is! Map || r['rep'] is! Map) return structure;
  final rep = r['rep'] as Map;
  final rest = r['recovery'] is Map ? r['recovery'] as Map : const {};
  final flat = <Object?, Object?>{
    'count': r['count'],
    'distance_m': rep['distance_m'],
    'duration_s': rep['duration_s'],
    'pace_sec_per_km': rep['pace_sec_per_km'],
    'recovery_distance_m': rest['distance_m'],
    'recovery_duration_s': rest['duration_s'],
    'recovery_pace': rest['pace'],
  }..removeWhere((_, v) => v == null);
  return {...structure, 'repeats': flat};
}

String? _unknownKey(Map<Object?, Object?> bag, Iterable<String> known) {
  final extra = [
    for (final k in bag.keys)
      if (!known.contains(k)) '$k',
  ]..sort();
  return extra.isEmpty ? null : extra.first;
}

String? _numberError(
    Map<Object?, Object?> bag, String part, String key, int min, int max,
    {bool whole = false}) {
  final v = bag[key];
  if (v == null) return null;
  if (v is num &&
      v >= min &&
      v <= max &&
      (!whole || v == v.truncateToDouble())) {
    return null;
  }
  return '$part.$key must be a ${whole ? 'whole ' : ''}number from $min to $max';
}

String? _partError(String part, Object? v, bool stored) {
  if (v is! Map) return '$part must be an object';
  if (!stored) {
    final extra = _unknownKey(v, _fields[part]!);
    if (extra != null) return '$part has an unknown field "$extra"';
  }
  final own = _numberError(v, part, 'distance_m', 1, stepDistanceMaxM) ??
      _numberError(v, part, 'duration_s', 1, stepDurationMaxS, whole: true);
  if (own != null) return own;
  if (part == 'repeats') {
    if (v['count'] == null) return 'repeats needs a count';
    final reps = _numberError(v, part, 'count', 1, repsMax, whole: true) ??
        _numberError(v, part, 'recovery_distance_m', 0, stepDistanceMaxM) ??
        _numberError(v, part, 'recovery_duration_s', 0, stepDurationMaxS,
            whole: true);
    if (reps != null) return reps;
    final word = v['recovery_pace'];
    if (word != null &&
        !(word is String && (stored || _recoveryPaces.contains(word)))) {
      return 'repeats.recovery_pace must be one of easy, jog, walk';
    }
  }
  if (part == 'repeats' || part == 'steady') {
    final pace =
        _numberError(v, part, 'pace_sec_per_km', stepPaceMinS, stepPaceMaxS);
    if (pace != null) return pace;
  } else {
    final word = v['pace'];
    if (word != null && !(word is String && (stored || word == 'easy'))) {
      return '$part.pace must be easy';
    }
  }
  if (v['distance_m'] == null && v['duration_s'] == null) {
    return '$part needs a distance or a duration';
  }
  return null;
}

/// Null when [structure] is a set of steps every client can run, else a plain
/// reason. [stored] reads a row already in the table: a word or a field this
/// version doesn't know is left for the screen to show as unknown, while
/// anything that can't be run is still refused.
String? workoutStructureError(Object? structure, {bool stored = false}) {
  if (structure == null) return null;
  if (structure is! Map) return 'workout steps must be an object';
  if (!stored) {
    final extra = _unknownKey(structure, _fields.keys);
    if (extra != null) return 'workout steps have an unknown part "$extra"';
  }
  final steps = stored ? _flatRepeats(structure) : structure;
  if (_fields.keys.every((p) => steps[p] == null)) {
    return 'workout steps are empty';
  }
  for (final part in _fields.keys) {
    if (steps[part] == null) continue;
    final error = _partError(part, steps[part], stored);
    if (error != null) return error;
  }
  return null;
}

Map<String, dynamic>? _part(Object? v) =>
    v is Map ? {for (final e in v.entries) '${e.key}': e.value} : null;

/// The stored steps when they can be run, else null, so the screen falls
/// back to the workout's plain targets.
WorkoutStructure? readWorkoutStructure(Object? structure) {
  if (structure is WorkoutStructure) return structure;
  if (structure is! Map ||
      workoutStructureError(structure, stored: true) != null) {
    return null;
  }
  final steps = _flatRepeats(structure);
  return WorkoutStructure(
    warmup: _part(steps['warmup']),
    repeats: _part(steps['repeats']),
    steady: _part(steps['steady']),
    cooldown: _part(steps['cooldown']),
  );
}

/// A pace word of a stored step that no client can turn into a pace, or null.
String? unknownPaceWord(Object? word) =>
    word is String && !_recoveryPaces.contains(word) ? word : null;

/// Kinds a new workout is given steps for. An easy, long or recovery run may
/// still carry steps of its own (strides, a marathon-pace finish), so this
/// decides what a form offers, never whether stored steps are kept.
bool kindTakesSteps(String kind) =>
    !const ['easy', 'long', 'recovery', 'rest'].contains(kind);

/// One side of a target edit. [paceSecPerKm] is the workout's own pace.
typedef TargetEdit = ({String kind, double? distanceM, int? paceSecPerKm});

WorkoutStructure? _withDistance(WorkoutStructure s, double distanceM) {
  final steady = s.steady;
  if (s.repeats != null || steady == null || steady['distance_m'] == null) {
    return null;
  }
  num rest = distanceM;
  for (final end in [s.warmup, s.cooldown]) {
    if (end == null) continue;
    final d = end['distance_m'];
    if (d is! num) return null;
    rest -= d;
  }
  if (rest < 1 || rest > stepDistanceMaxM) return null;
  return WorkoutStructure(
    warmup: s.warmup,
    cooldown: s.cooldown,
    steady: {...steady, 'distance_m': rest},
  );
}

bool _holdsOwnPace(WorkoutStructure s) =>
    s.repeats?['pace_sec_per_km'] != null ||
    s.steady?['pace_sec_per_km'] != null;

// On a kind that takes steps the main part (the reps, else the steady part)
// IS the workout's pace, so it moves with it: the recorder prefers a step's
// own pace to the workout's, and one left behind would coach the old pace.
// On an easy, long or recovery run the steps are extras with their own
// effort (strides, a marathon-pace finish): kept when they hold no pace of
// their own, cleared when they do, since nothing says what that pace becomes.
WorkoutStructure? _withPace(WorkoutStructure s, String kind, int? pace) {
  if (!kindTakesSteps(kind)) return _holdsOwnPace(s) ? null : s;
  if (s.repeats != null && s.steady != null) return null;
  if (pace != null && (pace < stepPaceMinS || pace > stepPaceMaxS)) {
    return null;
  }
  final main = s.repeats ?? s.steady;
  if (main == null) return s;
  final part = {...main}..remove('pace_sec_per_km');
  if (pace != null) part['pace_sec_per_km'] = pace;
  return WorkoutStructure(
    warmup: s.warmup,
    cooldown: s.cooldown,
    repeats: s.repeats == null ? null : part,
    steady: s.repeats == null ? part : null,
  );
}

/// What a workout's steps become when its kind, distance or pace is changed
/// on a form that doesn't show the steps. A rest day and a new kind clear
/// them. A new distance is taken up by the steady part when the steps are
/// measured by distance and hold no reps, and by the easy running of an easy,
/// long or recovery run ([resizedEasyRun]). A new or cleared pace moves the main
/// part's pace on a kind that takes steps; on an easy, long or recovery run it
/// keeps steps with no pace of their own and clears the rest. Steps a change
/// would contradict are cleared. An emptied
/// distance contradicts nothing.
WorkoutStructure? structureAfterTargetEdit(
  Object? structure, {
  required TargetEdit from,
  required TargetEdit to,
}) {
  var s = readWorkoutStructure(structure);
  if (s == null || to.kind == 'rest' || to.kind != from.kind) return null;
  final target = to.distanceM;
  if (target != null && target != from.distanceM) {
    s = kindTakesSteps(to.kind)
        ? _withDistance(s, target)
        : resizedEasyRun(
            s.toJson(),
            fullM: from.distanceM,
            newM: target,
            paceSecPerKm: from.paceSecPerKm,
          );
    if (s == null) return null;
  }
  if (to.paceSecPerKm != from.paceSecPerKm) s = _withPace(s, to.kind, to.paceSecPerKm);
  return s;
}

// Stored steps in a form the table takes, so a copy keeps what a runner sees:
// the older spelling flattened, and the parts and fields no client reads left
// out. Null when what is left still can't be saved.
WorkoutStructure? _savableSteps(Object? structure) {
  if (structure is! Map) return null;
  if (workoutStructureError(structure) == null) {
    return readWorkoutStructure(structure);
  }
  final flat = _flatRepeats(structure);
  final steps = <Object?, Object?>{};
  for (final MapEntry(key: part, value: fields) in _fields.entries) {
    final v = flat[part];
    if (v == null) continue;
    steps[part] = v is Map
        ? {
            for (final k in fields)
              if (v[k] != null) k: v[k],
          }
        : v;
  }
  return workoutStructureError(steps) == null
      ? readWorkoutStructure(steps)
      : null;
}

/// What a day runs of a longer key session: [shorterSession].
typedef ShorterSession = ({double distanceM, WorkoutStructure? structure});

int _hundredths(Object? metres) =>
    metres is num ? (metres * 100).round() : 0;

/// A key session of [fullM] metres run on a day that holds [roomM]: what the
/// day runs, or null when too little of the session fits to be worth its
/// pace. A day long enough takes it whole. On a shorter day the warm-up, the
/// cool-down, every pace and each repeat with its recovery stay as they are;
/// a session of repeats loses repeats and a steady one loses steady distance,
/// never below half of either, nor below two repeats. A session with no
/// distance, or with a part the rule keeps that has none, can't be measured
/// against the day, and one whose steps can't be saved fits no day: its pace
/// would arrive without them. The database decides with the same rule
/// (`private.shorter_session`).
ShorterSession? shorterSession(
    Object? structure, double? fullM, double roomM) {
  final full = _hundredths(fullM);
  final room = _hundredths(roomM);
  if (full <= 0 || room <= 0) return null;
  if (structure == null) {
    return (distanceM: math.min(full, room) / 100, structure: null);
  }
  final s = _savableSteps(structure);
  if (s == null) return null;
  if (room >= full) return (distanceM: full / 100, structure: s);

  final repeats = s.repeats;
  final steady = s.steady;
  var ends = 0;
  for (final part in [s.warmup, s.cooldown, if (repeats != null) steady]) {
    if (part == null) continue;
    if (part['distance_m'] == null) return null;
    ends += _hundredths(part['distance_m']);
  }
  if (room <= ends) return null;

  if (repeats != null) {
    final count = (repeats['count'] as num).toInt();
    final body = math.max(
        full - ends,
        count *
            (_hundredths(repeats['distance_m']) +
                _hundredths(repeats['recovery_distance_m'])));
    final fits = (room - ends) * count ~/ body;
    if (fits < 2 || fits * 2 < count) return null;
    return (
      distanceM: (ends + body * fits ~/ count) / 100,
      structure: WorkoutStructure(
        warmup: s.warmup,
        repeats: {...repeats, 'count': fits},
        steady: steady,
        cooldown: s.cooldown,
      ),
    );
  }
  if (steady == null || steady['distance_m'] == null) return null;
  final whole = _hundredths(steady['distance_m']);
  final fits = math.min(room - math.max(full - whole, ends), whole);
  if (fits < 100 || fits * 2 < whole) return null;
  return (
    distanceM: (ends + fits) / 100,
    structure: WorkoutStructure(
      warmup: s.warmup,
      steady: {...steady, 'distance_m': fits / 100},
      cooldown: s.cooldown,
    ),
  );
}

/// The share of a run its faster part may always take, one part in this many:
/// the 80/20 guideline `intensity.dart` scores against.
const int extraShareParts = 5;

/// The pace a timed repeat with no pace of its own is sized at, and the pace
/// every timed recovery is.
const int timedRepPaceS = 240;
const int timedRecoveryPaceS = 360;

/// Past this the sums below could leave the whole numbers web's doubles hold.
const int resizeMaxM = 500000;

int _timedHundredths(Object? seconds, num pace) =>
    seconds is num ? (seconds * 100000 / pace).round() : 0;

Map<String, dynamic> _resizedPart(Map<String, dynamic> part, int size) =>
    size == _hundredths(part['distance_m'])
        ? part
        : ({...part, 'distance_m': size / 100}..remove('duration_s'));

// The pace of a steady part that is the run's faster extra, or null when the
// part is easy running: no pace, one no faster than the run's own, or a part
// that alone covers the run's known distance and so is the run.
num? _finishPace(WorkoutStructure s, double? fullM, int? paceSecPerKm) {
  final pace = s.steady?['pace_sec_per_km'] as num?;
  if (pace == null || (paceSecPerKm != null && pace >= paceSecPerKm)) {
    return null;
  }
  final full = _hundredths(fullM);
  final alone = s.warmup == null && s.repeats == null && s.cooldown == null;
  return alone && full > 0 && _hundredths(s.steady?['distance_m']) >= full
      ? null
      : pace;
}

/// The steps of an easy, long or recovery run of [fullM] metres once it is
/// [newM] metres, or null when it is run with no steps. The extra (repeats, or
/// a steady part faster than the run's own [paceSecPerKm]) is kept and the
/// easy running takes the change: the warm-up, the cool-down, a steady part at
/// the run's own pace, and whatever distance the steps leave unsaid. The
/// longest of those takes all of it, or each in proportion when it would stop
/// being the longest. The extra may fill a fifth of the new distance, or the
/// share it had if that was more; past that it loses whole repeats, steady
/// distance by 100 m or steady time by the minute, and goes when fewer than
/// two repeats, or nothing, would be left. Steps that measure more than the run
/// count as its distance, so what is left never does. Steps with a timed easy part, or
/// with no easy running, can't be resized. The database decides with the same
/// rule (`private.resized_easy_run`).
WorkoutStructure? resizedEasyRun(
  Object? structure, {
  required double? fullM,
  required double newM,
  required int? paceSecPerKm,
}) {
  final s = _savableSteps(structure);
  final size = _hundredths(newM);
  if (s == null || size <= 0) return null;
  final WorkoutStructure(:warmup, :repeats, :steady, :cooldown) = s;

  var timed = false;
  var unit = 0;
  var count = 0;
  if (repeats != null) {
    count = (repeats['count'] as num).toInt();
    final timedRep = repeats['distance_m'] == null;
    final timedRest = ((repeats['recovery_distance_m'] as num?) ?? 0) <= 0 &&
        ((repeats['recovery_duration_s'] as num?) ?? 0) > 0;
    timed = timedRep || timedRest;
    unit = (timedRep
            ? _timedHundredths(repeats['duration_s'],
                (repeats['pace_sec_per_km'] as num?) ?? timedRepPaceS)
            : _hundredths(repeats['distance_m'])) +
        (timedRest
            ? _timedHundredths(
                repeats['recovery_duration_s'], timedRecoveryPaceS)
            : _hundredths(repeats['recovery_distance_m']));
  }

  final finishPace = _finishPace(s, fullM, paceSecPerKm);
  var finish = 0;
  if (finishPace != null) {
    if (steady!['distance_m'] == null) timed = true;
    finish = steady['distance_m'] != null
        ? _hundredths(steady['distance_m'])
        : _timedHundredths(steady['duration_s'], finishPace);
  }

  final easyParts = [warmup, if (finishPace == null) steady else null, cooldown];
  if (easyParts.any((p) => p != null && p['distance_m'] == null)) return null;
  final easy = [for (final p in easyParts) _hundredths(p?['distance_m'])];
  final extra = count * unit + finish;
  final said = easy[0] + easy[1] + easy[2];
  if (fullM == null && timed) return null;
  final full = math.max(_hundredths(fullM), said + extra);
  if (math.max(full, size) > resizeMaxM * 100) return null;
  easy.add(math.max(full - said - extra, 0));
  final easyTotal = said + easy[3];
  if (easyTotal == 0) return null;

  var fits = count;
  var keptFinish = finish;
  var finishSeconds = ((steady?['duration_s'] as num?) ?? 0).toInt();
  final room = math.max(extra * size ~/ full, size ~/ extraShareParts);
  if (extra > room) {
    fits = count * room ~/ extra;
    if (fits < 2) fits = 0;
    if (finishPace != null && steady!['distance_m'] != null) {
      keptFinish = finish * room ~/ extra ~/ 10000 * 10000;
    } else if (finishPace != null) {
      finishSeconds = finishSeconds * room ~/ extra ~/ 60 * 60;
      keptFinish = _timedHundredths(finishSeconds, finishPace);
    }
    if (fits == 0 && keptFinish == 0) return null;
  }

  final easyNow = easyTotal + size - full + extra - fits * unit - keptFinish;
  if (easyNow <= 0) return null;
  var longest = 0;
  for (var i = 1; i < easy.length; i++) {
    if (easy[i] > easy[longest]) longest = i;
  }
  final parts = [...easy]..[longest] = 0;
  var rest = easyNow - parts.reduce((a, b) => a + b);
  if (rest < parts.reduce(math.max)) {
    for (var i = 0; i < parts.length; i++) {
      parts[i] = parts[i] * easyNow ~/ easyTotal;
    }
    rest = easyNow - parts.reduce((a, b) => a + b);
  }
  parts[longest] = rest;
  for (var i = 0; i < easyParts.length; i++) {
    if (easyParts[i] != null && parts[i] < 100) return null;
  }

  return WorkoutStructure(
    warmup: warmup == null ? null : _resizedPart(warmup, parts[0]),
    repeats: repeats == null || fits == 0 ? null : {...repeats, 'count': fits},
    steady: steady == null
        ? null
        : finishPace == null
            ? _resizedPart(steady, parts[1])
            : keptFinish == 0
                ? null
                : steady['distance_m'] != null
                    ? _resizedPart(steady, keptFinish)
                    : {...steady, 'duration_s': finishSeconds},
    cooldown: cooldown == null ? null : _resizedPart(cooldown, parts[2]),
  );
}

/// Whether a target edit leaves an easy, long or recovery run with less of its
/// extra: fewer repeats, or a shorter faster part. Steps it clears are not a
/// cut; the form says that on its own.
bool targetEditCutsExtra(
  Object? structure, {
  required TargetEdit from,
  required TargetEdit to,
}) {
  final was = readWorkoutStructure(structure);
  final now = structureAfterTargetEdit(structure, from: from, to: to);
  if (was == null || now == null || kindTakesSteps(from.kind)) return false;
  num count(WorkoutStructure s) => (s.repeats?['count'] as num?) ?? 0;
  if (count(now) < count(was)) return true;
  if (_finishPace(was, from.distanceM, from.paceSecPerKm) == null) return false;
  num length(WorkoutStructure s) =>
      (s.steady?['distance_m'] ?? s.steady?['duration_s'] ?? 0) as num;
  return length(now) < length(was);
}
