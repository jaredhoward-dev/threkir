import 'dart:async' show TimeoutException, unawaited;
import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart'
    show debugPrint, listEquals, visibleForTesting;
import 'package:supabase_flutter/supabase_flutter.dart'
    show PostgrestException;

import 'backend_timeout.dart';
import 'deleted_items.dart';
import 'exercise_records.dart' show DatedGymSet;
import 'gym_discards_owed.dart';
import 'offline_sync_store.dart';

/// How many workouts the hydrating surfaces ask the server for.
const int kGymFetchLimit = 100;

/// What the runner is told about a workout this phone put together from two
/// devices' work (decisions § 3420).
enum GymWorkoutNotice {
  /// A set changed on both is in it twice.
  keptBoth('kept_both'),

  /// Deleted on another device, and brought back for an edit made here.
  broughtBack('brought_back');

  const GymWorkoutNotice(this.wire);
  final String wire;

  static GymWorkoutNotice? fromWire(Object? wire) =>
      values.where((n) => n.wire == wire).firstOrNull;
}

/// What a form or a session screen built its values on: the workout as it was
/// then, and whose, so that one left open over a sign-out never writes into the
/// next account. `era` is the store's from when `copy` was read or written: once
/// a sign-out has ended it, it says how the workout stood by then (decisions
/// § 3512).
typedef GymEditStart = ({
  GymWorkoutCopy copy,
  StoreEra era,
  AccountMark mark,
});

/// A workout as the server answers with it.
typedef GymServerWorkout = ({
  Map<String, dynamic> workout,
  List<Map<String, dynamic>> sets,
});

/// Sync state for a single gym workout. Alias of the shared [SyncState] so the
/// store tests + screens keep the `GymSyncState` name.
typedef GymSyncState = SyncState;

/// The sets a backup holds for one workout, or null when it has none or fewer
/// than its own row counts, so that a short list is never taken for the whole.
List<Map<String, dynamic>>? wholeArchivedGymSets(Map<String, dynamic> record) {
  final row = record['row'];
  final sets = [
    for (final s in (record['sets'] as List? ?? const []).whereType<Map>())
      Map<String, dynamic>.from(s),
  ];
  final count = row is Map ? row['set_count'] : null;
  return sets.isEmpty || (count is num && count != sets.length) ? null : sets;
}

/// Give workout [id] on the account [sets], only while it has none and is still
/// [version]. Every change to a workout's sets moves its version, so none there
/// at the version a backup has with sets means they never arrived (decisions
/// § 3464). The server compares both under the row's lock.
Future<GymWorkoutSaveAnswer> fillGymSets(
  ApiClient api,
  String id, {
  required String version,
  required List<Map<String, dynamic>> sets,
}) async {
  final seen =
      GymWorkoutCopy(row: const {}, sets: const [], version: version);
  try {
    return await api.saveGymWorkoutEdit(id, seen: seen, sets: sets);
  } on PostgrestException catch (e) {
    // As [ApiClient.upsertGymSetRowsRaw]: the catalogue lost an exercise.
    if (e.code != '23503') rethrow;
    return api.saveGymWorkoutEdit(id, seen: seen, sets: [
      for (final s in sets) {...s, 'exercise_id': null},
    ]);
  }
}

/// Whether [w] is a session plan that was not finished: ended early, or with
/// steps skipped.
bool isPartialSession(StoredGymWorkout w) {
  final meta = w.row['metadata'];
  return meta is Map && meta[MetadataKeys.sessionAdherence] == 'partial';
}

/// [mine], unsent work that a sign-out took and the runner has saved again, was
/// laid over [held], the work waiting here by then, as [laid]. That was done
/// with no connection, by guessing which saves of [mine] the account has. Kept
/// until the account is read and can say (decisions § 3685).
class GymLaidOver {
  const GymLaidOver({
    required this.mine,
    required this.held,
    required this.laid,
  });

  final StoredGymWorkout mine;
  final StoredGymWorkout held;
  final GymWorkoutCopy laid;

  /// The ids of the saves to ask the account about.
  List<String> get asked => [
        for (final c in [...mine.creates, ...mine.sent]) ?c.saveId,
        ...?mine.over?.asked,
        ...?held.over?.asked,
      ];

  Map<String, dynamic> toJson() => {
        'mine': mine.toJson(),
        'held': held.toJson(),
        'laid': laid.toJson(),
      };

  static GymLaidOver? fromJson(Object? json) {
    if (json is! Map) return null;
    final laid = GymWorkoutCopy.fromJson(json['laid']);
    final mine = json['mine'], held = json['held'];
    if (laid == null || mine is! Map || held is! Map) return null;
    return GymLaidOver(
      mine: StoredGymWorkout.fromJson(Map<String, dynamic>.from(mine)),
      held: StoredGymWorkout.fromJson(Map<String, dynamic>.from(held)),
      laid: laid,
    );
  }
}

/// One stored workout in the [LocalGymStore]. Holds the `gym_workouts`
/// row shape plus the workout's sets inline (the composer always edits
/// the whole set list, so they travel together) and the sync-state tag.
/// Sets are positional — `set_index` is the list index, assigned on the
/// eventual INSERT.
class StoredGymWorkout implements SyncEntry {
  StoredGymWorkout({
    required this.row,
    required this.sets,
    required this.syncState,
    this.editedSinceSent = false,
    this.base,
    this.sent = const [],
    this.creates = const [],
    this.over,
    this.restored = false,
    this.notice,
    DateTime? lastModifiedAt,
  }) : lastModifiedAt = lastModifiedAt ?? DateTime.now().toUtc();

  final Map<String, dynamic> row;
  final List<Map<String, dynamic>> sets;

  /// Changed on this phone after its create was first sent, so a create that
  /// finds the workout already there still has this edit to send
  /// (decisions § 3396).
  final bool editedSinceSent;

  /// The account's version an unsent edit was made on, null when there is none
  /// or an app version that did not record it made the edit.
  final GymWorkoutCopy? base;

  /// This edit as it was sent over [base], oldest first, for as long as no
  /// answer came: any one of them may be on the account.
  final List<GymWorkoutCopy> sent;

  /// Every first save of this workout sent, oldest first, while none was
  /// answered: any one of them may be what the account made it from.
  final List<GymWorkoutCopy> creates;

  /// How another edit was laid into this one on a guess the account has yet to
  /// settle.
  final GymLaidOver? over;

  /// A backup brought it here and it has not been sent since, so the account
  /// may hold a later version of it (decisions § 3464).
  final bool restored;

  /// Shown on the workout until the runner puts it away.
  final GymWorkoutNotice? notice;
  @override
  final SyncState syncState;
  @override
  final DateTime lastModifiedAt;

  @override
  String get id => row['id'] as String;
  @override
  bool get isTombstone => syncState == SyncState.pendingDelete;

  /// Typed domain view of this workout (scalars + inline sets). Lets screens
  /// read `.workout.title` instead of reaching into the raw `row` map.
  GymWorkout get workout => GymWorkout.fromRow(row, sets: sets);

  /// Waiting for its first save, with nothing changed here since it was made.
  bool get _asMade =>
      syncState == SyncState.pendingCreate &&
      !editedSinceSent &&
      base == null &&
      over == null &&
      sent.isEmpty;

  DateTime? get startedAt => parseServerTimestamp(row['started_at']);

  /// This workout as it stands here, to compare with another version of it.
  GymWorkoutCopy get copy => GymWorkoutCopy(
        row: row,
        sets: sets,
        version: row['last_modified_at'] as String?,
      );

  StoredGymWorkout _with({
    Map<String, dynamic>? row,
    GymWorkoutCopy? base,
    List<GymWorkoutCopy>? sent,
    List<GymWorkoutCopy>? creates,
    GymLaidOver? over,
    required GymWorkoutNotice? notice,
  }) =>
      StoredGymWorkout(
        row: row ?? this.row,
        sets: sets,
        syncState: syncState,
        editedSinceSent: editedSinceSent,
        base: base ?? this.base,
        sent: sent ?? this.sent,
        creates: creates ?? this.creates,
        over: over ?? this.over,
        restored: restored,
        notice: notice,
        lastModifiedAt: lastModifiedAt,
      );

  /// This one with [copy] as what it holds.
  StoredGymWorkout _holding(
    GymWorkoutCopy copy, {
    required GymLaidOver? over,
    required GymWorkoutNotice? notice,
  }) =>
      StoredGymWorkout(
        row: {
          ...row,
          ...copy.row,
          'last_modified_at': row['last_modified_at'],
        },
        sets: copy.sets,
        syncState: syncState,
        editedSinceSent: editedSinceSent,
        base: base,
        sent: sent,
        creates: creates,
        over: over,
        restored: restored,
        notice: notice,
        lastModifiedAt: lastModifiedAt,
      );

  @override
  Map<String, dynamic> toJson() => {
        kLocalStoreVersionKey: kLocalStoreSchemaVersion,
        'row': row,
        'sets': sets,
        'sync_state': syncState.wire,
        if (editedSinceSent) 'edited_since_sent': true,
        'base': ?base?.toJson(),
        if (sent.isNotEmpty) 'sent': [for (final c in sent) c.toJson()],
        if (creates.isNotEmpty)
          'creates': [for (final c in creates) c.toJson()],
        'over': ?over?.toJson(),
        if (restored) 'restored': true,
        'notice': ?notice?.wire,
        'last_modified_at': lastModifiedAt.toIso8601String(),
      };

