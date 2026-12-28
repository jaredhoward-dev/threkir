import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'deleted_items.dart';
import 'gym_prs.dart';
import 'offline_sync_store.dart';

/// Sync state for a single routine. Alias of the shared [SyncState] so the
/// store tests + screens keep the `RoutineSyncState` name.
typedef RoutineSyncState = SyncState;

/// One planned set inside a [StoredRoutineExercise] — targets only. A single
/// rep target lives in [targetRepsMin] with [targetRepsMax] null (the
/// canonical single-target rep shape; a range fills both).
class StoredRoutineSet {
  StoredRoutineSet({
    this.id,
    this.setType = 'working',
    this.targetRepsMin,
    this.targetRepsMax,
    this.targetWeightKg,
    this.targetPercent1rm,
    this.targetRpe,
    this.restS,
    this.targetDurationS,
    this.targetDistanceM,
  });

  /// The server's id, or null for a set the server has not numbered yet and
  /// for one cached by an app version from before it was kept. Sent back with
  /// an edit, it keeps the columns this app does not show (tempo).
  final String? id;
  final String setType;
  final int? targetRepsMin;
  final int? targetRepsMax;
  final double? targetWeightKg;
  final double? targetPercent1rm;
  final double? targetRpe;
  final num? restS;
  final int? targetDurationS;
  final double? targetDistanceM;

  StoredRoutineSet withId(String? id) => StoredRoutineSet(
        id: id,
        setType: setType,
        targetRepsMin: targetRepsMin,
        targetRepsMax: targetRepsMax,
        targetWeightKg: targetWeightKg,
        targetPercent1rm: targetPercent1rm,
        targetRpe: targetRpe,
        restS: restS,
        targetDurationS: targetDurationS,
        targetDistanceM: targetDistanceM,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'set_type': setType,
        'target_reps_min': targetRepsMin,
        'target_reps_max': targetRepsMax,
        'target_weight_kg': targetWeightKg,
        'target_percent_1rm': targetPercent1rm,
        'target_rpe': targetRpe,
        'rest_s': restS,
        'target_duration_s': targetDurationS,
        'target_distance_m': targetDistanceM,
      };

  factory StoredRoutineSet.fromJson(Map<String, dynamic> json) =>
      StoredRoutineSet(
        id: json['id'] as String?,
        setType: json['set_type'] as String? ?? 'working',
        targetRepsMin: (json['target_reps_min'] as num?)?.toInt(),
        targetRepsMax: (json['target_reps_max'] as num?)?.toInt(),
        targetWeightKg: (json['target_weight_kg'] as num?)?.toDouble(),
        targetPercent1rm: (json['target_percent_1rm'] as num?)?.toDouble(),
        targetRpe: (json['target_rpe'] as num?)?.toDouble(),
        restS: json['rest_s'] as num?,
        targetDurationS: (json['target_duration_s'] as num?)?.toInt(),
        targetDistanceM: (json['target_distance_m'] as num?)?.toDouble(),
      );
}

/// One planned exercise inside a [StoredRoutine], with its planned sets
/// carried inline (a routine is never partially useful, so the children
/// travel with the parent in one file — same rationale as gym workouts).
class StoredRoutineExercise {
  StoredRoutineExercise({
    this.id,
    required this.exerciseName,
    required this.exerciseKey,
    required this.sets,
    this.supersetGroup,
    this.supersetOrder,
    this.modality = 'weight_reps',
    this.progression = 'none',
    this.progressionParams = const {},
  });

  /// As [StoredRoutineSet.id]; the column kept with it is the exercise's notes.
  final String? id;
  final String exerciseName;
  final String exerciseKey;
  final List<StoredRoutineSet> sets;
  final int? supersetGroup;
  final int? supersetOrder;
  final String modality;
  final String progression;
  final Map<String, dynamic> progressionParams;

  /// The exercises of a routine read from the server, in its order.
  static List<StoredRoutineExercise> fromDetail(
    List<({GymRoutineExerciseRow exercise, List<GymRoutineSetRow> sets})>
        exercises,
  ) =>
      [
        for (final e in exercises)
          StoredRoutineExercise.fromJson({
            ...e.exercise.toJson(),
            'sets': [for (final s in e.sets) s.toJson()],
          }),
      ];

