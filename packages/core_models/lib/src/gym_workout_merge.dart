import 'exercise_key.dart';
import 'metadata_keys.dart';

/// One workout edited on two devices (decisions § 3420). Twin of web's
/// `gym/gym_workout_merge.ts`.
///
/// Each side is compared with [base], the version both started from. What one
/// side alone changed is taken; a set both changed differently is kept twice
/// and [GymMerge.keptBoth] says so. No set either side holds is dropped unless
/// the runner deleted it and the other side left it alone.

/// The `gym_workouts` columns an edit can change.
const List<String> kGymWorkoutFields = [
  'title',
  'duration_s',
  'notes',
  'is_public',
];

/// A workout as one side has it: the columns above, its metadata, and its sets
/// in `gym_sets` column names. [version] is the server's `last_modified_at` in
/// the string it was sent as, null for a copy the server never had.
class GymWorkoutCopy {
  const GymWorkoutCopy({
    required this.row,
    required this.sets,
    this.version,
  });

  final Map<String, dynamic> row;
  final List<Map<String, dynamic>> sets;
  final String? version;

  Map<String, dynamic> get metadata => switch (row['metadata']) {
        final Map m => Map<String, dynamic>.from(m),
        _ => const {},
      };

  Map<String, dynamic> toJson() => {
        'row': {
          for (final f in [...kGymWorkoutFields, 'metadata'])
            if (row[f] != null) f: row[f],
        },
        'sets': sets,
        'version': ?version,
      };

  static GymWorkoutCopy? fromJson(Object? json) {
    if (json is! Map || json['row'] is! Map || json['sets'] is! List) {
      return null;
    }
    final version = json['version'];
    return GymWorkoutCopy(
      row: Map<String, dynamic>.from(json['row'] as Map),
      sets: [
        for (final s in json['sets'] as List)
          if (s is Map) Map<String, dynamic>.from(s),
      ],
      version: version is String ? version : null,
    );
  }
}

typedef GymMerge = ({GymWorkoutCopy copy, bool keptBoth});

/// Whether a metadata bag is an unfinished guided session's.
bool isOpenGymSession(Object? metadata) =>
    metadata is Map && metadata[MetadataKeys.gymSessionDraft] is Map;

const List<String> _effort = ['reps', 'weight_kg', 'duration_s'];

/// Columns round what the phone sends: `weight_kg` to 0.01, `rpe` to 0.1.
bool _sameValue(String field, Object? a, Object? b) {
  if (field == 'set_type') return (a ?? 'working') == (b ?? 'working');
  if (a is num && b is num) {
    final slack = switch (field) { 'weight_kg' => 0.006, 'rpe' => 0.06, _ => 0 };
    return (a - b).abs() <= slack;
  }
  return a == b;
}

bool _sameEffort(Map<String, dynamic> a, Map<String, dynamic> b) =>
    _effort.every((f) => _sameValue(f, a[f], b[f]));

String _key(Map<String, dynamic> s) {
  final name = s['exercise_name'];
  return normaliseExerciseName(name is String ? name : '');
}

bool sameGymSet(Map<String, dynamic> a, Map<String, dynamic> b) =>
    _key(a) == _key(b) &&
    _sameEffort(a, b) &&
    _sameValue('rpe', a['rpe'], b['rpe']) &&
    _sameValue('set_type', a['set_type'], b['set_type']);

bool sameGymSets(List<Map<String, dynamic>> a, List<Map<String, dynamic>> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!sameGymSet(a[i], b[i])) return false;
  }
  return true;
}