  factory StoredGymWorkout.fromJson(Map<String, dynamic> json) =>
      StoredGymWorkout(
        row: Map<String, dynamic>.from(json['row'] as Map),
        sets: ((json['sets'] as List?) ?? const [])
            .map((s) => Map<String, dynamic>.from(s as Map))
            .toList(),
        syncState: syncStateFromWire(json['sync_state'] as String?),
        editedSinceSent: json['edited_since_sent'] == true,
        base: GymWorkoutCopy.fromJson(json['base']),
        sent: _copies(json['sent']),
        creates: _copies(json['creates']),
        over: GymLaidOver.fromJson(json['over']),
        restored: json['restored'] == true,
        notice: GymWorkoutNotice.fromWire(json['notice']),
        lastModifiedAt: storedClockOrEpoch(json['last_modified_at']),
      );
}

List<GymWorkoutCopy> _copies(Object? json) => [
      if (json is List)
        for (final c in json) ?GymWorkoutCopy.fromJson(c),
    ];

/// Disk-backed store for the user's gym workouts. Mirrors
/// [LocalGearStore] (decisions §73 + §122): one JSON file per workout under
/// `<appDocs>/gym/`, in-memory `ChangeNotifier` so screens refresh on
/// every mutation, sync drained on demand (sign-in, connectivity
/// return, manual pull-to-refresh). The per-row sync-state machine lives in
/// [OfflineSyncStore]; this class supplies the gym-specific create / update /
/// replace-from-server logic, including the inline `sets`.
///
/// Offline contract:
/// - `createLocal` mints a v4 UUID (the client value becomes the server
///   id — `gym_workouts.id` defaults to gen_random_uuid() but accepts a
///   client value, so no temp-id reconciliation is needed), marks the
///   workout pendingCreate, and stores its sets inline.
/// - `updateLocal` patches workout fields and/or replaces the set list
///   while preserving pendingCreate (a workout created offline that's
///   edited offline stays pendingCreate; the eventual INSERT carries the
///   latest values + sets).
/// - `deleteLocal` on a synced workout writes a tombstone; on a workout
///   that was never sent (pendingCreate) it just drops the file.
/// - `syncWithServer(api)` drains every non-synced workout in the order
///   create → update → delete. Failures leave the workout in its pending
///   state for the next drain.
class LocalGymStore extends OfflineSyncStore<StoredGymWorkout> {
  /// The app's one live store, registered by main.dart. A screen reached
  /// from somewhere that does not pass the store (a health-consent
  /// withdrawal opened from nutrition, say) uses it rather than a second
  /// instance, whose in-memory index would drift from the live one's.
  static LocalGymStore? app;

  @override
  String get storeSubdir => 'gym';

  @override
  String get debugLabel => 'local_gym_store';

  @override
  StoredGymWorkout entryFromJson(Map<String, dynamic> json) =>
      StoredGymWorkout.fromJson(json);

  @override
  String? get summaryTimestampKey => 'started_at';

  @override
  Map<String, dynamic> summaryOf(StoredGymWorkout entry) => {
        'id': entry.id,
        'sync_state': entry.syncState.wire,
        'started_at': entry.row['started_at'],
        'title': entry.row['title'],
        'set_count': entry.sets.length,
      };

  @override
  StoredGymWorkout asSynced(StoredGymWorkout entry) => StoredGymWorkout(
        row: entry.row,
        sets: entry.sets,
        syncState: SyncState.synced,
        notice: entry.notice,
        lastModifiedAt: entry.lastModifiedAt,
      );

  /// Keeps an edit not yet sent: the account may still hold the workout, and a
  /// create alone would leave it there and drop the edit.
  @override
  StoredGymWorkout asPendingCreate(StoredGymWorkout entry) => StoredGymWorkout(
        row: entry.row,
        sets: entry.sets,
        syncState: SyncState.pendingCreate,
        editedSinceSent:
            entry.editedSinceSent || entry.syncState == SyncState.pendingUpdate,
        base: entry.base,
        sent: entry.sent,
        creates: entry.creates,
        over: entry.over,
        restored: true,
        notice: entry.notice,
        lastModifiedAt: entry.lastModifiedAt,
      );

  List<StoredGymWorkout>? _workoutsCache;
  int _workoutsCacheRevision = -1;

  /// Live workouts (excludes tombstones), newest-started first. Cached against
  /// [storeRevision] so the dashboard — which reads this several times per
  /// build and rebuilds on unrelated run/food/prefs mutations — re-sorts the
  /// whole gym history only after an actual change, not on every access. The
  /// sort key is parsed once per workout rather than per comparison.
  List<StoredGymWorkout> get workouts {
    if (_workoutsCache != null && _workoutsCacheRevision == storeRevision) {
      return _workoutsCache!;
    }
    final keyed = [
      for (final w in rowsById.values)
        if (!w.isTombstone) (w: w, t: w.startedAt),
    ];
    keyed.sort((a, b) {
      final at = a.t;
      final bt = b.t;
      if (at == null || bt == null) return 0;
      return bt.compareTo(at);
    });
    final out = [for (final e in keyed) e.w];
    _workoutsCache = out;
    _workoutsCacheRevision = storeRevision;
    return out;
  }

  // ── Sets older than the workouts held here (decisions § 3230) ──────────
  //
  // The store holds the newest [kGymFetchLimit] workouts plus whatever it held
  // before, so on a new phone a lifter's older sessions are not in it. An
  // all-time record judged on the store alone is then wrong, so the sets behind
  // it are read once and kept in memory, for the record surfaces and for the
  // suggested weight of a lift last done back there.
  //
  // Whether there is anything behind the store is kept on disk beside the
  // workouts (decisions § 3334): the bound of the last full page, or null once
  // a fetch has brought the whole history.

  List<DatedGymSet>? _olderSets;
  int _olderWipes = 0;
  DateTime? _olderBound;

  /// No mark has been read or decided yet, so nothing says the workouts the
  /// server has seen are the whole history. Judged against the rows when asked:
  /// a store that is empty at load can hold one a moment later.
  bool _olderUnread = true;

  /// Someone was signed in when a screen last asked, so the account may hold
  /// workouts this phone has not seen, even while it has sent none of its own
  /// (decisions § 3454).
  bool _signedIn = false;

  /// How far back from the read behind [_olderSets] was asked.
  DateTime? _olderReadTo;

  // Not `.json`: the store reads every such file here as a workout, and prunes
  // the ones it does not hold.
  static const _olderMarkFilename = 'older_history.mark';
  static const _olderBoundKey = 'older_bound';

  bool _olderFailed = false;
  Future<void>? _olderRead;

  /// Which read's answer is wanted; replaced when one is discarded.
  Object _olderToken = Object();

  /// Workouts deleted while a read was running, which its answer may still
  /// carry.
  final Set<String> _goneDuringRead = {};

  void _forgetOlder() {
    _olderSets = null;
    _olderFailed = false;
    _olderRead = null;
    _olderReadTo = null;
    _olderToken = Object();
    _goneDuringRead.clear();
  }

  /// Sign-out empties the store; what was read beside it goes with it.
  void _dropDepartedOlder() {
    if (_olderWipes == wipes) return;
    _olderWipes = wipes;
    _olderBound = null;
    _olderUnread = true;
    _signedIn = false;
    _forgetOlder();
  }

  /// For whoever is about to draw an all-time figure: says whether [api] has
  /// an account behind it.
  void noteSignIn(ApiClient? api) {
    _dropDepartedOlder();
    _signedIn = api?.userId != null;
  }

  /// Someone has just signed in: tells the screens drawing from this store,
  /// a tab kept alive since before among them.
  void onSignIn(ApiClient api) {
    noteSignIn(api);
    notifyListeners();
    unawaited(_sendDiscards(api));
  }

  Future<void> _sendDiscards(ApiClient api) async {
    try {
      if (await carryOutDiscards(api)) await syncWithServer(api);
    } catch (e) {
      debugPrint('$debugLabel: discards owed not sent: $e');
    }
  }

  /// [bound] is known: the oldest workout of a full page, or null when the
  /// phone holds everything. Sets read up to another bound go, since they no
  /// longer meet the workouts held here, or have nothing left to add.
  void _takeOlderBound(DateTime? bound) {
    _olderBound = bound;
    _olderUnread = false;
    if (bound == null || bound != _olderReadTo) _forgetOlder();
  }

  /// This store's rows are older than the files, so any workout up to now may
  /// be missing from them. In memory only: the mark on disk is right.
  @override
  void onFellBehind() {
    _dropDepartedOlder();
    _takeOlderBound(DateTime.now().toUtc());
    notifyListeners();
  }

  bool get _holdsSent =>
      rowsById.values.any((w) => w.syncState != SyncState.pendingCreate);

  /// A page came back full, no mark says otherwise, or the store holds a page:
  /// there may be more than what is here. Signed out, workouts never sent do
  /// not count, being this phone's alone; a restored backup's are the same
  /// until someone signs in.
  bool get _mayHaveOlder =>
      _olderBound != null ||
      (_olderUnread && rowsById.isNotEmpty && (_signedIn || _holdsSent)) ||
      (rowsById.length >= kGymFetchLimit && _holdsSent);

  /// The mark is read in the same turn of the write chain as the rows, so a
  /// refresh queued ahead of this cannot leave its rows beside the mark from
  /// before it.
  @override
  Future<void> loadAll() {
    final d = dir;
    if (d == null) return super.loadAll();
    return serialiseStoreWrite(d.path, () async {
      _dropDepartedOlder();
      _readOlderMark();
      await super.loadAll();
    });
  }

  void _readOlderMark() {
    _olderBound = null;
    _olderUnread = true;
    final d = dir;
    if (d == null) return;
    final file = File('${d.path}/$_olderMarkFilename');
    if (!file.existsSync()) return;
    try {
      final raw = file.readAsStringSync();
      final json = jsonDecode(raw) as Map<String, dynamic>;
      if (!json.containsKey(_olderBoundKey)) return;
      final stored = json[_olderBoundKey];
      final bound = parseServerTimestamp(stored);
      if (stored != null && bound == null) return;
      _takeOlderBound(bound);
    } catch (e) {
      debugPrint('$debugLabel: unreadable older-history mark: $e');
    }
  }