  StoredRoutineExercise withIds(
    String? id,
    String? Function(int setIndex) setId,
  ) =>
      StoredRoutineExercise(
        id: id,
        exerciseName: exerciseName,
        exerciseKey: exerciseKey,
        supersetGroup: supersetGroup,
        supersetOrder: supersetOrder,
        modality: modality,
        progression: progression,
        progressionParams: progressionParams,
        sets: [
          for (var i = 0; i < sets.length; i++) sets[i].withId(setId(i)),
        ],
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'exercise_name': exerciseName,
        'exercise_key': exerciseKey,
        'superset_group': supersetGroup,
        'superset_order': supersetOrder,
        'modality': modality,
        'progression': progression,
        'progression_params': progressionParams,
        'sets': [for (final s in sets) s.toJson()],
      };

  factory StoredRoutineExercise.fromJson(Map<String, dynamic> json) =>
      StoredRoutineExercise(
        id: json['id'] as String?,
        exerciseName: json['exercise_name'] as String? ?? '',
        exerciseKey: json['exercise_key'] as String? ?? '',
        supersetGroup: (json['superset_group'] as num?)?.toInt(),
        supersetOrder: (json['superset_order'] as num?)?.toInt(),
        modality: json['modality'] as String? ?? 'weight_reps',
        progression: json['progression'] as String? ?? 'none',
        progressionParams: json['progression_params'] is Map
            ? Map<String, dynamic>.from(json['progression_params'] as Map)
            : const {},
        sets: ((json['sets'] as List?) ?? const [])
            .map((s) => StoredRoutineSet.fromJson(Map<String, dynamic>.from(s as Map)))
            .toList(),
      );
}

/// Why the server refused an edit made on this phone: someone else saved the
/// routine since ([lastModifiedAt] is the version stored now), or it was
/// deleted ([lastModifiedAt] is null). The edit stays here until the runner
/// chooses.
class RoutineEditConflict {
  const RoutineEditConflict.changed(String this.lastModifiedAt);
  const RoutineEditConflict.gone() : lastModifiedAt = null;

  final String? lastModifiedAt;
  bool get isGone => lastModifiedAt == null;

  Map<String, dynamic> toJson() => {'last_modified_at': lastModifiedAt};

  static RoutineEditConflict? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = json['last_modified_at'];
    return at is String
        ? RoutineEditConflict.changed(at)
        : const RoutineEditConflict.gone();
  }
}

/// Thrown by a push whose routine waits for the runner's choice.
class RoutineEditParked implements Exception {
  const RoutineEditParked(this.routineId);
  final String routineId;
  @override
  String toString() => 'RoutineEditParked($routineId)';
}

/// One stored routine in the [LocalRoutineStore]. Holds the `gym_routines`
/// row shape plus its exercises + their planned sets inline, and the
/// sync-state tag. `exercise_count` is denormalised in the row (client-stamped,
/// non-authoritative — matches the server column).
class StoredRoutine implements SyncEntry {
  StoredRoutine({
    required this.row,
    required this.exercises,
    required this.syncState,
    DateTime? lastModifiedAt,
    this.baseModifiedAt,
    this.conflict,
  }) : lastModifiedAt = lastModifiedAt ?? DateTime.now().toUtc();

  final Map<String, dynamic> row;
  final List<StoredRoutineExercise> exercises;
  @override
  final SyncState syncState;
  @override
  final DateTime lastModifiedAt;

  /// The server version an unsent edit was made on, as the server wrote it;
  /// null when the row holds no edit. The row's own `last_modified_at` is then
  /// the time of the edit.
  final String? baseModifiedAt;

  final RoutineEditConflict? conflict;

  /// The server version this copy came from.
  String? get serverVersion =>
      baseModifiedAt ?? row['last_modified_at'] as String?;

  StoredRoutine _copy({
    Map<String, dynamic>? row,
    required SyncState syncState,
    DateTime? lastModifiedAt,
    required String? baseModifiedAt,
    RoutineEditConflict? conflict,
  }) =>
      StoredRoutine(
        row: row ?? this.row,
        exercises: exercises,
        syncState: syncState,
        lastModifiedAt: lastModifiedAt ?? this.lastModifiedAt,
        baseModifiedAt: baseModifiedAt,
        conflict: conflict,
      );