bool sameGymValue(Object? a, Object? b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((k) => b.containsKey(k) && sameGymValue(a[k], b[k]));
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!sameGymValue(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

/// The columns [to] changes of [from], as an update of the row.
Map<String, dynamic> gymWorkoutPatch(GymWorkoutCopy from, GymWorkoutCopy to) => {
      for (final f in kGymWorkoutFields)
        if (!sameGymValue(from.row[f], to.row[f])) f: to.row[f],
      if (!sameGymValue(from.metadata, to.metadata)) 'metadata': to.metadata,
    };

/// Where each set of [base] is in [other] (null once deleted), and what [other]
/// added before each of them; the last entry of `added` follows them all. The
/// fewest changes that explain [other], where a set whose numbers changed is
/// one change and a set of another exercise is never the same set.
({List<Map<String, dynamic>?> at, List<List<Map<String, dynamic>>> added}) _align(
  List<Map<String, dynamic>> base,
  List<Map<String, dynamic>> other,
) {
  final n = base.length, m = other.length;
  final baseKeys = [for (final s in base) _key(s)];
  final otherKeys = [for (final s in other) _key(s)];
  int change(int i, int j) => baseKeys[i] != otherKeys[j]
      ? 3
      : sameGymSet(base[i], other[j])
          ? 0
          : 1;
  final cost = [for (var i = 0; i <= n; i++) List<int>.filled(m + 1, 0)];
  for (var i = n; i >= 0; i--) {
    for (var j = m; j >= 0; j--) {
      if (i == n) {
        cost[i][j] = m - j;
      } else if (j == m) {
        cost[i][j] = n - i;
      } else {
        final kept = change(i, j) + cost[i + 1][j + 1];
        final deleted = 1 + cost[i + 1][j];
        final added = 1 + cost[i][j + 1];
        var least = kept;
        if (deleted < least) least = deleted;
        if (added < least) least = added;
        cost[i][j] = least;
      }
    }
  }
  final at = <Map<String, dynamic>?>[];
  final added = [for (var i = 0; i <= n; i++) <Map<String, dynamic>>[]];
  var i = 0, j = 0;
  while (i < n || j < m) {
    if (i < n && j < m && cost[i][j] == change(i, j) + cost[i + 1][j + 1]) {
      at.add(other[j++]);
      i++;
    } else if (i < n && cost[i][j] == 1 + cost[i + 1][j]) {
      at.add(null);
      i++;
    } else {
      added[i].add(other[j++]);
    }
  }
  return (at: at, added: added);
}

/// [local]'s and [server]'s sets as one list, each against [base].
({List<Map<String, dynamic>> sets, bool keptBoth}) mergeGymSets({
  required List<Map<String, dynamic>> base,
  required List<Map<String, dynamic>> local,
  required List<Map<String, dynamic>> server,
}) {
  final mine = _align(base, local);
  final theirs = _align(base, server);
  final out = <Map<String, dynamic>>[];
  var keptBoth = false;

  // A set both sides added alike is one set: this device's save landed with
  // its answer lost, or one set was logged on two screens.
  void addNew(int gap) {
    final start = out.length;
    final unmatched = [...theirs.added[gap]];
    if (unmatched.isEmpty) return out.addAll(mine.added[gap]);
    out.addAll(unmatched);
    for (final s in mine.added[gap]) {
      final twin = unmatched.indexWhere((t) => sameGymSet(t, s));
      if (twin >= 0) {
        unmatched.removeAt(twin);
        continue;
      }
      final key = _key(s);
      var after = out.lastIndexWhere((o) => _key(o) == key);
      if (after < 0 || after < start - 1) after = out.length - 1;
      out.insert(after + 1, s);
    }
  }

  for (var i = 0; i < base.length; i++) {
    addNew(i);
    final was = base[i], here = mine.at[i], there = theirs.at[i];
    if (here == null && there == null) continue;
    if (here == null || there == null) {
      final left = (here ?? there)!;
      if (sameGymSet(was, left)) continue;
      out.add(left);
      keptBoth = true;
      continue;
    }
    if (sameGymSet(was, here)) {
      out.add(there);
    } else if (sameGymSet(was, there)) {
      out.add(here);
    } else if (sameGymSet(here, there)) {
      out.add(there);
    } else {
      final one = _mergeSet(was, here, there);
      if (one != null) {
        out.add(one);
      } else {
        out
          ..add(there)
          ..add(here);
        keptBoth = true;
      }
    }
  }
  addNew(base.length);
  return (sets: out, keptBoth: keptBoth);
}

/// Both sides' changes to one set, or null when they touch the same thing.
/// Reps, weight and time are one thing: half of each side's would be a set
/// nobody did.
Map<String, dynamic>? _mergeSet(
  Map<String, dynamic> was,
  Map<String, dynamic> here,
  Map<String, dynamic> there,
) {
  final out = {...there};
  for (final group in const [_effort, ['rpe'], ['set_type']]) {
    bool same(Map<String, dynamic> a, Map<String, dynamic> b) =>
        group.every((f) => _sameValue(f, a[f], b[f]));
    if (same(was, here)) continue;
    if (!same(was, there) && !same(here, there)) return null;
    for (final f in group) {
      out[f] = here[f];
    }
  }
  return out;
}

/// [local]'s edit laid over [server]'s version. A column or metadata key both
/// changed takes this side's, the later to arrive, as a run edit does
/// (decisions § 2147). A session finished on either side stays finished.
///
/// With no [base] the edit predates its being recorded, so nothing says which
/// side deleted what: every set of both is kept.
GymMerge mergeGymWorkout({
  required GymWorkoutCopy? base,
  required GymWorkoutCopy local,
  required GymWorkoutCopy server,
}) {
  // No editor saves an empty workout, so this is a save of an older app caught
  // between clearing the sets and writing them.
  final torn = server.sets.isEmpty && (base?.sets.isNotEmpty ?? false);
  final merged = mergeGymSets(
    base: base?.sets ?? const [],
    local: local.sets,
    server: torn ? base!.sets : server.sets,
  );
  final from = base ?? server;
  final row = {
    for (final f in kGymWorkoutFields)
      f: sameGymValue(from.row[f], local.row[f]) ? server.row[f] : local.row[f],
  };
  final was = from.metadata, here = local.metadata, there = server.metadata;
  Map<String, dynamic> bag;
  if (isOpenGymSession(here) && !isOpenGymSession(there)) {
    bag = there;
    row['duration_s'] = server.row['duration_s'];
  } else if (isOpenGymSession(was) &&
      !isOpenGymSession(here) &&
      !isOpenGymSession(there)) {
    // Finished on both: the first to land keeps its verdict and its length.
    bag = there;
    row['duration_s'] = server.row['duration_s'];
  } else {
    bag = {...there};
    for (final k in {...was.keys, ...here.keys}) {
      if (was.containsKey(k) == here.containsKey(k) &&
          sameGymValue(was[k], here[k])) {
        continue;
      }
      if (here.containsKey(k)) {
        bag[k] = here[k];
      } else if (base != null) {
        bag.remove(k);
      }
    }
  }
  return (
    copy: GymWorkoutCopy(
      row: {...row, 'metadata': bag},
      sets: merged.sets,
      version: server.version,
    ),
    keptBoth: base == null
        ? merged.sets.length > server.sets.length &&
            merged.sets.length > local.sets.length
        : merged.keptBoth,
  );
}