  /// Write the mark as it stands now, from inside a refresh's turn of the write
  /// chain. Never throws.
  ///
  /// [afterRows] is for the mark that says the rows just written are the whole
  /// history, which is false of the disk if one of them was not written. Then,
  /// and when the mark itself cannot be written, the file is removed: a missing
  /// mark reads as possibly partial, a stale one could say everything is here.
  Future<void> _saveOlderMark({bool afterRows = false}) async {
    final encoded = jsonEncode(<String, dynamic>{
      kLocalStoreVersionKey: kLocalStoreSchemaVersion,
      _olderBoundKey: _olderBound?.toIso8601String(),
    });
    final file = File('${dir!.path}/$_olderMarkFilename');
    if (afterRows && !lastRewriteLanded) {
      debugPrint('$debugLabel: a workout was not written, so the history is '
          'not marked complete');
      _removeOlderMark(file);
      return;
    }
    try {
      if (file.existsSync() && file.readAsStringSync() == encoded) return;
      await writeStringAtomic(file, encoded);
    } catch (e) {
      debugPrint('$debugLabel: older-history mark write failed: $e');
      _removeOlderMark(file);
    }
  }

  void _removeOlderMark(File file) {
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (e) {
      debugPrint('$debugLabel: older-history mark not removed: $e');
    }
  }

  /// Sets of workouts the store does not hold; empty when there are none, or
  /// none have been read.
  List<DatedGymSet> get olderSets {
    _dropDepartedOlder();
    return [
      for (final s in _olderSets ?? const <DatedGymSet>[])
        if (!rowsById.containsKey(s.workoutId)) s,
    ];
  }

  /// There may be older history and it is not in hand, whether or not a read
  /// has started: an all-time figure drawn now could be false.
  bool get olderSetsMissing {
    _dropDepartedOlder();
    return _olderSets == null && _mayHaveOlder;
  }

  /// For a screen open on an all-time figure, on every change to the store: a
  /// refresh elsewhere can fill the page while it is up. Not after a failure,
  /// which waits for its Retry.
  void keepOlderSets(ApiClient? api) {
    noteSignIn(api);
    if (olderSetsMissing && !_olderFailed) unawaited(ensureOlderSets(api));
  }

  /// The read of it failed, as opposed to running or not yet started.
  bool get olderSetsFailed => olderSetsMissing && _olderFailed;

  /// Read the older sets unless they are in hand. Does nothing when the store
  /// holds everything. Never throws: [olderSetsFailed] says it did not work.
  Future<void> ensureOlderSets(ApiClient? api) {
    noteSignIn(api);
    if (!olderSetsMissing) return Future.value();
    if (api == null || api.userId == null) {
      _olderFailed = true;
      return Future.value();
    }
    // Not the oldest one held: a workout logged against a past date can sit
    // far behind the rest, with a gap in front of it. With no mark nothing says
    // the newest ones are here either, so everything is asked for.
    final bound = _olderBound ??
        (_olderUnread
            ? null
            : workouts.take(kGymFetchLimit).lastOrNull?.startedAt) ??
        DateTime.now().toUtc();
    return _olderRead ??= _readOlderSets(api, _olderReadTo = bound);
  }

  /// [ensureOlderSets] from a Retry button: the notice goes away while it
  /// reads, and comes back if it fails again.
  Future<void> retryOlderSets(ApiClient? api) {
    _olderFailed = false;
    final read = ensureOlderSets(api);
    notifyListeners();
    return read;
  }

  /// Forget what was read, so the next [ensureOlderSets] asks again: a workout
  /// this old can be deleted or edited elsewhere with nothing to tell the
  /// phone.
  void discardOlderSets() {
    _forgetOlder();
    notifyListeners();
  }

  Future<void> _readOlderSets(ApiClient api, DateTime bound) async {
    final mine = _olderToken;
    List<DatedGymSet>? read;
    try {
      final rows = await api.fetchGymSetsUpTo(bound);
      read = [
        for (final r in rows)
          DatedGymSet(
            workoutId: r['workout_id'] as String,
            startedAt:
                (r['gym_workouts'] as Map?)?['started_at'] as String? ?? '',
            exerciseName: (r['exercise_name'] as String?) ?? '',
            reps: r['reps'] as num?,
            weightKg: r['weight_kg'] as num?,
            rpe: r['rpe'] as num?,
            setType: r['set_type'] as String?,
          ),
      ];
    } catch (e) {
      debugPrint('$debugLabel: older sets read failed: $e');
    }
    _dropDepartedOlder();
    // Discarded, or signed out, while it ran: the answer is not wanted. Whoever
    // waited for it still waits for the one that replaces it, if one is needed.
    if (!identical(mine, _olderToken)) return ensureOlderSets(api);
    _olderRead = null;
    _olderSets = read
        ?.where((s) =>
            !rowsById.containsKey(s.workoutId) &&
            !_goneDuringRead.contains(s.workoutId))
        .toList();
    _goneDuringRead.clear();
    _olderFailed = read == null;
    notifyListeners();
  }

  /// Workout [id] is gone: its older sets must not go on holding a record. The
  /// app's own store is told too, since a caller may have opened another one
  /// over the same files.
  void _dropOlderSetsOf(String id) {
    for (final store in {this, ?app}) {
      if (store._olderRead != null) store._goneDuringRead.add(id);
      final held = store._olderSets;
      if (held == null) continue;
      final left = [
        for (final s in held)
          if (s.workoutId != id) s,
      ];
      if (left.length == held.length) continue;
      store._olderSets = left;
      store.notifyListeners();
    }
  }

  @override
  Future<void> dropGone(String id) async {
    await super.dropGone(id);
    _dropOlderSetsOf(id);
  }

  /// Whether workout [id] has a change made here that the account has not
  /// taken, a delete included.
  bool hasUnsentChange(String id) {
    final held = rowsById[id];
    return held != null &&
        held.syncState != SyncState.synced &&
        !held._asMade;
  }

  /// Put back the sets of workouts that an earlier restore brought here without
  /// them (decisions § 3464). Only one still exactly as the backup has it, by
  /// its modification clock, and with no set at all: every change made here
  /// moves that clock, taking a set away included. One already on the account
  /// is not touched here. Answers how many were filled.
  Future<int> fillRestoredSets(List<Map<String, dynamic>> records) async {
    final wipesAtEntry = wipes;
    var filled = 0;
    for (final record in records) {
      final id = (record['row'] as Map)['id'];
      final sets = wholeArchivedGymSets(record);
      final version = parseServerTimestamp(record['last_modified_at']);
      if (id is! String || sets == null || version == null) continue;
      if (wipesAtEntry != wipes) break;
      final done = await changeRow(id, (held) {
        if (held == null ||
            !held._asMade ||
            held.sets.isNotEmpty ||
            !held.lastModifiedAt.isAtSameMomentAs(version)) {
          return null;
        }
        return StoredGymWorkout(
          row: {...held.row}..remove('sets'),
          sets: sets,
          syncState: SyncState.pendingCreate,
          restored: true,
          notice: held.notice,
          lastModifiedAt: held.lastModifiedAt,
        );
      });
      if (done != null) filled++;
    }
    return filled;
  }

  /// Serialised live workouts (excludes tombstones) in the
  /// `StoredGymWorkout.toJson()` shape, for the backup archive's
  /// `gym_workouts.json`.
  List<Map<String, dynamic>> get backupRecords => rowsById.values
      .where((w) => !w.isTombstone)
      .map((w) => w.toJson())
      .toList();

  /// A single live workout by id, or null if missing / a tombstone.
  StoredGymWorkout? byId(String id) {
    final w = rowsById[id];
    return (w == null || w.isTombstone) ? null : w;
  }

  /// Persist a pending-create workout under [id], or a new UUID when none is
  /// given. Returns the stored shape so the caller can render it immediately.
  /// A caller that chose [id] up front (the session runner) may retry: when a
  /// workout with that id is already stored, it is returned unchanged rather
  /// than logged twice.
  Future<StoredGymWorkout> createLocal({
    required AccountMark mark,
    String? id,
    String? title,
    required DateTime startedAt,
    int? durationS,
    String? notes,
    bool isPublic = false,
    Map<String, dynamic>? metadata,
    List<GymSetInput> sets = const [],
  }) async {
    if (id != null) {
      await catchUpRow(id);
      final existing = rowsById[id];
      if (existing != null) return existing;
    }
    id ??= OfflineSyncStore.newUuid();
    final now = DateTime.now().toUtc();
    final row = <String, dynamic>{
      'id': id,
      'title': title,
      'started_at': startedAt.toUtc().toIso8601String(),
      'duration_s': durationS,
      'notes': notes,
      'is_public': isPublic,
      'external_id': null,
      if (metadata != null && metadata.isNotEmpty) 'metadata': metadata,
      'last_modified_at': now.toIso8601String(),
      'created_at': now.toIso8601String(),
    };
    final stored = StoredGymWorkout(
      row: row,
      sets: gymSetMaps(sets),
      syncState: SyncState.pendingCreate,
      lastModifiedAt: now,
    );
    await addRow(stored, mark);
    return stored;
  }