  @override
  String get id => row['id'] as String;
  @override
  bool get isTombstone => syncState == SyncState.pendingDelete;

  String get title => (row['title'] as String?) ?? '';
  String? get notes => row['notes'] as String?;
  int get exerciseCount => (row['exercise_count'] as num?)?.toInt() ?? 0;

  /// Non-null when this routine is a club-owned template
  /// (`gym_routines.club_id`). Personal routines leave it null. Gates the
  /// publish control + drives the "Club template" badge on the detail screen.
  String? get clubId => row['club_id'] as String?;

  /// True when this personal routine is published to the public library
  /// (`gym_routines.is_public_template`, migration 20270224_001). Drives the
  /// public publish/unpublish toggle + badge on the detail screen.
  bool get isPublicTemplate => (row['is_public_template'] as bool?) ?? false;

  @override
  Map<String, dynamic> toJson() => {
        kLocalStoreVersionKey: kLocalStoreSchemaVersion,
        'row': row,
        'exercises': [for (final e in exercises) e.toJson()],
        'sync_state': syncState.wire,
        'last_modified_at': lastModifiedAt.toIso8601String(),
        if (baseModifiedAt != null) 'base_modified_at': baseModifiedAt,
        if (conflict != null) 'conflict': conflict!.toJson(),
      };

  factory StoredRoutine.fromJson(Map<String, dynamic> json) => StoredRoutine(
        row: Map<String, dynamic>.from(json['row'] as Map),
        exercises: ((json['exercises'] as List?) ?? const [])
            .map((e) =>
                StoredRoutineExercise.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        syncState: syncStateFromWire(json['sync_state'] as String?),
        lastModifiedAt: storedClockOrEpoch(json['last_modified_at']),
        baseModifiedAt: json['base_modified_at'] as String?,
        conflict: RoutineEditConflict.fromJson(json['conflict']),
      );
}

/// Whether two copies hold the same routine, ids and version aside. Numbers
/// are compared to the hundredth the server stores.
bool sameRoutineContent(StoredRoutine a, StoredRoutine b) {
  bool same(Object? x, Object? y) {
    if (x is num && y is num) return (x - y).abs() < 0.0051;
    if (x is List && y is List) {
      if (x.length != y.length) return false;
      for (var i = 0; i < x.length; i++) {
        if (!same(x[i], y[i])) return false;
      }
      return true;
    }
    if (x is Map && y is Map) {
      for (final key in {...x.keys, ...y.keys}) {
        if (key == 'id') continue;
        if (!same(x[key], y[key])) return false;
      }
      return true;
    }
    return x == y;
  }

  return a.title.trim() == b.title.trim() &&
      (a.notes?.trim() ?? '') == (b.notes?.trim() ?? '') &&
      same([for (final e in a.exercises) e.toJson()],
          [for (final e in b.exercises) e.toJson()]);
}

/// Disk-backed store for the user's gym routines (gym_programming.md slice P1).
/// Sibling of [LocalGymStore] / [LocalGearStore] (decisions §73 + §122): one
/// JSON file per routine under `<appDocs>/routines/`, with the routine's
/// exercises + their planned sets carried **inline** (a routine is never
/// partially useful). In-memory `ChangeNotifier` so the library / detail
/// screens refresh on every mutation; sync drained on demand.
///
/// Offline contract:
/// - `createLocal` mints a v4 UUID (the client value becomes the server id —
///   `gym_routines.id` defaults to gen_random_uuid() but accepts a client
///   value, so no temp-id reconciliation), marks the routine pendingCreate,
///   and stores its exercises + planned sets inline.
/// - `deleteLocal` on a synced routine writes a tombstone; on a routine that
///   was never sent (pendingCreate) it just drops the file.
/// - `updateLocal` saves an edit as pendingUpdate with the server version it
///   was made on; an edit of a routine never sent stays part of its create.
/// - `syncWithServer(api)` drains every non-synced routine. An edit goes out
///   through `save_gym_routine`, which refuses it when the routine was saved
///   or deleted elsewhere since. The edit is then kept here with a
///   [RoutineEditConflict] and not sent again until the runner chooses
///   ([keepMine], [loadNewer], [saveAsNew]) (decisions § 3233).
class LocalRoutineStore extends OfflineSyncStore<StoredRoutine> {
  /// Told of each routine the server refused to delete, once it is back in the
  /// store. Static because several screens own an instance over the same files
  /// and any of them may be the one whose sync gets the answer.
  static void Function(StoredRoutine routine)? onDeleteRefused;

