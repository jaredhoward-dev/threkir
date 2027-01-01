import 'exercise_key.dart';
import 'iso_parse.dart';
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
/// the string it was sent as, null for a copy the server never had. [saveId]
/// is the id a save of it carried (decisions § 3533).
class GymWorkoutCopy {
  const GymWorkoutCopy({
    required this.row,
    required this.sets,
    this.version,
    this.saveId,
  });

  final Map<String, dynamic> row;
  final List<Map<String, dynamic>> sets;
  final String? version;
  final String? saveId;

  GymWorkoutCopy sentAs(String? saveId) => GymWorkoutCopy(
        row: row,
        sets: sets,
        version: version,
        saveId: saveId,
      );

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
        'save_id': ?saveId,
      };

  static GymWorkoutCopy? fromJson(Object? json) {
    if (json is! Map || json['row'] is! Map || json['sets'] is! List) {
      return null;
    }
    final version = json['version'], saveId = json['save_id'];
    return GymWorkoutCopy(
      row: Map<String, dynamic>.from(json['row'] as Map),
      sets: [
        for (final s in json['sets'] as List)
          if (s is Map) Map<String, dynamic>.from(s),
      ],
      version: version is String ? version : null,
      saveId: saveId is String ? saveId : null,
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

/// The same set as far as the runner logged it; [identicalGymSets] also tells
/// two spellings of its name apart.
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

/// Written alike too: the name's spelling and the exercise it is bound to.
bool _sameSpelling(Map<String, dynamic> a, Map<String, dynamic> b) =>
    a['exercise_name']?.trim() == b['exercise_name']?.trim() &&
    a['exercise_id'] == b['exercise_id'];

/// Whether there is nothing to save between two set lists.
bool identicalGymSets(
    List<Map<String, dynamic>> a, List<Map<String, dynamic>> b) {
  if (!sameGymSets(a, b)) return false;
  for (var i = 0; i < a.length; i++) {
    if (!_sameSpelling(a[i], b[i])) return false;
  }
  return true;
}

bool identicalGymWorkout(GymWorkoutCopy a, GymWorkoutCopy b) =>
    identicalGymSets(a.sets, b.sets) && gymWorkoutPatch(a, b).isEmpty;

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

/// A set deleted or added; one changed costs a hair more, to settle ties.
const int _move = 1000;

/// Where each set of [base] is in [other] (null once deleted), and what [other]
/// added before each of them; the last entry of `added` follows them all. The
/// fewest changes that explain [other], where a set whose numbers changed is
/// one change and a set of another exercise is never the same set. Between
/// equally few, the one that leaves more sets as they were.
({List<Map<String, dynamic>?> at, List<List<Map<String, dynamic>>> added}) _align(
  List<Map<String, dynamic>> base,
  List<Map<String, dynamic>> other,
) {
  final n = base.length, m = other.length;
  final baseKeys = [for (final s in base) _key(s)];
  final otherKeys = [for (final s in other) _key(s)];
  int change(int i, int j) => baseKeys[i] != otherKeys[j]
      ? 3 * _move
      : sameGymSet(base[i], other[j])
          ? 0
          : _move + 1;
  final cost = [for (var i = 0; i <= n; i++) List<int>.filled(m + 1, 0)];
  for (var i = n; i >= 0; i--) {
    for (var j = m; j >= 0; j--) {
      if (i == n) {
        cost[i][j] = (m - j) * _move;
      } else if (j == m) {
        cost[i][j] = (n - i) * _move;
      } else {
        final kept = change(i, j) + cost[i + 1][j + 1];
        final deleted = _move + cost[i + 1][j];
        final added = _move + cost[i][j + 1];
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
    } else if (i < n && cost[i][j] == _move + cost[i + 1][j]) {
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
  int like(List<List<Map<String, dynamic>>> gaps, Map<String, dynamic> s) =>
      gaps.expand((gap) => gap).where((x) => sameGymSet(x, s)).length;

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

  // Of equal sets in a row, nothing says which one was deleted: it may be the
  // one the other side changed, so for each of those one deleted set stays.
  var changedHere = 0, changedThere = 0;
  for (var i = 0; i < base.length; i++) {
    addNew(i);
    final was = base[i], here = mine.at[i], there = theirs.at[i];
    if (i == 0 || !sameGymSet(base[i - 1], was)) {
      changedHere = changedThere = 0;
      for (var j = i; j < base.length && sameGymSet(base[j], was); j++) {
        final a = mine.at[j], b = theirs.at[j];
        if (a == null || b == null) continue;
        if (!sameGymSet(was, a)) changedHere++;
        if (!sameGymSet(was, b)) changedThere++;
      }
    }
    if (here == null && there == null) {
      // One like it was logged there since, or it was only moved there: either
      // may be the one the runner took away here, and it stays.
      keptBoth |= like(theirs.added, was) > like(mine.added, was);
      continue;
    }
    if (here == null || there == null) {
      final left = (here ?? there)!;
      if (sameGymSet(was, left) &&
          (here != null ? changedHere-- : changedThere--) <= 0) {
        continue;
      }
      out.add(left);
      keptBoth = true;
      continue;
    }
    if (sameGymSet(was, here)) {
      out.add(_spelled(was, here, there, there));
    } else if (sameGymSet(was, there)) {
      out.add(_spelled(was, here, there, here));
    } else if (sameGymSet(here, there)) {
      out.add(_spelled(was, here, there, there));
    } else {
      final one = _mergeSet(was, here, there);
      if (one != null) {
        out.add(_spelled(was, here, there, one));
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

/// [out] with the name and exercise of the side that changed them.
Map<String, dynamic> _spelled(
  Map<String, dynamic> was,
  Map<String, dynamic> here,
  Map<String, dynamic> there,
  Map<String, dynamic> out,
) {
  final name =
      was['exercise_name']?.trim() == here['exercise_name']?.trim() ? there : here;
  final bound = was['exercise_id'] == here['exercise_id'] ? there : here;
  return {
    ...out,
    'exercise_name': name['exercise_name'],
    'exercise_id': bound['exercise_id'],
  };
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

const String _gap = '\n\n';

/// [text] with [now] in place of [was], where that is one of its paragraphs or
/// several in a row.
String? _noteWith(String text, String was, String now) {
  final at = '$_gap$text$_gap'.indexOf('$_gap$was$_gap');
  return at < 0
      ? null
      : (text.substring(0, at) + now + text.substring(at + was.length)).trim();
}

/// Two rewritings of one note, the account's text first when both have to stay.
({String notes, bool keptBoth}) _mergeNotes(
    String was, String here, String there) {
  final one = was.isEmpty
      ? null
      : _noteWith(there, was, here) ?? _noteWith(here, was, there);
  if (one != null) return (notes: one, keptBoth: false);
  if (here.isEmpty ||
      (there.isNotEmpty && _noteWith(there, here, '') != null)) {
    return (notes: there, keptBoth: true);
  }
  if (there.isEmpty || _noteWith(here, there, '') != null) {
    return (notes: here, keptBoth: true);
  }
  return (notes: '$there$_gap$here', keptBoth: true);
}

/// [local]'s edit laid over [server]'s version. A column or metadata key both
/// changed takes this side's, the later to arrive, as a run edit does
/// (decisions § 2147), but notes written on both are both kept, and
/// [GymMerge.keptBoth] says so of a title, a note or a length changed on both
/// (decisions § 3533). A session finished on either side stays finished.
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
  bool clash(String f) {
    final a = local.row[f], b = server.row[f];
    if (sameGymValue(a, b)) return false;
    return base == null
        ? a != null && b != null
        : !sameGymValue(base.row[f], a) && !sameGymValue(base.row[f], b);
  }

  var said = false;
  if (clash('title')) {
    row['title'] = local.row['title'] ?? server.row['title'];
    said = true;
  }
  if (clash('notes')) {
    String text(GymWorkoutCopy? c) => c?.row['notes'] as String? ?? '';
    final both = _mergeNotes(text(base), text(local), text(server));
    row['notes'] = both.notes.isEmpty ? null : both.notes;
    said |= both.keptBoth;
  }
  final was = from.metadata, here = local.metadata, there = server.metadata;
  if (clash('duration_s') &&
      !isOpenGymSession(was) &&
      !isOpenGymSession(here) &&
      !isOpenGymSession(there)) {
    row['duration_s'] = local.row['duration_s'] ?? server.row['duration_s'];
    said = true;
  }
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
    if (!isOpenGymSession(here) || !isOpenGymSession(there)) {
      bag.remove(MetadataKeys.gymSessionDraft);
    }
  }
  return (
    copy: GymWorkoutCopy(
      row: {...row, 'metadata': bag},
      sets: merged.sets,
      version: server.version,
    ),
    keptBoth: said ||
        (base == null
            ? merged.sets.length > server.sets.length &&
                merged.sets.length > local.sets.length
            : merged.keptBoth),
  );
}

/// Whether [next] drops or changes a set of [base], rather than only adding.
bool takesFromGymSets(
    List<Map<String, dynamic>> base, List<Map<String, dynamic>> next) {
  final at = _align(base, next).at;
  for (var i = 0; i < base.length; i++) {
    final s = at[i];
    if (s == null || !sameGymSet(base[i], s)) return true;
  }
  return false;
}

/// What an edit made on [from] is an edit of, now that the account holds
/// [held]: saves of it were [sent] (oldest first) and no answer came, so any
/// one of them may be stored, with another device's changes on top.
///
/// [landed] is what the account says of them, by [GymWorkoutCopy.saveId]
/// (decisions § 3533): the one it names is stored, and one it does not name is
/// not. Null from a database that does not note them; then, and for a save an
/// older app sent without an id, the sets have to tell.
///
/// A set a save added counts as stored only when [held] shows it, so one that
/// never arrived is not taken for one deleted elsewhere. A set a save took away
/// counts as gone even when [held] shows an equal one, which another device may
/// have logged since: `unsure` is true then, for the runner to look. For the
/// same reason an older save than the last counts only by what it added.
({GymWorkoutCopy base, bool unsure}) sentGymBase({
  required GymWorkoutCopy from,
  required List<GymWorkoutCopy> sent,
  required GymWorkoutCopy held,
  Set<String>? landed,
}) {
  if (landed != null) {
    for (final c in sent) {
      if (landed.contains(c.saveId)) return (base: c, unsure: false);
    }
    sent = [
      for (final c in sent)
        if (c.saveId == null) c,
    ];
  }
  if (sent.isEmpty) return (base: from, unsure: false);
  if (identicalGymWorkout(sent.last, held)) {
    return (base: sent.last, unsure: false);
  }

  ({
    List<Map<String, dynamic>> sets,
    int shown,
    int missing,
    bool unsure,
  }) read(GymWorkoutCopy c) {
    final a = _align(from.sets, c.sets);
    final left = [...held.sets];
    bool take(Map<String, dynamic> s) {
      final i = left.indexWhere((l) => sameGymSet(l, s));
      if (i >= 0) left.removeAt(i);
      return i >= 0;
    }

    final kept = [
      for (var i = 0; i < from.sets.length; i++)
        a.at[i] != null && sameGymSet(from.sets[i], a.at[i]!),
    ];
    for (var i = 0; i < kept.length; i++) {
      if (kept[i]) take(a.at[i]!);
    }
    var shown = 0, missing = 0;
    final sets = <Map<String, dynamic>>[];
    void own(Map<String, dynamic> s) {
      if (take(s)) {
        shown++;
        sets.add(s);
      } else {
        missing++;
      }
    }

    for (var i = 0; i < a.added.length; i++) {
      a.added[i].forEach(own);
      final s = i < kept.length ? a.at[i] : null;
      if (s == null) continue;
      kept[i] ? sets.add(s) : own(s);
    }
    return (
      sets: sets,
      shown: shown,
      missing: missing,
      unsure: [
        for (var i = 0; i < kept.length; i++)
          if (!kept[i]) from.sets[i],
      ].any((s) => left.any((l) => sameGymSet(l, s))),
    );
  }

  final reads = [for (final c in sent.reversed) read(c)];
  final best = reads.reduce((a, b) => b.shown > a.shown ? b : a);
  final untouched = reads.every((r) => r.missing > 0) &&
      identicalGymSets(from.sets, held.sets);

  return (
    base: GymWorkoutCopy(
      row: _sentRow(from, sent, held),
      sets: untouched ? from.sets : best.sets,
    ),
    unsure: !untouched && best.unsure,
  );
}

/// Which of the first saves [sent] (oldest first, `version` the stamp each
/// carried) the account made [held] from, for the next edit to start from.
///
/// [landed] are the ids the account named as stored: the save with one of them
/// is certain, and one with an id it does not name was not stored (decisions
/// § 3658). The base is null when that leaves none.
///
/// Among those sent without an id, or with no [landed] to go by, the one whose
/// stamp [held] still has is certain, and so is an only one. Otherwise another device wrote on top of one of them: the last one's sets
/// that [held] shows are taken as stored, and a set only an older one had is
/// left there with `unsure`, since another device may have logged it.
({GymWorkoutCopy? base, bool unsure}) landedGymCreate({
  required List<GymWorkoutCopy> sent,
  required GymWorkoutCopy held,
  Set<String>? landed,
}) {
  if (landed != null) {
    for (final c in sent) {
      if (landed.contains(c.saveId)) return (base: c, unsure: false);
    }
    sent = [
      for (final c in sent)
        if (c.saveId == null) c,
    ];
  }
  if (sent.isEmpty) return (base: null, unsure: false);
  final last = sent.last;
  final at = parseIsoStrictValue(held.version);
  for (final c in sent) {
    final its = parseIsoStrictValue(c.version);
    if (sent.length == 1 ||
        (at != null && its != null && at.isAtSameMomentAs(its))) {
      return (base: c, unsure: false);
    }
  }
  final left = [...held.sets];
  final sets = <Map<String, dynamic>>[];
  for (final s in last.sets) {
    final i = left.indexWhere((l) => sameGymSet(l, s));
    if (i < 0) continue;
    left.removeAt(i);
    sets.add(s);
  }
  return (
    base: GymWorkoutCopy(row: _sentRow(last, sent, held), sets: sets),
    unsure: sent.any((c) =>
        !identical(c, last) &&
        c.sets.any((s) => left.any((l) => sameGymSet(l, s)))),
  );
}

/// [from]'s row, with each column and metadata key that [held] has from one of
/// [sent].
Map<String, dynamic> _sentRow(
  GymWorkoutCopy from,
  List<GymWorkoutCopy> sent,
  GymWorkoutCopy held,
) {
  final row = {...from.row};
  final bag = {...from.metadata};
  final there = held.metadata;
  for (final c in sent) {
    for (final f in kGymWorkoutFields) {
      if (sameGymValue(c.row[f], held.row[f])) row[f] = held.row[f];
    }
    final its = c.metadata;
    for (final k in {...bag.keys, ...its.keys}) {
      final has = there.containsKey(k);
      if (its.containsKey(k) != has || !sameGymValue(its[k], there[k])) continue;
      if (has) {
        bag[k] = there[k];
      } else {
        bag.remove(k);
      }
    }
  }
  return {...row, 'metadata': bag};
}