  /// Patch an existing workout's fields and/or replace its sets. Preserves
  /// `pendingCreate` if the workout hasn't been pushed yet — the next sync
  /// replays the full insert with the merged values + sets. Decided when this
  /// write's turn comes, so an edit made as the create leaves knows it was sent.
  ///
  /// [from] is what the caller's values were built on. The stored workout can
  /// have taken another device's version since, while a form or a session was
  /// open: then only what differs from [from] is laid over it, and nothing that
  /// arrived meanwhile is dropped (decisions § 3420). Without it the values are
  /// taken as an edit of the workout as it stands. A workout that has gone from
  /// here meanwhile, deleted on another device, is put back with the edit. One
  /// a sign-out took away is put back only once the same account is signed in
  /// again (decisions § 3512), and throws otherwise.
  Future<void> updateLocal(
    String id, {
    String? title,
    int? durationS,
    String? notes,
    bool? isPublic,
    Map<String, dynamic>? metadata,
    List<GymSetInput>? sets,
    GymEditStart? from,
  }) async {
    await changeRow(id, (held) {
      if (held == null && from == null) return null;
      final taken = from == null ? null : _takenBySignOut(id, from);
      final left = taken?.syncState == SyncState.synced ? null : taken;
      final editedSince = held != null && held.syncState != SyncState.synced;
      // Its unsent work is an edit of the version it was made on, whatever has
      // been read from the account since: the push merges the two.
      final existing = !editedSince && left != null
          ? left
          : held ??
              taken ??
              StoredGymWorkout(
                row: from!.copy.row,
                sets: from.copy.sets,
                syncState: SyncState.synced,
              );
      final now = DateTime.now().toUtc();
      final start = from?.copy ?? existing.copy;
      var edited = GymWorkoutCopy(
        row: {
          ...start.row,
          'title': ?title,
          'duration_s': ?durationS,
          'notes': ?notes,
          'is_public': ?isPublic,
          'metadata': ?metadata,
        },
        sets: sets != null ? gymSetMaps(sets) : start.sets,
      );
      var notice = existing.notice;
      var over = existing.over;
      if (from != null) {
        var merged = mergeGymWorkout(
          base: start,
          local: edited,
          server: left?.copy ?? existing.copy,
        );
        if (merged.keptBoth) notice = GymWorkoutNotice.keptBoth;
        if (left != null && held != null && !identical(existing, left)) {
          final mine = left._holding(merged.copy, over: left.over, notice: null);
          final before = _baseOf(left, held.copy);
          final doubled = merged.keptBoth;
          merged = _laidOver(before?.base, merged.copy, held.copy);
          final laid =
              GymLaidOver(mine: mine, held: held, laid: merged.copy);
          if (laid.asked.isNotEmpty) {
            // The account says later what to tell the runner of it.
            over = laid;
            if (doubled) notice = GymWorkoutNotice.keptBoth;
          } else if (merged.keptBoth || (before?.unsure ?? false)) {
            notice = GymWorkoutNotice.keptBoth;
          }
        }
        edited = merged.copy;
        if (existing.syncState == SyncState.synced &&
            identicalGymWorkout(existing.copy, edited)) {
          return null;
        }
      }
      final pendingCreate = existing.syncState == SyncState.pendingCreate;
      final mayBeSent = pendingCreate &&
          (identical(existing, left)
              ? from!.era.createMaySent(id)
              : !isOnlyHere(id));
      if (mayBeSent) noteMayBeSent(id);
      final known = existing.syncState == SyncState.synced ||
          (mayBeSent && !existing.editedSinceSent);
      final base = existing.base ?? (known ? existing.copy : null);
      // With no base, only this clock says whether the account's version is a
      // later one ([_over]). A step past it, for the store to see it changed.
      final undated = base == null &&
          existing.creates.isEmpty &&
          (mayBeSent || existing.syncState == SyncState.pendingUpdate);
      final at = undated
          ? existing.lastModifiedAt.add(const Duration(microseconds: 1))
          : now;
      return StoredGymWorkout(
        row: {
          ...existing.row,
          for (final f in kGymWorkoutFields) f: edited.row[f],
          if (edited.metadata.isNotEmpty || existing.row['metadata'] != null)
            'metadata': edited.metadata,
          'last_modified_at': at.toIso8601String(),
        },
        sets: edited.sets,
        syncState:
            pendingCreate ? SyncState.pendingCreate : SyncState.pendingUpdate,
        editedSinceSent: mayBeSent,
        base: base,
        sent: existing.sent,
        creates: existing.creates,
        over: over,
        restored: existing.restored,
        notice: notice,
        lastModifiedAt: at,
      );
    }, mark: from?.mark);
  }

  /// Workout [id] as a sign-out since [from] took it, once the same account is
  /// back.
  static StoredGymWorkout? _takenBySignOut(String id, GymEditStart from) =>
      from.mark.mayWrite ? _leftBySignOut(id, from) : null;

  /// Workout [id] as a sign-out since [from] took it, whoever is here now.
  static StoredGymWorkout? _leftBySignOut(String id, GymEditStart from) {
    final taken = from.era.left(id) as StoredGymWorkout?;
    return taken == null || taken.isTombstone ? null : taken;
  }

  /// What the unsent work in [mine] is an edit of, now that [held] is there.
  /// Null for one of an older app version that kept no record of it.
  /// [landed] is what the account says of its saves, null when it has not been
  /// asked or cannot say.
  static ({GymWorkoutCopy? base, bool unsure})? _baseOf(
    StoredGymWorkout mine,
    GymWorkoutCopy held, {
    Set<String>? landed,
  }) {
    if (mine.creates.isNotEmpty) {
      return landedGymCreate(sent: mine.creates, held: held, landed: landed);
    }
    final base = mine.base;
    if (base != null) {
      return sentGymBase(
          from: base, sent: mine.sent, held: held, landed: landed);
    }
    // One never sent is here only because it was put back, so [held] is a
    // later version of it.
    return mine._asMade ? (base: mine.copy, unsure: false) : null;
  }

  /// [w] with the edit it was given on a guess ([StoredGymWorkout.over]) laid
  /// again by what the account says. What was changed here since stays on top.
  static StoredGymWorkout _resolved(StoredGymWorkout w, Set<String>? landed) {
    final over = w.over;
    if (over == null) return w;
    final mine = _resolved(over.mine, landed);
    final held = _resolved(over.held, landed);
    final before = _baseOf(mine, held.copy, landed: landed);
    final laid = _laidOver(before?.base, mine.copy, held.copy);
    final now =
        mergeGymWorkout(base: over.laid, local: w.copy, server: laid.copy);
    final doubled = laid.keptBoth ||
        now.keptBoth ||
        (before?.unsure ?? false) ||
        mine.notice == GymWorkoutNotice.keptBoth ||
        // Not one the runner has put away since.
        (held.notice != over.held.notice &&
            held.notice == GymWorkoutNotice.keptBoth);
    return w._holding(
      now.copy,
      over: null,
      notice: doubled ? GymWorkoutNotice.keptBoth : w.notice,
    );
  }

  /// Throw away the unfinished session [id], read or written last as [from]. A
  /// sign-out since has taken it from the phone, so the account is still asked
  /// to delete what it was sent of it: now when the same person is back, else
  /// once they are ([carryOutDiscards]). One that was finished meanwhile stays,
  /// there too ([pushDelete]).
  Future<void> discardSession(
    String id, {
    GymEditStart? from,
    DeletePromise promise = DeletePromise.none,
  }) async {
    final held = byId(id);
    if (held != null) {
      if (isOpenGymSession(held.row['metadata'])) {
        await deleteLocal(id, promise: promise);
      }
      return;
    }
    final left = from == null ? null : _leftBySignOut(id, from);
    if (from == null ||
        left == null ||
        !isOpenGymSession(left.row['metadata']) ||
        (left.syncState == SyncState.pendingCreate &&
            !from.era.createMaySent(id))) {
      return;
    }
    if (!from.mark.mayWrite) {
      final owner = from.mark.owner;
      if (owner == null) return;
      // The version thrown away, by the account's own clock. Not the time of the
      // press: sets logged on another device before it were never seen here.
      final seen = parseServerTimestamp(left.base != null
          ? left.base!.version
          : left.syncState == SyncState.synced
              ? left.row['last_modified_at']
              : null);
      // A first save with no answer yet: nothing says what the account has.
      if (seen == null) return;
      await GymDiscardsOwed.add(owner, id, seen, promise: promise);
      return;
    }
    await changeRow(
      id,
      (existing) =>
          existing != null && !isOpenGymSession(existing.row['metadata'])
              ? null
              : StoredGymWorkout(
                  row: left.row,
                  sets: left.sets,
                  syncState: SyncState.pendingDelete,
                ),
      mark: from.mark,
      promise: promise,
    );
    _dropOlderSetsOf(id);
  }

  /// Empties this store for a sign-out of [departing]. The deletes still
  /// waiting to be sent are first remembered for that account (decisions
  /// § 3684), in the same turn of the write chain, so nothing the next
  /// account does can come between. Emptied whatever becomes of that.
  Future<void> clearForSignOut(String? departing) async {
    _signOuts++;
    final d = dir;
    if (d == null) return clear();
    await serialiseStoreWrite(d.path, () async {
      try {
        await GymDiscardsOwed.rememberDeletes(d,
                owner: departing, answered: _deletesAnswered)
            .timeout(kGymDeletesNotedWithin);
      } catch (e) {
        debugPrint('$debugLabel: waiting deletes not remembered: $e');
      }
      await clear();
    });
  }

  /// Counted as a sign-out begins, before the store is emptied for it.
  int _signOuts = 0;

  /// Deletes the account has answered whose tombstones are still here.
  final Set<String> _deletesAnswered = {};

  @override
  Future<void> dropIfUnchanged(StoredGymWorkout pushed) async {
    await super.dropIfUnchanged(pushed);
    _deletesAnswered.remove(pushed.id);
  }

  /// A workout restored is not deleted again for an account it was owed to.
  @override
  Future<void> forgetDelete(
    String id, {
    Duration wait = kBackendLoadTimeout,
  }) async {
    final owner = OfflineSyncStore.currentUserIdProvider?.call();
    if (owner != null) await GymDiscardsOwed.forget(owner, id);
    await super.forgetDelete(id, wait: wait);
  }