  /// Told of each routine whose edit the server refused, once the refusal is
  /// stored. Static for the reason [onDeleteRefused] is.
  static void Function(StoredRoutine routine)? onEditConflict;

  @override
  String get storeSubdir => 'routines';

  @override
  String get debugLabel => 'local_routine_store';

  @override
  StoredRoutine entryFromJson(Map<String, dynamic> json) =>
      StoredRoutine.fromJson(json);

  @override
  String? get summaryTimestampKey => 'last_modified_at';

  @override
  Map<String, dynamic> summaryOf(StoredRoutine entry) => {
        'id': entry.id,
        'sync_state': entry.syncState.wire,
        'last_modified_at': entry.row['last_modified_at'],
        'title': entry.row['title'],
        'exercise_count': entry.exerciseCount,
      };

  @override
  StoredRoutine asSynced(StoredRoutine entry) =>
      entry._copy(syncState: SyncState.synced, baseModifiedAt: null);

  /// Keeps the version an edit was made on: the account may still hold the
  /// routine, and a create alone would leave it there and drop the edit.
  @override
  StoredRoutine asPendingCreate(StoredRoutine entry) => entry._copy(
        syncState: SyncState.pendingCreate,
        baseModifiedAt: entry.baseModifiedAt,
      );

  /// As [updateLocal] makes an edit of a create that was sent: over the version
  /// it had.
  @override
  StoredRoutine laidOverSent(StoredRoutine left, StoredRoutine sent) =>
      left.baseModifiedAt != null
          ? left
          : left._copy(
              syncState: left.syncState,
              baseModifiedAt: sent.serverVersion,
              conflict: left.conflict,
            );

  /// Live routines (excludes tombstones), most-recently-modified first —
  /// the library order, matching web `fetchGymRoutines`.
  List<StoredRoutine> get routines {
    final live = rowsById.values.where((r) => !r.isTombstone).toList();
    live.sort((a, b) => b.lastModifiedAt.compareTo(a.lastModifiedAt));
    return live;
  }

  /// A single live routine by id, or null if missing / a tombstone.
  StoredRoutine? byId(String id) {
    final r = rowsById[id];
    return (r == null || r.isTombstone) ? null : r;
  }

  /// Mint a new UUID and persist a pending-create routine. Blank-named
  /// exercises are dropped (mirroring web `createGymRoutine`). Returns the
  /// stored shape so the caller can navigate to it immediately.
  Future<StoredRoutine> createLocal({
    required AccountMark mark,
    required String title,
    String? notes,
    List<StoredRoutineExercise> exercises = const [],
  }) async {
    final id = OfflineSyncStore.newUuid();
    final now = DateTime.now().toUtc();
    final kept = exercises
        .where((e) => namesAnExercise(e.exerciseName))
        .toList(growable: false);
    final row = <String, dynamic>{
      'id': id,
      'title': title.trim(),
      'notes': notes,
      'periodisation': 'none',
      'exercise_count': kept.length,
      'external_id': null,
      'last_modified_at': now.toIso8601String(),
      'created_at': now.toIso8601String(),
    };
    final stored = StoredRoutine(
      row: row,
      exercises: kept,
      syncState: SyncState.pendingCreate,
      lastModifiedAt: now,
    );
    await addRow(stored, mark);
    return stored;
  }

