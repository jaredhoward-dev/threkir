import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'deleted_items.dart';
import 'exercise_records.dart' show DatedGymSet;
import 'offline_sync_store.dart';

/// How many workouts the hydrating surfaces ask the server for.
const int kGymFetchLimit = 100;

/// SQLSTATE of the server refusing a session draft saved over a workout that
/// is already logged (`gym_workouts_keep_finished`, decisions § 3273).
const String kGymDraftOverFinishedCode = 'GYFD1';

/// Sync state for a single gym workout. Alias of the shared [SyncState] so the
/// store tests + screens keep the `GymSyncState` name.
typedef GymSyncState = SyncState;

/// Whether [w] is a session plan that was not finished: ended early, or with
/// steps skipped.
bool isPartialSession(StoredGymWorkout w) {
  final meta = w.row['metadata'];
  return meta is Map && meta[MetadataKeys.sessionAdherence] == 'partial';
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
    DateTime? lastModifiedAt,
  }) : lastModifiedAt = lastModifiedAt ?? DateTime.now().toUtc();

  final Map<String, dynamic> row;
  final List<Map<String, dynamic>> sets;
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

  DateTime? get startedAt => parseServerTimestamp(row['started_at']);

  @override
  Map<String, dynamic> toJson() => {
        kLocalStoreVersionKey: kLocalStoreSchemaVersion,
        'row': row,
        'sets': sets,
        'sync_state': syncState.wire,
        'last_modified_at': lastModifiedAt.toIso8601String(),
      };

  factory StoredGymWorkout.fromJson(Map<String, dynamic> json) =>
      StoredGymWorkout(
        row: Map<String, dynamic>.from(json['row'] as Map),
        sets: ((json['sets'] as List?) ?? const [])
            .map((s) => Map<String, dynamic>.from(s as Map))
            .toList(),
        syncState: syncStateFromWire(json['sync_state'] as String?),
        lastModifiedAt: storedClockOrEpoch(json['last_modified_at']),
      );
}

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
        lastModifiedAt: entry.lastModifiedAt,
      );

  @override
  StoredGymWorkout asPendingCreate(StoredGymWorkout entry) => StoredGymWorkout(
        row: entry.row,
        sets: entry.sets,
        syncState: SyncState.pendingCreate,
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
  // it are read once and kept in memory, for the record surfaces only.
  //
  // Whether there is anything behind the store is kept on disk beside the
  // workouts (decisions § 3329): the bound of the last full page, or null once
  // a fetch has brought the whole history.

  List<DatedGymSet>? _olderSets;
  int _olderWipes = 0;
  DateTime? _olderBound;

  /// Loaded over workouts the server sent with no readable mark beside them:
  /// nothing says they are the whole history.
  bool _olderUnread = false;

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
    _olderToken = Object();
    _goneDuringRead.clear();
  }

  /// Sign-out empties the store; what was read beside it goes with it.
  void _dropDepartedOlder() {
    if (_olderWipes == wipes) return;
    _olderWipes = wipes;
    _olderBound = null;
    _olderUnread = false;
    _forgetOlder();
  }

  bool get _holdsSent =>
      rowsById.values.any((w) => w.syncState != SyncState.pendingCreate);

  /// A page came back full, the mark of one could not be read, or the store
  /// holds one: there may be more behind it. Workouts never sent do not count,
  /// being this phone's alone.
  bool get _mayHaveOlder =>
      _olderBound != null ||
      ((_olderUnread || rowsById.length >= kGymFetchLimit) && _holdsSent);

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
      if (!_holdsSent) _olderUnread = false;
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
      _olderBound = bound;
      _olderUnread = false;
    } catch (e) {
      debugPrint('$debugLabel: unreadable older-history mark: $e');
    }
  }

  /// Queue the mark as it stands now. Never throws, and never waits before
  /// queueing: refreshes that overlap must land in the order they were called.
  ///
  /// [afterRows] is for the mark that says the rows just queued are the whole
  /// history, which is false of the disk if one of them was not written. Then,
  /// and when the mark itself cannot be written, the file is removed: a missing
  /// mark reads as possibly partial, a stale one could say everything is here.
  Future<void> _saveOlderMark({bool afterRows = false}) {
    final encoded = jsonEncode(<String, dynamic>{
      kLocalStoreVersionKey: kLocalStoreSchemaVersion,
      _olderBoundKey: _olderBound?.toIso8601String(),
    });
    final file = File('${dir!.path}/$_olderMarkFilename');
    final wipesBefore = wipes;
    return serialiseStoreWrite(dir!.path, () async {
      // Signed out while this waited: the mark is the departed account's.
      if (wipesBefore != wipes) return;
      if (afterRows && !lastRewriteLanded) {
        debugPrint('$debugLabel: a workout was not written, so the history is '
            'not marked complete');
        _removeOlderMark(file);
        return;
      }
      try {
        // Read here, not before queueing: writes ahead of this one, from this
        // store or another over the same files, may change it.
        if (file.existsSync() && file.readAsStringSync() == encoded) return;
        await writeStringAtomic(file, encoded);
      } catch (e) {
        debugPrint('$debugLabel: older-history mark write failed: $e');
        _removeOlderMark(file);
      }
    });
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
    if (olderSetsMissing && !_olderFailed) unawaited(ensureOlderSets(api));
  }

  /// The read of it failed, as opposed to running or not yet started.
  bool get olderSetsFailed => olderSetsMissing && _olderFailed;

  /// Read the older sets unless they are in hand. Does nothing when the store
  /// holds everything. Never throws: [olderSetsFailed] says it did not work.
  Future<void> ensureOlderSets(ApiClient? api) {
    if (!olderSetsMissing) return Future.value();
    if (api == null || api.userId == null) {
      _olderFailed = true;
      return Future.value();
    }
    // Not the oldest one held: a workout logged against a past date can sit
    // far behind the rest, with a gap in front of it.
    final bound = _olderBound ??
        workouts.take(kGymFetchLimit).lastOrNull?.startedAt ??
        DateTime.now();
    return _olderRead ??= _readOlderSets(api, bound);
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
          ),
      ];
    } catch (e) {
      debugPrint('$debugLabel: older sets read failed: $e');
    }
    _dropDepartedOlder();
    // Discarded, or signed out, while it ran: the answer is not wanted.
    if (!identical(mine, _olderToken)) return;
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
      sets: _setsToMaps(sets),
      syncState: SyncState.pendingCreate,
      lastModifiedAt: now,
    );
    await persist(stored);
    return stored;
  }

  /// Patch an existing workout's fields and/or replace its sets. Preserves
  /// `pendingCreate` if the workout hasn't been pushed yet — the next sync
  /// replays the full insert with the merged values + sets.
  Future<void> updateLocal(
    String id, {
    String? title,
    int? durationS,
    String? notes,
    bool? isPublic,
    Map<String, dynamic>? metadata,
    List<GymSetInput>? sets,
  }) async {
    final existing = rowsById[id];
    if (existing == null) return;
    final now = DateTime.now().toUtc();
    final next = Map<String, dynamic>.from(existing.row);
    if (title != null) next['title'] = title;
    if (durationS != null) next['duration_s'] = durationS;
    if (notes != null) next['notes'] = notes;
    if (isPublic != null) next['is_public'] = isPublic;
    if (metadata != null) next['metadata'] = metadata;
    next['last_modified_at'] = now.toIso8601String();
    final stored = StoredGymWorkout(
      row: next,
      sets: sets != null ? _setsToMaps(sets) : existing.sets,
      syncState: existing.syncState == SyncState.pendingCreate
          ? SyncState.pendingCreate
          : SyncState.pendingUpdate,
      lastModifiedAt: now,
    );
    await persist(stored);
  }

  /// Removes `session_checkin` from every stored workout's metadata, after
  /// health-data consent is withdrawn. The server has already erased its
  /// copies, so this is a local repair: sync state and modification clock are
  /// kept, and nothing is queued for upload.
  Future<void> stripSessionCheckins() async {
    final wipesAtEntry = wipes;
    for (final w in rowsById.values.toList()) {
      // Signed out between two writes: the rest are the departed account's.
      if (wipesAtEntry != wipes) return;
      final metadata = w.row['metadata'];
      if (metadata is! Map ||
          !metadata.containsKey(MetadataKeys.sessionCheckin)) {
        continue;
      }
      final next = Map<String, dynamic>.from(w.row)
        ..['metadata'] = (Map<String, dynamic>.from(metadata)
          ..remove(MetadataKeys.sessionCheckin));
      await persist(StoredGymWorkout(
        row: next,
        sets: w.sets,
        syncState: w.syncState,
        lastModifiedAt: w.lastModifiedAt,
      ));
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
  Future<void> replaceFromServer(
    List<({Map<String, dynamic> workout, List<Map<String, dynamic>> sets})>
        serverWorkouts, {
    DateTime? windowStart,
    DateTime? windowEnd,
    int? fetchLimit,
  }) async {
    requireInitialised('replaceFromServer');
    Future<void>? marked;
    final fullPage = fetchLimit != null && serverWorkouts.length >= fetchLimit;
    final everything = windowStart == null && windowEnd == null && !fullPage;
    if (windowStart == null && fullPage) {
      DateTime? oldest;
      for (final w in serverWorkouts) {
        final ts = parseServerTimestamp(w.workout['started_at']);
        if (ts != null && (oldest == null || ts.isBefore(oldest))) oldest = ts;
      }
      windowStart = oldest;
      // A full page: there may be more behind it. This page's bound, not the
      // first one seen: workouts added elsewhere since can lie between the two
      // and in neither page.
      _dropDepartedOlder();
      if (oldest != null) {
        _olderBound = oldest;
        _olderUnread = false;
        // Not awaited here: a wipe already queued must find the rows below
        // in memory to empty, not have them arrive after it. The chain still
        // writes the mark ahead of the rows.
        marked = _saveOlderMark();
      }
    } else if (everything) {
      _dropDepartedOlder();
      _olderBound = null;
      _olderUnread = false;
    }
    final preserved = <String, StoredGymWorkout>{};
    final syncedLocal = <String, StoredGymWorkout>{};
    for (final entry in rowsById.entries) {
      if (entry.value.syncState != SyncState.synced) {
        preserved[entry.key] = entry.value;
      } else if (outsideFetchWindow(
          entry.value.startedAt, windowStart, windowEnd)) {
        preserved[entry.key] = entry.value;
      } else {
        syncedLocal[entry.key] = entry.value;
      }
    }
    rowsById.clear();
    for (final w in serverWorkouts) {
      final id = w.workout['id'] as String;
      if (preserved.containsKey(id)) {
        rowsById[id] = preserved.remove(id)!;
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
        rowsById[id] = local;
      } else {
        // Build the synced row's clock from the server's last_modified_at
        // (not wall-clock now) so the next refresh's newer-wins compares
        // like-for-like.
        rowsById[id] = StoredGymWorkout(
          row: w.workout,
          sets: w.sets.map((s) => Map<String, dynamic>.from(s)).toList(),
          syncState: SyncState.synced,
          lastModifiedAt: serverTs,
        );
      }
    }
    rowsById.addAll(preserved);
    final rewritten = rewriteAll();
    // "This is everything" goes down only behind the rows it is true of, and
    // is queued with them: after an await, a full page that arrived meanwhile
    // would be overwritten by this older answer.
    if (everything) marked = _saveOlderMark(afterRows: true);
    await rewritten;
    await marked;
    notifyListeners();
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
    final found = await api.fetchGymWorkoutWithSets(id);
    if (!mayWrite()) return null;
    if (found == null) {
      await dropGone(id);
      return false;
    }
    final row = found.workout.toJson();
    await installRestored(StoredGymWorkout(
      row: row,
      sets: [for (final s in found.sets) s.toJson()],
      syncState: SyncState.synced,
      lastModifiedAt: storedClockOrEpoch(row['last_modified_at']),
    ));
    return true;
  }

  @override
  Future<void> pushCreate(ApiClient api, StoredGymWorkout stored) =>
      _orKeepFinished(
        api,
        stored,
        () => api.createGymWorkout(
          id: stored.id,
          title: stored.row['title'] as String?,
          startedAt: stored.startedAt ?? DateTime.now().toUtc(),
          durationS: (stored.row['duration_s'] as num?)?.toInt(),
          notes: stored.row['notes'] as String?,
          isPublic: (stored.row['is_public'] as bool?) ?? false,
          lastModifiedAt: stored.lastModifiedAt,
          metadata: _metadataOf(stored),
          sets: _mapsToSets(stored.sets),
        ),
      );

  /// Send [stored] with [push]. When the server refuses it as a session draft
  /// over a workout that was finished first, on another device, the unsent
  /// draft is replaced by the server's finished copy: the push would be
  /// refused on every drain, and the row would stay a session to resume. A
  /// row edited while the push was out is left pending for the next drain.
  Future<void> _orKeepFinished(
    ApiClient api,
    StoredGymWorkout stored,
    Future<void> Function() push,
  ) async {
    try {
      await push();
    } on PostgrestException catch (e) {
      if (e.code != kGymDraftOverFinishedCode) rethrow;
      final found = await api.fetchGymWorkoutWithSets(stored.id);
      if (found == null || !identical(rowsById[stored.id], stored)) rethrow;
      final row = found.workout.toJson();
      await persist(StoredGymWorkout(
        row: row,
        sets: [for (final s in found.sets) s.toJson()],
        syncState: SyncState.synced,
        lastModifiedAt: storedClockOrEpoch(row['last_modified_at']),
      ));
    }
  }

  static Map<String, dynamic>? _metadataOf(StoredGymWorkout stored) {
    final m = stored.row['metadata'];
    return m is Map ? Map<String, dynamic>.from(m) : null;
  }

  @override
  Future<void> pushUpdate(ApiClient api, StoredGymWorkout stored) =>
      _orKeepFinished(
        api,
        stored,
        () => api.updateGymWorkout(
          stored.id,
          title: stored.row['title'] as String?,
          durationS: (stored.row['duration_s'] as num?)?.toInt(),
          notes: stored.row['notes'] as String?,
          isPublic: (stored.row['is_public'] as bool?) ?? false,
          lastModifiedAt: stored.lastModifiedAt,
          metadata: _metadataOf(stored),
          sets: _mapsToSets(stored.sets),
        ),
      );

  @override
  Future<void> pushDelete(ApiClient api, StoredGymWorkout stored) async =>
      noteDeleteAnswer(
        stored.id,
        await sendDelete(
          api,
          DeletedItemKind.gymWorkout,
          stored.id,
          promise: deletePromiseOf(stored.id),
          permanently: () => api.deleteGymWorkout(stored.id),
        ),
      );

  static List<Map<String, dynamic>> _setsToMaps(List<GymSetInput> sets) => [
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