  /// Queue the deletes the signed-in account is owed: of sessions discarded
  /// while it was signed out (decisions § 3540), and those its sign-out found
  /// unsent (§ 3684). Answers whether any is waiting to be sent. Asked
  /// before the account's workouts are read, so none of them is shown again.
  ///
  /// A discard is only of a session the account still has unfinished, and as
  /// it was then: one finished, or carried on here or on another device since,
  /// stays and the discard is dropped. A delete goes on as it would have
  /// without the sign-out ([pushDelete]); only an edit made here since drops
  /// it. A read that fails leaves it for the next time. Never throws.
  Future<bool> carryOutDiscards(ApiClient api) async {
    final d = dir;
    if (d == null) return false;
    // A sign-out still being finished is writing down what is owed.
    await serialiseStoreWrite(d.path, () async {});
    return _carryOutOwed(api);
  }

  Future<bool> _carryOutOwed(ApiClient api) async {
    final mark = accountMark();
    final owner = mark.owner;
    if (owner == null) return false;
    var waiting = false;
    final owed = await GymDiscardsOwed.load(owner);
    for (final MapEntry(key: id, value: delete) in owed.entries) {
      final asOf = delete.asOf;
      try {
        final here = rowsById[id];
        if (here != null && here.isTombstone) {
          waiting = true;
          continue;
        }
        if (here != null && here.syncState != SyncState.synced) {
          await GymDiscardsOwed.forget(owner, id);
          continue;
        }
        final held = (await api
                .saveGymWorkoutEdit(id, seen: null)
                .timeout(kBackendLoadTimeout))
            .copy;
        // Without its session the server says the workout is not there.
        if (OfflineSyncStore.currentUserIdProvider?.call() != owner) break;
        final at = parseServerTimestamp(held?.version);
        final finished =
            held != null && !isOpenGymSession(held.row['metadata']);
        if ((delete.open && finished) ||
            (held == null && delete.promise == DeletePromise.restorable) ||
            (asOf != null &&
                (held == null || at == null || at.isAfter(asOf)))) {
          await GymDiscardsOwed.forget(owner, id);
          continue;
        }
        // Restored from Recently deleted while this was being asked.
        if (!(await GymDiscardsOwed.load(owner)).containsKey(id)) continue;
        final queued = await changeRow(
          id,
          (existing) =>
              existing != null && existing.syncState != SyncState.synced
                  ? null
                  : StoredGymWorkout(
                      // Not there: still sent, for a copy in Recently deleted
                      // or a first save on its way.
                      row: held?.row ??
                          {
                            'id': id,
                            if (delete.open)
                              'metadata': {
                                MetadataKeys.gymSessionDraft:
                                    <String, dynamic>{},
                              },
                          },
                      sets: held?.sets ?? const [],
                      syncState: SyncState.pendingDelete,
                      lastModifiedAt:
                          held == null ? null : storedClockOrEpoch(held.version),
                    ),
          mark: mark,
          promise: delete.promise,
        );
        if (queued == null) continue;
        waiting = true;
        _dropOlderSetsOf(id);
      } on TimeoutException {
        // One wait, not one for each: a screen is waiting behind this.
        debugPrint('$debugLabel: discards not carried out: no answer');
        break;
      } catch (e) {
        debugPrint('$debugLabel: discard of $id not carried out: $e');
      }
    }
    return waiting;
  }

  /// Whether the account's copy [held] is later than the version [asOf] a
  /// remembered discard was of. Not for a delete the runner has since made of a
  /// later version themselves, which is what [deleting] then is.
  static bool _carriedOn(
    DateTime? asOf,
    Map<String, dynamic> deleting,
    GymWorkoutCopy held,
  ) {
    if (asOf == null) return false;
    final of = parseServerTimestamp(deleting['last_modified_at']);
    if (of != null && of.isAfter(asOf)) return false;
    final at = parseServerTimestamp(held.version);
    return at == null || at.isAfter(asOf);
  }

  /// The runner has read what [StoredGymWorkout.notice] says.
  Future<void> dismissNotice(String id) => changeRow(
        id,
        (existing) => existing?.notice == null ? null : existing!._with(notice: null),
      );

  /// Removes `session_checkin` from every stored workout's metadata, after
  /// health-data consent is withdrawn. The server has already erased its
  /// copies, so this is a local repair: sync state and modification clock are
  /// kept, and nothing is queued for upload.
  Future<void> stripSessionCheckins() async {
    Map<String, dynamic>? stripped(Map<String, dynamic>? row) {
      final metadata = row?['metadata'];
      if (metadata is! Map ||
          !metadata.containsKey(MetadataKeys.sessionCheckin)) {
        return null;
      }
      return {
        ...row!,
        'metadata': Map<String, dynamic>.from(metadata)
          ..remove(MetadataKeys.sessionCheckin),
      };
    }

    GymWorkoutCopy? strippedCopy(GymWorkoutCopy? copy) {
      final row = stripped(copy?.row);
      return row == null
          ? null
          : GymWorkoutCopy(
              row: row,
              sets: copy!.sets,
              version: copy.version,
              saveId: copy.saveId,
            );
    }

    StoredGymWorkout? strippedEntry(StoredGymWorkout w) {
      final row = stripped(w.row);
      final base = strippedCopy(w.base);
      final sent = [for (final c in w.sent) strippedCopy(c) ?? c];
      final creates = [for (final c in w.creates) strippedCopy(c) ?? c];
      GymLaidOver? over;
      if (w.over case final was?) {
        final mine = strippedEntry(was.mine);
        final held = strippedEntry(was.held);
        final laid = strippedCopy(was.laid);
        if (mine != null || held != null || laid != null) {
          over = GymLaidOver(
            mine: mine ?? was.mine,
            held: held ?? was.held,
            laid: laid ?? was.laid,
          );
        }
      }
      if (row == null &&
          base == null &&
          over == null &&
          listEquals(sent, w.sent) &&
          listEquals(creates, w.creates)) {
        return null;
      }
      return w._with(
        row: row,
        base: base,
        sent: sent,
        creates: creates,
        over: over,
        notice: w.notice,
      );
    }

    final wipesAtEntry = wipes;
    for (final id in rowsById.keys.toList()) {
      // Signed out between two writes: the rest are the departed account's.
      if (wipesAtEntry != wipes) return;
      await changeRow(id, (w) => w == null ? null : strippedEntry(w));
    }
  }

  /// Delete a workout. A workout that was never sent (pendingCreate)
  /// disappears immediately; a synced or pendingUpdate workout becomes a
  /// pendingDelete tombstone so the next sync issues the server DELETE.
  ///
  /// It goes to Recently deleted when it is sent, unless [promise] or the
  /// switch is off (decisions § 3226).
  Future<void> deleteLocal(String id,
      {DeletePromise promise = DeletePromise.none}) async {
    await deleteRow(
      id,
      (existing) => StoredGymWorkout(
        row: existing.row,
        sets: existing.sets,
        syncState: SyncState.pendingDelete,
      ),
      promise: promise,
    );
    _dropOlderSetsOf(id);
  }

  /// Read the account's workouts with [fetch] and take them as
  /// [replaceFromServer] does. A workout held here that a full page left out is
  /// asked about with [ask], by id: one moved to an earlier date is on the
  /// account still (decisions § 3545). Answers the page, or null when the store
  /// was emptied by a sign-out meanwhile and nothing was taken.
  ///
  /// The deletes the account is owed are queued first ([carryOutDiscards]), so
  /// no screen that refreshes shows a deleted workout again.
  Future<
      List<
          ({
            Map<String, dynamic> workout,
            List<Map<String, dynamic>> sets,
          })>?> refreshFromServer(
    Future<
                List<
                    ({
                      Map<String, dynamic> workout,
                      List<Map<String, dynamic>> sets,
                    })>>
            Function()
        fetch, {
    required ApiClient api,
    int? fetchLimit,
    required Future<List<GymServerWorkout>> Function(List<String> ids) ask,
  }) async {
    var queued = false;
    Future<({List<GymServerWorkout> page, AskedRows<GymServerWorkout>? asked})>
        read() async {
      queued = await carryOutDiscards(api);
      final page = await fetch();
      if (fetchLimit == null || page.length < fetchLimit) {
        return (page: page, asked: null);
      }
      final inPage = {for (final w in page) w.workout['id']};
      final start = _oldestOf(page);
      return (
        page: page,
        asked: await askAbout(
          [
            for (final w in rowsById.values)
              if (w.syncState == SyncState.synced &&
                  !inPage.contains(w.id) &&
                  !outsideFetchWindow(w.startedAt, start, null))
                w.id,
          ],
          ask,
        ),
      );
    }

    final fresh = await refreshWith(
      read,
      (fresh) => replaceFromServer(fresh.page,
          fetchLimit: fetchLimit, asked: fresh.asked),
    );
    if (queued) {
      unawaited(syncWithServer(api).then<void>((_) {}, onError: (Object e) {
        debugPrint('$debugLabel: deletes owed not sent: $e');
      }));
    }
    return fresh?.page;
  }

  static DateTime? _oldestOf(List<GymServerWorkout> page) {
    DateTime? oldest;
    for (final w in page) {
      final ts = parseServerTimestamp(w.workout['started_at']);
      if (ts != null && (oldest == null || ts.isBefore(oldest))) oldest = ts;
    }
    return oldest;
  }