  /// Save an edit of [opened], the copy the form was filled from. Offline-safe:
  /// it is on disk when this returns, and goes to the server with the next
  /// drain. Null when the routine is being deleted here; nothing is written.
  ///
  /// The version it is sent over is the one the form showed, not whatever a
  /// refresh brought since, or that newer version would be overwritten unseen.
  ///
  /// [mark] is from then too: a form left open across a sign-out saves only
  /// once the same account is signed in again, and throws until then.
  Future<StoredRoutine?> updateLocal(
    StoredRoutine opened, {
    required AccountMark mark,
    required String title,
    String? notes,
    required List<StoredRoutineExercise> exercises,
  }) {
    final kept = exercises
        .where((e) => namesAnExercise(e.exerciseName))
        .toList(growable: false);
    return changeRow(opened.id, (existing) {
      requireMark(mark);
      if (existing != null && existing.isTombstone) return null;
      final now = DateTime.now().toUtc();
      final current = existing ?? opened;
      // A sign-out emptied the phone, which says nothing of the account's copy.
      final putBack = existing == null && !mark.stands;
      final unsent = (putBack ? opened : existing)?.syncState ==
          SyncState.pendingCreate;
      if (putBack && unsent) noteMayBeSent(opened.id);
      final row = {
        ...current.row,
        'title': title.trim(),
        'notes': notes,
        'exercise_count': kept.length,
        'last_modified_at': now.toIso8601String(),
      };
      return StoredRoutine(
        row: row,
        exercises: kept,
        syncState: unsent ? SyncState.pendingCreate : SyncState.pendingUpdate,
        lastModifiedAt: now,
        // A create whose answer was lost may have landed, and been edited
        // elsewhere since; one that never left has no version to be sent over.
        baseModifiedAt: unsent && isOnlyHere(opened.id)
            ? null
            : (sameRoutineContent(current, opened) ? current : opened)
                .serverVersion,
        // A refresh dropped it while the form was open: deleted elsewhere.
        conflict: putBack
            ? opened.conflict
            : existing == null
                ? const RoutineEditConflict.gone()
                : existing.conflict,
      );
    }, mark: mark);
  }

  /// Send this phone's edit over the newer version it was refused for.
  Future<void> keepMine(String id) => changeRow(id, (existing) {
        final newer = existing?.conflict?.lastModifiedAt;
        if (existing == null || newer == null) return null;
        return existing._copy(
          syncState: SyncState.pendingUpdate,
          baseModifiedAt: newer,
        );
      });

  /// Replace this phone's refused edit with the server's version. False when
  /// the routine has been deleted meanwhile: the edit is then kept as such.
  /// Throws, with the edit untouched, when the server cannot be read.
  Future<bool> loadNewer(ApiClient api, String id) async {
    final reader = api.userId;
    final latest = await api.fetchGymRoutineDetail(id);
    if (api.userId != reader) throw StateError('$debugLabel: account changed');
    await changeRow(id, (existing) {
      if (existing?.conflict == null) return null;
      return latest == null
          ? existing!._copy(
              syncState: SyncState.pendingUpdate,
              baseModifiedAt: existing.baseModifiedAt,
              conflict: const RoutineEditConflict.gone(),
            )
          : _fromServer(latest);
    });
    return latest != null;
  }

  /// Keep an edit of a routine deleted elsewhere as a routine of its own.
  /// Written before the old one goes, so nothing between the two loses it.
  Future<StoredRoutine?> saveAsNew(String id) async {
    final mark = accountMark();
    final edited = byId(id);
    if (edited == null) return null;
    final created = await createLocal(
      mark: mark,
      title: edited.title,
      notes: edited.notes,
      exercises: [
        for (final e in edited.exercises) e.withIds(null, (_) => null),
      ],
    );
    await changeRow(
        id, (existing) => existing == null ? null : asSynced(existing));
    await dropGone(id);
    return created;
  }

  /// Reflect a server-side public-library toggle in the local cache. The
  /// `set_gym_routine_public` RPC has already flipped `is_public_template`
  /// server-side; this updates the cached row in place (kept synced — the
  /// server is the source of truth) so the detail screen renders the new
  /// badge/toggle state offline. No-op for an unknown id.
  Future<void> setPublicLocal(String id, bool isPublic) async {
    await changeRow(
      id,
      (existing) => existing?._copy(
        row: {...existing.row, 'is_public_template': isPublic},
        syncState: existing.syncState,
        baseModifiedAt: existing.baseModifiedAt,
        conflict: existing.conflict,
      ),
    );
  }