  /// Replace the in-memory state from a fresh server fetch (workout rows
  /// each paired with their sets). Pending-* workouts are preserved as-is
  /// — only `synced` rows are overwritten so an offline edit isn't
  /// clobbered by the server's older copy.
  ///
  /// The hydrating surfaces fetch only the newest N workouts
  /// (`fetchGymWorkoutsWithSets(limit:)`), so pass that limit as [fetchLimit].
  /// When the returned page is full (>= limit) there may be OLDER workouts the
  /// fetch couldn't see; their lower bound is the oldest `started_at` returned.
  /// A synced workout older than that bound is preserved (its absence is
  /// "outside the fetch window", not a server-side deletion) so opening the gym
  /// screen can't silently wipe synced history beyond the newest [fetchLimit].
  /// With no [fetchLimit] / window this is a full replace — correct only when
  /// the caller fetched the COMPLETE set.
  ///
  /// [asked] is what the server said of the workouts a full page left out: only
  /// one it was asked about and no longer has goes.
  ///
  /// Rows, mark and files change in one turn of the write chain, so nothing
  /// queued before or after can land between them (decisions § 3430). The app
  /// goes through [refreshFromServer], which also covers a sign-out while the
  /// fetch was out.
  @visibleForTesting
  Future<void> replaceFromServer(
    List<({Map<String, dynamic> workout, List<Map<String, dynamic>> sets})>
        serverWorkouts, {
    DateTime? windowStart,
    DateTime? windowEnd,
    int? fetchLimit,
    AskedRows<GymServerWorkout>? asked,
  }) async {
    requireInitialised('replaceFromServer');
    final wipesBefore = wipes;
    await serialiseStoreWrite(dir!.path, () async {
      if (wipesBefore != wipes || answerOvertaken) return;
      await _takePage(
          serverWorkouts, windowStart, windowEnd, fetchLimit, asked);
      notifyListeners();
      await rereadPeers();
    });
  }

  Future<void> _takePage(
    List<({Map<String, dynamic> workout, List<Map<String, dynamic>> sets})>
        serverWorkouts,
    DateTime? windowStart,
    DateTime? windowEnd,
    int? fetchLimit,
    AskedRows<GymServerWorkout>? asked,
  ) async {
    final fullPage = fetchLimit != null && serverWorkouts.length >= fetchLimit;
    final everything = windowStart == null && windowEnd == null && !fullPage;
    DateTime? oldest;
    if (windowStart == null && fullPage) {
      windowStart = oldest = _oldestOf(serverWorkouts);
    }
    // A workout the page holds is taken from it, however far back the copy held
    // here is dated.
    final inPage = {for (final w in serverWorkouts) w.workout['id']};
    final preserved = <String, StoredGymWorkout>{};
    final syncedLocal = <String, StoredGymWorkout>{};
    for (final entry in rowsById.entries) {
      if (entry.value.syncState != SyncState.synced) {
        preserved[entry.key] = entry.value;
      } else if (!inPage.contains(entry.key) &&
          (outsideFetchWindow(entry.value.startedAt, windowStart, windowEnd) ||
              (asked != null && !asked.ids.contains(entry.key)))) {
        preserved[entry.key] = entry.value;
      } else {
        syncedLocal[entry.key] = entry.value;
      }
    }
    final next = <String, StoredGymWorkout>{};
    for (final w in [...serverWorkouts, ...?asked?.rows]) {
      final id = w.workout['id'] as String;
      if (preserved.containsKey(id)) {
        next[id] = preserved.remove(id)!;
        continue;
      }
      // Newer-wins: keep the local synced copy when its modification clock
      // is strictly ahead of the server's, so a stale server fetch can't
      // clobber a more-recent already-pushed edit. Mirrors
      // LocalRunStore.saveFromRemote's guard.
      final local = syncedLocal[id];
      final serverTs = parseServerTimestamp(w.workout['last_modified_at']);
      if (local != null &&
          serverTs != null &&
          local.lastModifiedAt.isAfter(serverTs)) {
        next[id] = local;
      } else {
        // Build the synced row's clock from the server's last_modified_at
        // (not wall-clock now) so the next refresh's newer-wins compares
        // like-for-like.
        next[id] = StoredGymWorkout(
          row: w.workout,
          sets: w.sets.map((s) => Map<String, dynamic>.from(s)).toList(),
          syncState: SyncState.synced,
          notice: local?.notice,
          lastModifiedAt: serverTs,
        );
      }
    }
    installAnswer(next, preserved, whole: everything);
    _dropDepartedOlder();
    // A full page: there may be more behind it. This page's bound, not the
    // first one seen: workouts added elsewhere since can lie between the two
    // and in neither page. On disk ahead of the rows, so a crash in between
    // leaves the cautious answer.
    // An answer older than one another store has taken says nothing of it.
    if (answerOutdated) return rewriteAll();
    if (oldest != null) {
      _takeOlderBound(oldest);
      await _saveOlderMark();
    }
    if (everything) _takeOlderBound(null);
    try {
      await rewriteAll();
    } finally {
      // Goes down only behind the rows it is true of. After a rewrite that
      // threw too, to take away an older one.
      if (everything) await _saveOlderMark(afterRows: true);
    }
  }

  /// Read workout [id] from the server and make this phone's copy match: shown
  /// when it is there, dropped when it is not. For one the server has just
  /// changed, which the newest hundred of a refresh may not reach. Unsent work
  /// on it stays. Answers whether the workout is there, or null when [mayWrite]
  /// said no after the read (another account signed in meanwhile).
  Future<bool?> pullOne(
    ApiClient api,
    String id, {
    required bool Function() mayWrite,
  }) async {
    final mark = accountMark();
    final found = await api.fetchGymWorkoutWithSets(id);
    if (!mayWrite()) return null;
    if (found == null) {
      await dropGone(id);
      return false;
    }
    final row = found.workout.toJson();
    await installRestored(
      StoredGymWorkout(
        row: row,
        sets: [for (final s in found.sets) s.toJson()],
        syncState: SyncState.synced,
        lastModifiedAt: storedClockOrEpoch(row['last_modified_at']),
      ),
      mark: mark,
    );
    return true;
  }

  /// A create sent before may have landed with its answer lost. An edit made
  /// here since goes up as one; with none, the workout is left as the account
  /// has it and this copy takes that version (decisions § 3396).
  ///
  /// One deleted elsewhere meanwhile is in Recently deleted, and this copy goes
  /// too. An edit made here since exists nowhere else, so that one is restored
  /// and given the edit (decisions § 3408).
  @override
  Future<void> pushCreate(ApiClient api, StoredGymWorkout first) async {
    final earlier = first.creates;
    // A restore made signed out, not sent yet and not on the account. Only this
    // first send may pass the hour a delete holds the id for (decisions
    // § 3545): it is noted before it goes, so sending it again is a first save
    // like any other, which a delete made since then stops.
    final restoring = first.restored && earlier.isEmpty;
    if (restoring) {
      final held = (await api.saveGymWorkoutEdit(first.id, seen: null)).copy;
      if (held != null) return _pushRestored(api, first, held);
    }
    // Sent before as it stands: the same save again.
    final again =
        earlier.where((c) => c.version == _stampOf(first)).firstOrNull;
    if (again != null) {
      try {
        return await _pushCreate(api, first, earlier, saveId: again.saveId);
      } on PostgrestException catch (e) {
        if (again.saveId == null || e.code != _noSuchFunction) rethrow;
        final creates = [
          for (final c in earlier) identical(c, again) ? c.sentAs(null) : c,
        ];
        final noted = await _noteCreates(first, creates);
        if (noted == null) return;
        await _pushCreate(api, noted, creates);
        return markSynced(noted);
      }
    }
    // By an app version that kept no record of what it sent, where this one
    // alone would be taken for the one stored.
    if (earlier.isEmpty &&
        !restoring &&
        (first.editedSinceSent || first.base != null)) {
      return _pushCreate(api, first, earlier);
    }
    // One sent before has no answer: with no signal this read fails, so no
    // other is noted as sent.
    if (earlier.isNotEmpty) {
      final held = (await api.saveGymWorkoutEdit(first.id, seen: null)).copy;
      if (held != null) return _pushEdit(api, first, first.notice);
    }
    var mine = first;
    // A backup's copy may go in by its row alone, which notes no id.
    for (final saveId in [if (!restoring) OfflineSyncStore.newUuid(), null]) {
      final noted = await _noteCreates(mine, [
        ...earlier,
        GymWorkoutCopy(
          row: mine.row,
          sets: mine.sets,
          version: _stampOf(mine),
          saveId: saveId,
        ),
      ]);
      if (noted == null) return;
      mine = noted;
      try {
        await _pushCreate(api, mine, earlier,
            restoring: restoring, saveId: saveId);
      } on PostgrestException catch (e) {
        // A database that notes no first save refused this one unread, so it
        // goes again as one nobody can ask about.
        if (saveId == null || e.code != _noSuchFunction) rethrow;
        continue;
      }
      return markSynced(mine);
    }
  }

  static const _noSuchFunction = 'PGRST202';

  /// [first] came from a backup and the account has it, as [held]. Its sets go
  /// up only when the account has none at that very version; at a later one they
  /// were taken away there, and [ApiClient.createGymWorkout] would put them
  /// back (decisions § 3464).
  Future<void> _pushRestored(
    ApiClient api,
    StoredGymWorkout first,
    GymWorkoutCopy held,
  ) async {
    final was = first.base ?? first.copy;
    final from = first.base == null
        ? first.lastModifiedAt
        : parseServerTimestamp(first.base!.version);
    final at = parseServerTimestamp(held.version);
    var now = held;
    if (held.sets.isEmpty &&
        was.sets.isNotEmpty &&
        at != null &&
        from != null &&
        at.isAtSameMomentAs(from)) {
      final answer = await fillGymSets(api, first.id,
          version: held.version!, sets: was.sets);
      now = answer.copy ??
          (throw StateError('gym workout ${first.id} was deleted meanwhile'));
    }
    final made = parseServerTimestamp(first.row['created_at']);
    if (!first._asMade ||
        (made != null &&
            at != null &&
            at.isAtSameMomentAs(made) &&
            !at.isAtSameMomentAs(first.lastModifiedAt))) {
      return _pushEdit(api, first, first.notice);
    }
    return _settle(first, now, first.notice);
  }