  /// Delete a routine. A routine that was never sent (pendingCreate)
  /// disappears immediately; a synced routine becomes a pendingDelete
  /// tombstone so the next sync issues the server DELETE (which cascades the
  /// exercises + sets). Logged gym_workouts are untouched.
  ///
  /// It goes to Recently deleted when it is sent, unless [promise] or the
  /// switch is off (decisions § 3226).
  Future<void> deleteLocal(String id,
          {DeletePromise promise = DeletePromise.none}) =>
      deleteRow(
        id,
        (existing) => StoredRoutine(
          row: existing.row,
          exercises: existing.exercises,
          syncState: SyncState.pendingDelete,
          baseModifiedAt: existing.baseModifiedAt,
        ),
        promise: promise,
      );

  /// Install / refresh ONE routine the caller fetched by id, without touching
  /// the rest of the library. [replaceFromServer] is a COMPLETE-snapshot
  /// operation whose prune deletes every routine it wasn't handed, so the
  /// adopt flows — which know about exactly the routine they just cloned —
  /// must come through here instead. A row with unpushed local work, or one
  /// whose local clock is ahead of the server's, is left alone.
  Future<void> upsertFromServer(
    Map<String, dynamic> routine,
    List<StoredRoutineExercise> exercises,
  ) async {
    final id = routine['id'];
    if (id is! String) return;
    final serverTs = parseServerTimestamp(routine['last_modified_at']);
    final mark = accountMark();
    await changeRow(id, (existing) {
      if (existing != null &&
          (existing.syncState != SyncState.synced ||
              (serverTs != null &&
                  existing.lastModifiedAt.isAfter(serverTs)))) {
        return null;
      }
      return StoredRoutine(
        row: routine,
        exercises: exercises,
        syncState: SyncState.synced,
        lastModifiedAt: serverTs,
      );
    }, mark: mark);
  }

  /// Replace the in-memory state from a fresh server fetch (each routine with
  /// its exercises + their planned sets). Pending-* routines are preserved —
  /// only `synced` rows are overwritten so an offline create / delete isn't
  /// clobbered by the server's copy. Newer-wins on the synced copies, mirroring
  /// [LocalGymStore.replaceFromServer].
  ///
  /// The library fetches only the newest N routines
  /// (`fetchGymRoutines(limit:)`), so pass that limit as [fetchLimit]. When the
  /// returned page is full (>= limit) there may be OLDER routines the fetch
  /// couldn't see; their lower bound is the oldest `last_modified_at` returned,
  /// and a synced routine below it is preserved — its absence is "outside the
  /// fetch window", not a server-side deletion. With no [fetchLimit] this is a
  /// full replace — correct only when the caller fetched the COMPLETE set.
  Future<void> replaceFromServer(
    List<({Map<String, dynamic> routine, List<StoredRoutineExercise> exercises})>
        serverRoutines, {
    int? fetchLimit,
  }) async {
    requireInitialised('replaceFromServer');
    await takeAnswer(() => _takePage(serverRoutines, fetchLimit));
  }

  Future<void> _takePage(
    List<({Map<String, dynamic> routine, List<StoredRoutineExercise> exercises})>
        serverRoutines,
    int? fetchLimit,
  ) async {
    DateTime? windowStart;
    if (fetchLimit != null && serverRoutines.length >= fetchLimit) {
      for (final r in serverRoutines) {
        final ts = parseServerTimestamp(r.routine['last_modified_at']);
        if (ts != null && (windowStart == null || ts.isBefore(windowStart))) {
          windowStart = ts;
        }
      }
    }
    // A routine the page holds is taken from it: a change made elsewhere brings
    // one held here from before the bound back into it.
    final inPage = {for (final r in serverRoutines) r.routine['id']};
    final preserved = <String, StoredRoutine>{};
    final syncedLocal = <String, StoredRoutine>{};
    for (final entry in rowsById.entries) {
      if (entry.value.syncState != SyncState.synced) {
        preserved[entry.key] = entry.value;
      } else if (!inPage.contains(entry.key) &&
          outsideFetchWindow(entry.value.lastModifiedAt, windowStart, null)) {
        preserved[entry.key] = entry.value;
      } else {
        syncedLocal[entry.key] = entry.value;
      }
    }
    final next = <String, StoredRoutine>{};
    for (final r in serverRoutines) {
      final id = r.routine['id'] as String;
      if (preserved.containsKey(id)) {
        next[id] = preserved.remove(id)!;
        continue;
      }
      final local = syncedLocal[id];
      final serverTs = parseServerTimestamp(r.routine['last_modified_at']);
      if (local != null &&
          serverTs != null &&
          local.lastModifiedAt.isAfter(serverTs)) {
        next[id] = local;
      } else {
        next[id] = StoredRoutine(
          row: r.routine,
          exercises: r.exercises,
          syncState: SyncState.synced,
          lastModifiedAt: serverTs,
        );
      }
    }
    installAnswer(next, preserved, whole: windowStart == null);
    await rewriteAll();
    notifyListeners();
  }