  /// Stores that [mine] is about to go as a first save, the last of [creates].
  /// An edit made here meanwhile stays; null when it was deleted here or the
  /// account left.
  Future<StoredGymWorkout?> _noteCreates(
    StoredGymWorkout mine,
    List<GymWorkoutCopy> creates,
  ) async {
    final asSent = mine._with(creates: creates, notice: mine.notice);
    final stored = await changeRow(mine.id, (existing) {
      if (existing == null || existing.isTombstone) return null;
      return identical(existing, mine)
          ? asSent
          : existing._with(creates: creates, notice: existing.notice);
    });
    return stored == null ? null : asSent;
  }

  static String _stampOf(StoredGymWorkout w) =>
      w.lastModifiedAt.toIso8601String();

  /// [earlier] are the first saves sent before this one. This one is not among
  /// what the account may have: its answer says whether it was taken.
  Future<void> _pushCreate(
    ApiClient api,
    StoredGymWorkout stored,
    List<GymWorkoutCopy> earlier, {
    bool restoring = false,
    String? saveId,
  }) async {
    final GymWorkoutRow landed;
    try {
      landed = restoring
          ? await _createRestored(api, stored)
          : await _create(api, stored, saveId: saveId);
    } on GymWorkoutInTrashException {
      if (!stored.editedSinceSent) {
        // The first save may have been cut short before its sets, which the
        // deleted copy then lacks (decisions § 3420).
        // A backup's copy, not sent before, was never cut short.
        if (stored.sets.isNotEmpty &&
            !(stored.restored && earlier.isEmpty) &&
            !await api.addSetsToTrashedGymWorkout(stored.id, stored.sets)) {
          rethrow;
        }
        return dropIfUnchanged(stored);
      }
      if (!await api.restoreTrashedGymWorkout(stored.id)) rethrow;
      return _pushEdit(api, stored, GymWorkoutNotice.broughtBack,
          creates: earlier);
    } on GymWorkoutNotSavedException {
      // Discarded elsewhere with no copy kept: only what was logged here since
      // the first save went out is a reason to bring it back. It stays one when
      // this version was sent before and the signal dropped.
      if (restoring ||
          !stored.editedSinceSent ||
          (earlier.isNotEmpty &&
              earlier.first.version == _stampOf(stored))) {
        rethrow;
      }
      return _pushEdit(api, stored, GymWorkoutNotice.broughtBack,
          creates: earlier);
    }
    final version = landed.lastModifiedAt;
    if (version.isAtSameMomentAs(stored.lastModifiedAt)) {
      // An app from before save ids was cut short between the workout and its
      // sets. One whose sets were taken away since has another version.
      if (saveId != null && landed.setCount == 0 && stored.sets.isNotEmpty) {
        final answer = await fillGymSets(api, stored.id,
            version: _stampOf(stored), sets: stored.sets);
        return _settle(
          stored,
          answer.copy ??
              (throw StateError(
                  'gym workout ${stored.id} was deleted meanwhile')),
          stored.notice,
        );
      }
      return;
    }
    // Still the version first made here: an edit kept by an app version that
    // did not record it.
    final asMade = parseServerTimestamp(stored.row['created_at']);
    if (stored.editedSinceSent ||
        (asMade != null && version.isAtSameMomentAs(asMade))) {
      return _pushEdit(api, stored, stored.notice, creates: earlier);
    }
    await _takeAccountCopy(api, stored);
  }

  /// For a backup's copy, and for an edit of a workout deleted elsewhere.
  /// Refused with nothing in Recently deleted to say why, the row goes the way
  /// a restore made signed in sends it, and the first save then finds it there
  /// and gives it its sets.
  static Future<GymWorkoutRow> _createRestored(
      ApiClient api, StoredGymWorkout stored) async {
    try {
      return await _create(api, stored);
    } on GymWorkoutNotSavedException {
      await api.upsertGymWorkoutRowRaw(
          {...stored.row, 'last_modified_at': _stampOf(stored)});
      return _create(api, stored);
    }
  }

  static Future<GymWorkoutRow> _create(
    ApiClient api,
    StoredGymWorkout stored, {
    String? saveId,
  }) =>
      api.createGymWorkout(
        id: stored.id,
        title: stored.row['title'] as String?,
        startedAt: stored.startedAt ?? DateTime.now().toUtc(),
        durationS: (stored.row['duration_s'] as num?)?.toInt(),
        notes: stored.row['notes'] as String?,
        isPublic: (stored.row['is_public'] as bool?) ?? false,
        lastModifiedAt: stored.lastModifiedAt,
        metadata: _metadataOf(stored),
        sets: _mapsToSets(stored.sets),
        saveId: saveId,
      );

  @override
  StoredGymWorkout laidOverSent(StoredGymWorkout left, StoredGymWorkout sent) =>
      StoredGymWorkout(
        row: left.row,
        sets: left.sets,
        syncState: left.syncState,
        editedSinceSent: true,
        base: left.base ??
            (sent.syncState == SyncState.synced ? sent.copy : sent.base),
        sent: left.sent,
        creates: left.creates.isEmpty ? sent.creates : left.creates,
        over: left.over,
        restored: left.restored,
        notice: left.notice,
        lastModifiedAt: left.lastModifiedAt,
      );

  /// The push may have stored the account's version already.
  @override
  Future<void> markSynced(StoredGymWorkout pushed) async {
    if (rowsById[pushed.id]?.syncState == SyncState.synced) return;
    await super.markSynced(pushed);
  }

  /// Put the account's version of [sent] in its place. False when it is not
  /// there, or when [sent] was edited meanwhile: the edit stays pending.
  Future<bool> _takeAccountCopy(ApiClient api, StoredGymWorkout sent) async {
    final found = await api.fetchGymWorkoutWithSets(sent.id);
    if (found == null) return false;
    final row = found.workout.toJson();
    final taken = await changeRow(
      sent.id,
      (existing) => identical(existing, sent)
          ? StoredGymWorkout(
              row: row,
              sets: [for (final s in found.sets) s.toJson()],
              syncState: SyncState.synced,
              lastModifiedAt: storedClockOrEpoch(row['last_modified_at']),
            )
          : null,
    );
    return taken != null;
  }

  static Map<String, dynamic>? _metadataOf(StoredGymWorkout stored) {
    final m = stored.row['metadata'];
    return m is Map ? Map<String, dynamic>.from(m) : null;
  }

  /// Send [stored] over the version it was made on. When the account holds
  /// another, made on another device, only this phone's changes are laid over
  /// it and that is sent, itself checked the same way (decisions § 3420).
  @override
  Future<void> pushUpdate(ApiClient api, StoredGymWorkout stored) =>
      _pushEdit(api, stored, stored.notice);

  /// The answer to a save can be lost, so what is sent is stored first, with
  /// the version it is sent over: this phone's copy is from then on an edit of
  /// that version, and the next push reads the account before it sends. Each
  /// carries an id, so that read says which of them the account has (decisions
  /// § 3533).
  Future<void> _pushEdit(
    ApiClient api,
    StoredGymWorkout stored,
    GymWorkoutNotice? notice, {
    List<GymWorkoutCopy>? creates,
  }) async {
    var mine = stored;
    var made = creates ?? stored.creates;
    final start = stored.base;
    // Also read first when this edit takes a set away: were its answer lost, a
    // set another device logs like it could not be told from the one taken.
    var held = start == null ||
            stored.over != null ||
            made.isNotEmpty ||
            stored.sent.isNotEmpty ||
            takesFromGymSets(start.sets, stored.sets)
        ? null
        : start;
    Set<String>? landed;
    var takesIds = true;
    List<String> idsOf(List<GymWorkoutCopy> sent) =>
        [for (final c in sent) ?c.saveId];
    for (var tries = 0; tries < 8; tries++) {
      if (held == null) {
        final read = await api.saveGymWorkoutEdit(stored.id,
            seen: null,
            unanswered: [
              ...idsOf([...made, ...mine.sent]),
              ...?mine.over?.asked,
            ]);
        held = read.copy;
        landed = read.landed;
        if (held != null) takesIds = landed != null;
        if (held == null) {
          final base = mine.base;
          // What was laid on a guess may hold sets the account never had.
          if (base != null &&
              mine.over == null &&
              _nothingToKeep(base, mine.copy)) {
            return dropIfUnchanged(mine);
          }
          notice = GymWorkoutNotice.broughtBack;
          if (await api.restoreTrashedGymWorkout(stored.id)) continue;
          // Discarded there within the hour, its id refuses a first save: this
          // edit is wanted all the same.
          final made = await _createRestored(api, mine);
          return _settle(
            mine,
            GymWorkoutCopy(
              row: made.toJson(),
              sets: mine.sets,
              version: made.toJson()['last_modified_at'] as String?,
            ),
            notice,
          );
        }
      }
      if (mine.over != null) {
        final was = mine;
        final settled = _resolved(was, landed);
        final taken = await changeRow(was.id,
            (existing) => identical(existing, was) ? settled : null);
        // Changed here while the account was read: the next drain has it.
        if (taken == null) return;
        mine = settled;
        if (mine.notice == GymWorkoutNotice.keptBoth) notice = mine.notice;
      }
      final base = mine.base;
      var next = mine.copy;
      var sent = mine.sent;
      // Nothing stored since the last one went out: it may still arrive.
      final awaited = sent.isNotEmpty && base?.version == held.version;
      if (base == null ||
          made.isNotEmpty ||
          !_sameVersion(base, held)) {
        final before = made.isNotEmpty
            ? landedGymCreate(sent: made, held: held, landed: landed)
            : base == null
                ? null
                : sentGymBase(
                    from: base, sent: sent, held: held, landed: landed);
        final merged = _over(before?.base, mine, held);
        if (merged.keptBoth || (before?.unsure ?? false)) {
          notice = GymWorkoutNotice.keptBoth;
        }
        next = merged.copy;
        sent = made = const [];
      }
      // One still on its way would undo this, so the version is moved past it
      // even when the account already matches.
      if (!awaited && identicalGymWorkout(held, next)) {
        return _settle(mine, held, notice);
      }
      GymWorkoutSaveAnswer? answer;
      while (answer == null) {
        final saveId = takesIds ? OfflineSyncStore.newUuid() : null;
        final noted = await _noteSending(
            mine, next.sentAs(saveId), held, sent, notice);
        if (noted == null) return;
        mine = noted;
        try {
          answer = await api.saveGymWorkoutEdit(
            stored.id,
            seen: held,
            patch: gymWorkoutPatch(held, next),
            sets: identicalGymSets(held.sets, next.sets) ? null : next.sets,
            saveId: saveId,
            unanswered: idsOf(sent),
          );
        } on PostgrestException catch (e) {
          // A database that notes no ids refused this one unread, so it goes
          // again as a save nobody can ask about.
          if (saveId == null || e.code != _noSuchFunction) rethrow;
          takesIds = false;
        }
      }
      if (answer.status == GymWorkoutSaveStatus.saved) {
        return _settle(mine, answer.copy!, notice);
      }
      held = answer.copy;
      landed = answer.landed;
    }
    throw StateError('gym workout ${stored.id} keeps changing');
  }

  /// Older apps stamp the row before they replace its sets.
  static bool _sameVersion(GymWorkoutCopy a, GymWorkoutCopy b) =>
      a.version == b.version && identicalGymSets(a.sets, b.sets);

  /// Stores that [next] is about to go over [held], in place of [mine], and
  /// answers with it as sent. An edit made here meanwhile stays on top of it.
  /// Null when the workout was deleted here or the account left.
  Future<StoredGymWorkout?> _noteSending(
    StoredGymWorkout mine,
    GymWorkoutCopy next,
    GymWorkoutCopy held,
    List<GymWorkoutCopy> sent,
    GymWorkoutNotice? notice,
  ) async {
    StoredGymWorkout over(
      StoredGymWorkout was,
      GymWorkoutCopy copy,
      GymWorkoutNotice? notice,
    ) =>
        StoredGymWorkout(
          row: {...was.row, ...copy.row, 'last_modified_at': was.row['last_modified_at']},
          sets: copy.sets,
          syncState: SyncState.pendingUpdate,
          base: held,
          sent: [...sent, next],
          over: was.over,
          notice: notice,
          lastModifiedAt: was.lastModifiedAt,
        );
    final asSent = over(mine, next, notice);
    final stored = await changeRow(mine.id, (existing) {
      if (existing == null || existing.isTombstone) return null;
      if (identical(existing, mine)) return asSent;
      final merged = mergeGymWorkout(
          base: mine.copy, local: existing.copy, server: next);
      return over(
        existing,
        merged.copy,
        merged.keptBoth ? GymWorkoutNotice.keptBoth : notice,
      );
    });
    return stored == null ? null : asSent;
  }

  /// [stored]'s edit laid over the account's version [held]. An edit with no
  /// record of its start keeps the sets of both only when the account's version
  /// is the later one; an earlier one is most likely what it was made on.
  static GymMerge _over(
    GymWorkoutCopy? base,
    StoredGymWorkout stored,
    GymWorkoutCopy held,
  ) {
    final at = parseServerTimestamp(held.version);
    if (base == null &&
        !(at != null && at.isAfter(stored.lastModifiedAt)) &&
        !(isOpenGymSession(stored.row['metadata']) &&
            !isOpenGymSession(held.row['metadata']))) {
      return (copy: stored.copy, keptBoth: false);
    }
    return _laidOver(base, stored.copy, held);
  }

  /// [mergeGymWorkout], but with no [base] nothing says which side made it
  /// private, so it is public only when both are.
  static GymMerge _laidOver(
    GymWorkoutCopy? base,
    GymWorkoutCopy local,
    GymWorkoutCopy held,
  ) {
    final merged = mergeGymWorkout(base: base, local: local, server: held);
    if (base != null || held.row['is_public'] == true) return merged;
    return (
      copy: GymWorkoutCopy(
        row: {...merged.copy.row, 'is_public': false},
        sets: merged.copy.sets,
        version: merged.copy.version,
      ),
      keptBoth: merged.keptBoth,
    );
  }

  /// An edit that does not bring back a workout deleted elsewhere: only who
  /// may see it changed, or it is a session left open, saving itself with no
  /// set logged since.
  static bool _nothingToKeep(GymWorkoutCopy base, GymWorkoutCopy now) =>
      identicalGymSets(base.sets, now.sets) &&
      (isOpenGymSession(now.row['metadata']) ||
          gymWorkoutPatch(base, now).keys.every((k) => k == 'is_public'));

  /// [sent] is on the account as [held]. An edit made while it was out is now
  /// one made on [held].
  Future<void> _settle(
    StoredGymWorkout sent,
    GymWorkoutCopy held,
    GymWorkoutNotice? notice,
  ) async {
    await changeRow(sent.id, (existing) {
      if (existing == null || existing.isTombstone) return null;
      final synced = StoredGymWorkout(
        row: held.row,
        sets: held.sets,
        syncState: SyncState.synced,
        notice: notice,
        lastModifiedAt: storedClockOrEpoch(held.version),
      );
      if (identical(existing, sent)) return synced;
      final merged = mergeGymWorkout(
          base: sent.copy, local: existing.copy, server: held);
      if (existing.over == null && identicalGymWorkout(held, merged.copy)) {
        return synced;
      }
      return StoredGymWorkout(
        row: {
          ...held.row,
          ...merged.copy.row,
          'last_modified_at': existing.lastModifiedAt.toIso8601String(),
        },
        sets: merged.copy.sets,
        syncState: SyncState.pendingUpdate,
        base: held,
        over: existing.over,
        notice: merged.keptBoth
            ? GymWorkoutNotice.keptBoth
            : notice ?? existing.notice,
        lastModifiedAt: existing.lastModifiedAt,
      );
    });
  }

  /// Discarding a session that was finished on another device leaves the
  /// finished workout: what the runner threw away was the unfinished copy. So
  /// does one remembered over a sign-out ([carryOutDiscards]) and carried on
  /// elsewhere before this reached the account.
  ///
  /// One still open goes for good through [ApiClient.discardGymSession], so a
  /// first save of it still on its way is refused (decisions § 3658).
  @override
  Future<void> pushDelete(ApiClient api, StoredGymWorkout stored) async {
    String? signedIn() => OfflineSyncStore.currentUserIdProvider?.call();
    final owner = signedIn();
    final signOuts = _signOuts;
    final id = stored.id;
    final owed = owner == null ? null : (await GymDiscardsOwed.load(owner))[id];
    // One finished here, deleted, and finished nowhere else is read back from
    // the account as a session still open.
    final open =
        isOpenGymSession(stored.row['metadata']) && (owed?.open ?? true);
    if (open) {
      final held =
          (await api.saveGymWorkoutEdit(id, seen: null)).copy;
      final asOf = owed?.asOf;
      if (held != null &&
          (!isOpenGymSession(held.row['metadata']) ||
              _carriedOn(asOf, stored.row, held))) {
        await changeRow(
          stored.id,
          (existing) => identical(existing, stored)
              ? StoredGymWorkout(
                  row: held.row,
                  sets: held.sets,
                  syncState: SyncState.synced,
                  lastModifiedAt: storedClockOrEpoch(held.version),
                )
              : null,
        );
        if (owner != null) await GymDiscardsOwed.forget(owner, stored.id);
        return;
      }
    }
    if (signedIn() != owner) {
      throw StateError('signed out before the delete of $id was sent');
    }
    final TrashMove answer;
    try {
      answer = await sendDelete(
        api,
        DeletedItemKind.gymWorkout,
        stored.id,
        promise: deletePromiseOf(stored.id),
        permanently: () => open ? api.discardGymSession(id) : api.deleteGymWorkout(id),
      );
    } on DeleteNotKept {
      // Signed out meanwhile, nobody has been told: it is asked again then.
      if (owner != null && signedIn() == owner && signOuts == _signOuts) {
        await GymDiscardsOwed.forget(owner, id);
      }
      rethrow;
    }
    noteDeleteAnswer(stored.id, answer);
    // Signed out while it was out, the answer may be to nobody's request. Not
    // one from Recently deleted, which answers only who is signed in, and
    // `moved` only to whose workout it is.
    final now = signedIn();
    final taken = switch (answer) {
      TrashMove.moved => true,
      TrashMove.notFound => now == null || now == owner,
      _ => now == owner && signOuts == _signOuts,
    };
    if (!taken) return;
    // Before the wait: the sign-out may be writing down what is owed.
    _deletesAnswered.add(id);
    // Now, or one restored from Recently deleted would be deleted again.
    if (owner != null) await GymDiscardsOwed.forget(owner, stored.id);
  }

  static List<Map<String, dynamic>> gymSetMaps(List<GymSetInput> sets) => [
        for (final s in sets)
          <String, dynamic>{
            'exercise_name': s.exerciseName,
            'reps': s.reps,
            'weight_kg': s.weightKg,
            'rpe': s.rpe,
            'set_type': s.setType,
            'duration_s': s.durationS,
            'exercise_id': s.exerciseId,
          },
      ];

  static List<GymSetInput> _mapsToSets(List<Map<String, dynamic>> sets) => [
        for (final s in sets)
          (
            exerciseName: s['exercise_name'] as String,
            reps: (s['reps'] as num?)?.toInt(),
            weightKg: (s['weight_kg'] as num?)?.toDouble(),
            rpe: (s['rpe'] as num?)?.toDouble(),
            setType: s['set_type'] as String?,
            durationS: (s['duration_s'] as num?)?.toInt(),
            exerciseId: s['exercise_id'] as String?,
          ),
      ];
}