  static StoredRoutine _fromServer(
    ({
      GymRoutineRow routine,
      List<({GymRoutineExerciseRow exercise, List<GymRoutineSetRow> sets})>
          exercises,
    }) detail,
  ) {
    final row = detail.routine.toJson();
    return StoredRoutine(
      row: row,
      exercises: StoredRoutineExercise.fromDetail(detail.exercises),
      syncState: SyncState.synced,
      lastModifiedAt: storedClockOrEpoch(row['last_modified_at']),
    );
  }

  /// A create sent before may have landed with its answer lost. With no edit
  /// here since, the routine is left as the account has it, and this copy takes
  /// that version (decisions § 3391).
  @override
  Future<void> pushCreate(ApiClient api, StoredRoutine stored) async {
    // An edit since the create was first sent. If that create landed, writing
    // it again would replace whatever was done to the routine since.
    if (stored.baseModifiedAt != null &&
        await _save(api, stored) != GymRoutineSaveStatus.gone) {
      return;
    }
    final landed = await api.createGymRoutine(
      id: stored.id,
      title: stored.title,
      notes: stored.notes,
      lastModifiedAt: stored.lastModifiedAt,
      exercises: _exercisesToInput(stored.exercises),
    );
    if (landed.lastModifiedAt.isAtSameMomentAs(stored.lastModifiedAt)) return;
    final latest = await api.fetchGymRoutineDetail(stored.id);
    if (latest == null) return;
    await changeRow(
      stored.id,
      (existing) => identical(existing, stored) ? _fromServer(latest) : null,
    );
  }

  /// Never a delete and a create: whatever names the routine by id (a class, a
  /// club's Templates tab, a workout's history) has to find it afterwards.
  @override
  Future<void> pushUpdate(ApiClient api, StoredRoutine stored) async {
    if (stored.conflict != null) throw RoutineEditParked(stored.id);
    if (await _save(api, stored) == GymRoutineSaveStatus.gone) {
      await _park(stored, const RoutineEditConflict.gone());
    }
  }

  /// [_save] has already stored the answer of a routine sent through it.
  @override
  Future<void> markSynced(StoredRoutine pushed) async {
    if (rowsById[pushed.id]?.syncState == SyncState.synced) return;
    await super.markSynced(pushed);
  }

  /// Send [stored] over the version it was made on. Answers `gone` with
  /// nothing stored; parks the edit, and throws, when it was changed.
  Future<GymRoutineSaveStatus> _save(
    ApiClient api,
    StoredRoutine stored,
  ) async {
    final base = stored.serverVersion;
    if (base == null) throw StateError('$debugLabel: ${stored.id} has no version');
    final answer = await api.saveGymRoutine(
      id: stored.id,
      expectedLastModifiedAt: base,
      title: stored.title,
      notes: stored.notes,
      exercises: [
        for (final e in await _withServerIds(api, stored, base)) e.toJson(),
      ],
    );
    final version = answer.lastModifiedAt;
    if (answer.status == GymRoutineSaveStatus.gone || version == null) {
      return GymRoutineSaveStatus.gone;
    }
    if (answer.status == GymRoutineSaveStatus.changed) {
      // This phone's own save, if its answer was lost: the routine then holds
      // exactly what is being sent.
      final latest = await api.fetchGymRoutineDetail(stored.id);
      if (latest == null || !sameRoutineContent(_fromServer(latest), stored)) {
        await _park(stored, RoutineEditConflict.changed(version));
      }
    }
    await changeRow(stored.id, (existing) {
      if (existing == null || existing.isTombstone) return null;
      if (!identical(existing, stored)) {
        // Edited again during the push, on top of what was just saved.
        return existing._copy(
          syncState: SyncState.pendingUpdate,
          baseModifiedAt: version,
        );
      }
      return existing._copy(
        row: {...existing.row, 'last_modified_at': version},
        syncState: SyncState.synced,
        lastModifiedAt: storedClockOrEpoch(version),
        baseModifiedAt: null,
      );
    });
    return GymRoutineSaveStatus.saved;
  }

  Future<Never> _park(StoredRoutine sent, RoutineEditConflict conflict) async {
    final parked = await changeRow(
      sent.id,
      (existing) => identical(existing, sent)
          ? sent._copy(
              syncState: SyncState.pendingUpdate,
              baseModifiedAt: sent.serverVersion,
              conflict: conflict,
            )
          : null,
    );
    if (parked != null) {
      try {
        onEditConflict?.call(parked);
      } catch (e) {
        debugPrint('$debugLabel: edit-conflict notice failed: $e');
      }
    }
    throw RoutineEditParked(sent.id);
  }

  /// [stored]'s exercises with the server's ids, for a routine cached without
  /// any: one made on this phone, or read by an app version from before they
  /// were kept. Without them the save would replace every row and drop the
  /// notes and tempo this app cannot show. Matched by lift, then by set order.
  static Future<List<StoredRoutineExercise>> _withServerIds(
    ApiClient api,
    StoredRoutine stored,
    String base,
  ) async {
    if (stored.exercises.any((e) => e.id != null)) return stored.exercises;
    final detail = await api.fetchGymRoutineDetail(stored.id);
    if (detail == null ||
        parseServerTimestamp(base) !=
            storedClockOrEpoch(detail.routine.toJson()['last_modified_at'])) {
      return stored.exercises;
    }
    final left = StoredRoutineExercise.fromDetail(detail.exercises);
    return [
      for (final e in stored.exercises)
        () {
          final i = left.indexWhere((s) => s.exerciseKey == e.exerciseKey);
          if (i < 0) return e;
          final match = left.removeAt(i);
          return e.withIds(
            match.id,
            (n) => n < match.sets.length ? match.sets[n].id : null,
          );
        }(),
    ];
  }

  @override
  Future<void> pushDelete(ApiClient api, StoredRoutine stored) async {
    try {
      final moved = await sendDelete(
        api,
        DeletedItemKind.gymRoutine,
        stored.id,
        promise: deletePromiseOf(stored.id),
        permanently: () => api.deleteGymRoutine(stored.id),
      );
      noteDeleteAnswer(stored.id, moved);
      if (moved == TrashMove.notFound) {
        await api.requireGymRoutineGone(stored.id);
      }
    } on GymRoutineDeleteRefused {
      // Retrying cannot succeed, and the tombstone would hide a routine that
      // still exists, so it comes back as it was.
      final kept = StoredRoutine(
        row: stored.row,
        exercises: stored.exercises,
        syncState: SyncState.synced,
        lastModifiedAt: storedClockOrEpoch(stored.serverVersion),
      );
      await changeRow(
        stored.id,
        (existing) => identical(existing, stored) ? kept : null,
      );
      try {
        onDeleteRefused?.call(kept);
      } catch (e) {
        debugPrint('$debugLabel: delete-refused notice failed: $e');
      }
      rethrow;
    }
  }

  static List<GymRoutineExerciseInput> _exercisesToInput(
          List<StoredRoutineExercise> exercises) =>
      [
        for (final e in exercises)
          (
            exerciseName: e.exerciseName,
            exerciseKey: e.exerciseKey,
            supersetGroup: e.supersetGroup,
            supersetOrder: e.supersetOrder,
            modality: e.modality,
            progression: e.progression,
            progressionParams: e.progressionParams,
            sets: <GymRoutineSetInput>[
              for (final s in e.sets)
                (
                  setType: s.setType,
                  targetRepsMin: s.targetRepsMin,
                  targetRepsMax: s.targetRepsMax,
                  targetWeightKg: s.targetWeightKg,
                  targetPercent1rm: s.targetPercent1rm,
                  targetRpe: s.targetRpe,
                  restS: s.restS,
                  targetDurationS: s.targetDurationS,
                  targetDistanceM: s.targetDistanceM,
                ),
            ],
          ),
      ];
}
