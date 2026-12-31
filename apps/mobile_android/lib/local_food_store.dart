import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';

import 'deleted_items.dart';
import 'diary_day.dart' show DiaryWindow;
import 'local_activities.dart' show kActivityTimelineLimit;
import 'offline_sync_store.dart';

/// Sync state for a single food-log entry. Alias of the shared [SyncState] so
/// the store tests + nutrition surfaces keep the `FoodSyncState` name.
typedef FoodSyncState = SyncState;

/// One stored entry in the [LocalFoodStore]. Holds the `food_log` row
/// shape plus the sync-state tag.
class StoredFood implements SyncEntry {
  StoredFood({
    required this.row,
    required this.syncState,
    this.cleared = const {},
    this.edited,
    DateTime? lastModifiedAt,
  }) : lastModifiedAt = lastModifiedAt ?? DateTime.now().toUtc();

  final Map<String, dynamic> row;

  /// Columns an edit not yet pushed set to null. The row alone cannot tell the
  /// push an amount the runner removed from one this device never knew.
  final Set<String> cleared;

  /// Columns a pending edit changed, which are all its push may send: the rest
  /// of the row is what this device last read, and may be older than the
  /// server's. Null on an edit kept before this was recorded, which still
  /// pushes the whole row. On a pending create, what was changed after the
  /// create was first sent, and empty when it was only changed before
  /// (decisions § 3396).
  final Set<String>? edited;
  @override
  final SyncState syncState;
  @override
  final DateTime lastModifiedAt;

  @override
  String get id => row['id'] as String;
  @override
  bool get isTombstone => syncState == SyncState.pendingDelete;

  /// Typed domain view of this entry. Lets the nutrition surfaces read
  /// `.entry.itemName` instead of reaching into the raw `row` map.
  FoodEntry get entry => FoodEntry.fromRow(row);

  DateTime? get startedAt => parseServerTimestamp(row['started_at']);

  @override
  Map<String, dynamic> toJson() => {
        kLocalStoreVersionKey: kLocalStoreSchemaVersion,
        'row': row,
        'sync_state': syncState.wire,
        if (cleared.isNotEmpty) 'cleared': cleared.toList(),
        'edited': ?edited?.toList(),
        'last_modified_at': lastModifiedAt.toIso8601String(),
      };

  factory StoredFood.fromJson(Map<String, dynamic> json) => StoredFood(
        row: Map<String, dynamic>.from(json['row'] as Map),
        syncState: syncStateFromWire(json['sync_state'] as String?),
        cleared: {...?(json['cleared'] as List?)?.cast<String>()},
        edited: (json['edited'] as List?)?.cast<String>().toSet(),
        lastModifiedAt: storedClockOrEpoch(json['last_modified_at']),
      );
}

/// Disk-backed store for the user's food log. Mirrors [LocalGearStore]
/// (decisions §73 + §122): one JSON file per entry under `<appDocs>/food/`,
/// in-memory `ChangeNotifier` so screens refresh on every mutation, sync
/// drained on demand (sign-in, connectivity return, manual pull-to-refresh).
/// The per-row sync-state machine lives in [OfflineSyncStore]; this class
/// supplies the food-specific create / update / replace-from-server logic.
///
/// Offline contract:
/// - `createLocal` mints a v4 UUID (the client value becomes the server
///   id — `food_log.id` defaults to gen_random_uuid() but accepts a
///   client value, so no temp-id reconciliation is needed), marks the
///   entry pendingCreate.
/// - `updateLocal` patches fields while preserving pendingCreate (an
///   entry created offline that's edited offline stays pendingCreate; the
///   eventual INSERT carries the latest values).
/// - `deleteLocal` writes a tombstone; on an entry never sent to the server
///   (pendingCreate) it just drops the file.
/// - `syncWithServer(api)` drains every non-synced entry in the order
///   create → update → delete. Failures leave the entry in its pending
///   state for the next drain.
class LocalFoodStore extends OfflineSyncStore<StoredFood> {
  /// The app's one food store, set in `main`. Code with no screen to hand it
  /// one (an answer in Waiting for you, a restore) uses this, so what it sends
  /// and reads is what the diary holds.
  static LocalFoodStore? app;

  @override
  String get storeSubdir => 'food';

  @override
  String get debugLabel => 'local_food_store';

  @override
  StoredFood entryFromJson(Map<String, dynamic> json) =>
      StoredFood.fromJson(json);

  @override
  String? get summaryTimestampKey => 'started_at';

  @override
  Map<String, dynamic> summaryOf(StoredFood entry) => {
        'id': entry.id,
        'sync_state': entry.syncState.wire,
        'started_at': entry.row['started_at'],
        'item_name': entry.row['item_name'],
        'calories': entry.row['calories'],
      };

  @override
  StoredFood asSynced(StoredFood entry) => StoredFood(
        row: entry.row,
        syncState: SyncState.synced,
        lastModifiedAt: entry.lastModifiedAt,
      );

  /// Keeps an edit not yet sent: the account may still hold the entry, and a
  /// create alone would leave it there and drop the edit.
  @override
  StoredFood asPendingCreate(StoredFood entry) => StoredFood(
        row: entry.row,
        syncState: SyncState.pendingCreate,
        cleared: entry.cleared,
        edited: entry.edited ??
            (entry.syncState == SyncState.pendingUpdate
                ? entry.row.keys.toSet()
                : null),
        lastModifiedAt: entry.lastModifiedAt,
      );

  List<Map<String, dynamic>>? _rowsCache;
  int _rowsCacheRevision = -1;

  /// Live entries (excludes tombstones), newest-logged first. Cached against
  /// [storeRevision] so the nutrition screen's repeated per-frame reads (the
  /// day list + the 7-day trend) don't each re-sort the whole food history.
  /// The sort key is parsed once per entry rather than per comparison.
  List<Map<String, dynamic>> get rows {
    if (_rowsCache != null && _rowsCacheRevision == storeRevision) {
      return _rowsCache!;
    }
    final keyed = [
      for (final f in rowsById.values)
        if (!f.isTombstone) (row: f.row, t: f.startedAt),
    ];
    keyed.sort((a, b) {
      final at = a.t;
      final bt = b.t;
      if (at == null || bt == null) return 0;
      return bt.compareTo(at);
    });
    final out = [for (final e in keyed) e.row];
    _rowsCache = out;
    _rowsCacheRevision = storeRevision;
    return out;
  }

  /// Serialised live entries (excludes tombstones) in the
  /// `StoredFood.toJson()` shape, for the backup archive's `food_log.json`.
  List<Map<String, dynamic>> get backupRecords => rowsById.values
      .where((f) => !f.isTombstone)
      .map((f) => f.toJson())
      .toList();

  /// Live entries logged in the half-open day range [from, to),
  /// newest-logged first. The nutrition screen renders a single day.
  List<Map<String, dynamic>> entriesForRange(DateTime from, DateTime to) =>
      rows.where((r) {
        final at = parseServerTimestamp(r['started_at']);
        if (at == null) return false;
        return !at.isBefore(from) && at.isBefore(to);
      }).toList();

  /// Mint a new UUID and persist a pending-create entry. Returns the
  /// stored shape so the caller can render it immediately.
  Future<StoredFood> createLocal({
    required AccountMark mark,
    required DateTime startedAt,
    required String itemName,
    String? mealSlot,
    double? calories,
    double? proteinG,
    double? carbsG,
    double? fatG,
    double? fiberG,
    double? sugarG,
    double? sodiumMg,
    double? saturatedFatG,
    double? cholesterolMg,
    String? productRef,
    bool isEstimate = false,
    bool isPublic = false,
  }) async {
    final id = OfflineSyncStore.newUuid();
    final now = DateTime.now().toUtc();
    final row = <String, dynamic>{
      'id': id,
      'started_at': startedAt.toUtc().toIso8601String(),
      'item_name': itemName,
      'meal_slot': mealSlot,
      'calories': calories,
      'protein_g': proteinG,
      'carbs_g': carbsG,
      'fat_g': fatG,
      'fiber_g': fiberG,
      'sugar_g': sugarG,
      'sodium_mg': sodiumMg,
      'saturated_fat_g': saturatedFatG,
      'cholesterol_mg': cholesterolMg,
      'is_estimate': isEstimate,
      'is_public': isPublic,
      'product_ref': productRef,
      'external_id': null,
      'last_modified_at': now.toIso8601String(),
      'created_at': now.toIso8601String(),
    };
    final stored = StoredFood(
      row: row,
      syncState: SyncState.pendingCreate,
      lastModifiedAt: now,
    );
    await addRow(stored, mark);
    return stored;
  }

  /// Log [source]'s food again as a new entry. The product and the estimate
  /// mark come along because the amounts do. `external_id` names one write and
  /// sharing was a choice about the old entry, so neither is copied.
  Future<StoredFood> logAgain(
    FoodEntry source, {
    required AccountMark mark,
    required DateTime startedAt,
    required String mealSlot,
  }) =>
      createLocal(
        mark: mark,
        startedAt: startedAt,
        itemName: source.itemName,
        mealSlot: mealSlot,
        calories: source.calories,
        proteinG: source.proteinG,
        carbsG: source.carbsG,
        fatG: source.fatG,
        fiberG: source.fiberG,
        sugarG: source.sugarG,
        sodiumMg: source.sodiumMg,
        saturatedFatG: source.saturatedFatG,
        cholesterolMg: source.cholesterolMg,
        productRef: source.productRef,
        isEstimate: source.isEstimate,
      );

  /// Patch an existing entry. A null field keeps its value; a `clear` flag
  /// sets its amount to unknown and wins over a value. Preserves
  /// `pendingCreate` if the entry hasn't been pushed yet — the next sync
  /// replays the full insert with the merged values. Decided when this write's
  /// turn comes, so an edit made as the create leaves knows it was sent.
  /// Answers false, with nothing written, when the entry is not here.
  Future<bool> updateLocal(
    String id, {
    String? itemName,
    String? mealSlot,
    double? calories,
    bool clearCalories = false,
    double? proteinG,
    bool clearProteinG = false,
    double? carbsG,
    bool clearCarbsG = false,
    double? fatG,
    bool clearFatG = false,
    double? fiberG,
    double? sugarG,
    double? sodiumMg,
    double? saturatedFatG,
    double? cholesterolMg,
    bool? isPublic,
  }) async {
    final changed = await changeRow(id, (existing) {
      if (existing == null) return null;
      final now = DateTime.now().toUtc();
      final values = <String, dynamic>{
        'item_name': ?itemName,
        'meal_slot': ?mealSlot,
        'calories': ?calories,
        'protein_g': ?proteinG,
        'carbs_g': ?carbsG,
        'fat_g': ?fatG,
        'fiber_g': ?fiberG,
        'sugar_g': ?sugarG,
        'sodium_mg': ?sodiumMg,
        'saturated_fat_g': ?saturatedFatG,
        'cholesterol_mg': ?cholesterolMg,
        'is_public': ?isPublic,
      };
      final next = {...existing.row, ...values};
      final clearing = {
        if (clearCalories) 'calories',
        if (clearProteinG) 'protein_g',
        if (clearCarbsG) 'carbs_g',
        if (clearFatG) 'fat_g',
      };
      for (final column in clearing) {
        next[column] = null;
      }
      next['last_modified_at'] = now.toIso8601String();
      return StoredFood(
        row: next,
        syncState: existing.syncState == SyncState.pendingCreate
            ? SyncState.pendingCreate
            : SyncState.pendingUpdate,
        cleared: {
          for (final column in {...existing.cleared, ...clearing})
            if (next[column] == null) column,
        },
        edited: switch (existing) {
          StoredFood(syncState: SyncState.synced) => {
              ...values.keys,
              ...clearing,
            },
          StoredFood(syncState: SyncState.pendingUpdate, :final edited?) => {
              ...edited,
              ...values.keys,
              ...clearing,
            },
          StoredFood(syncState: SyncState.pendingCreate, :final edited)
              when !isOnlyHere(id) =>
            {
              // Edited by an app version that did not record which columns.
              ...edited ??
                  (_editedSinceMade(existing)
                      ? existing.row.keys
                      : const <String>{}),
              ...values.keys,
              ...clearing,
            },
          StoredFood(syncState: SyncState.pendingCreate) => const {},
          _ => null,
        },
        lastModifiedAt: now,
      );
    });
    return changed != null;
  }

  static const _editable = [
    'item_name',
    'meal_slot',
    ..._clearable,
    'fiber_g',
    'sugar_g',
    'sodium_mg',
    'saturated_fat_g',
    'cholesterol_mg',
    'is_public',
  ];

  static const _clearable = ['calories', 'protein_g', 'carbs_g', 'fat_g'];

  /// What [left] says otherwise than [sent] is what its push has to send.
  @override
  StoredFood laidOverSent(StoredFood left, StoredFood sent) {
    final changed = {
      for (final column in _editable)
        if (left.row[column] != sent.row[column]) column,
    };
    return StoredFood(
      row: left.row,
      syncState: left.syncState,
      cleared: {
        ...left.cleared,
        for (final column in changed)
          if (_clearable.contains(column) && left.row[column] == null) column,
      },
      edited: {...?left.edited, ...changed},
      lastModifiedAt: left.lastModifiedAt,
    );
  }

  static bool _editedSinceMade(StoredFood entry) {
    final made = parseServerTimestamp(entry.row['created_at']);
    return made == null || !entry.lastModifiedAt.isAtSameMomentAs(made);
  }

  /// Delete an entry. An entry that was never sent (pendingCreate)
  /// disappears immediately; a synced or pendingUpdate entry becomes a
  /// pendingDelete tombstone so the next sync issues the server DELETE.
  ///
  /// It goes to Recently deleted when it is sent, unless [promise] or the
  /// switch is off (decisions § 3226).
  Future<void> deleteLocal(String id,
          {DeletePromise promise = DeletePromise.none}) =>
      deleteRow(
        id,
        (existing) => StoredFood(
          row: existing.row,
          syncState: SyncState.pendingDelete,
        ),
        promise: promise,
      );

  /// Refresh from the server's newest meals, whatever day they are dated. Home
  /// and History read this store, and an entry can be added for any day from
  /// the web or Claude, so a window of days would leave an older one out. The
  /// limit is the timeline's own cap: a meal past it cannot show there.
  Future<void> refreshRecent(ApiClient api) async {
    await refreshWith<
        ({
          List<Map<String, dynamic>> page,
          AskedRows<Map<String, dynamic>>? asked,
        })>(
      () async {
        final page = [
          for (final r
              in await api.fetchRecentFoodLog(limit: kActivityTimelineLimit))
            r.toJson(),
        ];
        if (page.length < kActivityTimelineLimit) {
          return (page: page, asked: null);
        }
        return (
          page: page,
          asked: await _askAboutMissing(
              page, _startOf(page), null, api.fetchFoodLogByIds),
        );
      },
      (fresh) => replaceFromServer(
        fresh.page,
        fetchLimit: kActivityTimelineLimit,
        asked: fresh.asked,
      ),
    );
  }

  /// Refresh from a [read] of the entries dated in its window. One held here
  /// that the window no longer has may only have moved to another day, so it is
  /// asked about by id before it goes (decisions § 3628). Nothing is asked or
  /// taken once [stale] says the answer is no longer wanted. Answers the window
  /// read, or null when a sign-out emptied the store meanwhile.
  Future<DiaryWindow?> refreshDays(
    ApiClient api,
    Future<({List<FoodLogRow> rows, DiaryWindow window})> Function() read, {
    required bool Function() stale,
  }) async {
    final taken = await refreshWith(
      () async {
        final (:rows, :window) = await read();
        final page = [for (final row in rows) row.toJson()];
        return (
          page: page,
          window: window,
          asked: stale()
              ? (ids: <String>{}, rows: <Map<String, dynamic>>[])
              : await _askAboutMissing(
                  page, window.start, window.end, api.fetchFoodLogByIds),
        );
      },
      (fresh) async {
        if (stale()) return;
        await replaceFromServer(
          fresh.page,
          windowStart: fresh.window.start,
          windowEnd: fresh.window.end,
          asked: fresh.asked,
        );
      },
      partial: true,
    );
    return taken?.window;
  }

  /// Asks about the synced entries dated in `[start, end)` that [page], the
  /// server's answer for those dates, does not hold.
  Future<AskedRows<Map<String, dynamic>>> _askAboutMissing(
    List<Map<String, dynamic>> page,
    DateTime? start,
    DateTime? end,
    Future<List<FoodLogRow>> Function(List<String> ids) ask,
  ) {
    final inPage = {for (final row in page) row['id']};
    return askAbout(
      [
        for (final f in rowsById.values)
          if (f.syncState == SyncState.synced &&
              !inPage.contains(f.id) &&
              !outsideFetchWindow(f.startedAt, start, end))
            f.id,
      ],
      (ids) async => [for (final r in await ask(ids)) r.toJson()],
    );
  }

  static DateTime? _startOf(List<Map<String, dynamic>> page) => startOfFullPage(
      [for (final row in page) parseServerTimestamp(row['started_at'])]);

  /// Replace the in-memory state from a fresh `food_log` fetch. Pending-*
  /// entries are preserved as-is — only `synced` rows are overwritten so
  /// an offline edit isn't clobbered by the server's older copy.
  ///
  /// When the fetch was the newest N entries, pass N as [fetchLimit]: a full
  /// page may have older entries behind it, so a synced row older than the page
  /// is kept. When it was WINDOWED (the diary pulls the 7 days ending on the
  /// viewed day), pass that window as `[windowStart, windowEnd)`. A synced
  /// row whose `started_at` falls OUTSIDE the window could not have been
  /// returned by the fetch, so its absence is "outside the window", NOT a
  /// server-side deletion — it is preserved (and its on-disk file kept). Within
  /// the window, an absent synced row is treated as deleted and pruned. With no
  /// window (both null) this is a full replace: every absent synced row is
  /// pruned, the right behaviour only when the caller fetched the COMPLETE set.
  ///
  /// [asked] is what the server said of the rows a full page or a window left
  /// out: only one it was asked about and no longer has goes (decisions § 3545,
  /// § 3628).
  Future<void> replaceFromServer(
    List<Map<String, dynamic>> serverRows, {
    DateTime? windowStart,
    DateTime? windowEnd,
    int? fetchLimit,
    AskedRows<Map<String, dynamic>>? asked,
  }) async {
    requireInitialised('replaceFromServer');
    await takeAnswer(
        () => _takeRows(serverRows, windowStart, windowEnd, fetchLimit, asked));
  }

  Future<void> _takeRows(
    List<Map<String, dynamic>> serverRows,
    DateTime? windowStart,
    DateTime? windowEnd,
    int? fetchLimit,
    AskedRows<Map<String, dynamic>>? asked,
  ) async {
    if (windowStart == null &&
        fetchLimit != null &&
        serverRows.length >= fetchLimit) {
      windowStart = _startOf(serverRows);
    }
    // An entry the answer holds is taken from it, whatever day the copy held
    // here is dated.
    final inPage = {for (final row in serverRows) row['id']};
    final preserved = <String, StoredFood>{};
    final syncedLocal = <String, StoredFood>{};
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
    // Not where the copy here is dated, so its date is wrong whatever its clock
    // says: that is this phone's own, and may run ahead of the server's.
    final elsewhere = {for (final row in asked?.rows ?? const []) row['id']};
    final next = <String, StoredFood>{};
    for (final row in [...serverRows, ...?asked?.rows]) {
      final id = row['id'] as String;
      if (preserved.containsKey(id)) {
        next[id] = preserved.remove(id)!;
        continue;
      }
      // Newer-wins: keep the local synced copy when its modification clock
      // is strictly ahead of the server's, so a stale server fetch can't
      // clobber a more-recent already-pushed edit. Mirrors
      // LocalRunStore.saveFromRemote's guard.
      final local = syncedLocal[id];
      final serverTs = parseServerTimestamp(row['last_modified_at']);
      if (local != null &&
          serverTs != null &&
          !elsewhere.contains(id) &&
          local.lastModifiedAt.isAfter(serverTs)) {
        next[id] = local;
      } else {
        // Build the synced row's clock from the server's last_modified_at
        // (not wall-clock now) so the next refresh's newer-wins compares
        // like-for-like.
        next[id] = StoredFood(
          row: row,
          syncState: SyncState.synced,
          lastModifiedAt: serverTs,
        );
      }
    }
    installAnswer(next, preserved,
        whole: windowStart == null && windowEnd == null);
    await rewriteAll();
    notifyListeners();
  }

  /// A create sent before may have landed with its answer lost. An edit made
  /// here since goes up as one; with none, the entry is left as the account has
  /// it and this copy takes that version (decisions § 3396).
  @override
  Future<void> pushCreate(ApiClient api, StoredFood stored) async {
    final landed = await api.logFood(
      id: stored.id,
      startedAt: stored.startedAt ?? DateTime.now().toUtc(),
      itemName: stored.row['item_name'] as String,
      mealSlot: stored.row['meal_slot'] as String?,
      calories: (stored.row['calories'] as num?)?.toDouble(),
      proteinG: (stored.row['protein_g'] as num?)?.toDouble(),
      carbsG: (stored.row['carbs_g'] as num?)?.toDouble(),
      fatG: (stored.row['fat_g'] as num?)?.toDouble(),
      fiberG: (stored.row['fiber_g'] as num?)?.toDouble(),
      sugarG: (stored.row['sugar_g'] as num?)?.toDouble(),
      sodiumMg: (stored.row['sodium_mg'] as num?)?.toDouble(),
      saturatedFatG: (stored.row['saturated_fat_g'] as num?)?.toDouble(),
      cholesterolMg: (stored.row['cholesterol_mg'] as num?)?.toDouble(),
      isEstimate: stored.entry.isEstimate,
      isPublic: (stored.row['is_public'] as bool?) ?? false,
      productRef: stored.entry.productRef,
      lastModifiedAt: stored.lastModifiedAt,
    );
    final version = landed.lastModifiedAt;
    if (version.isAtSameMomentAs(stored.lastModifiedAt)) return;
    // Still the version first made here: an edit kept by an app version that
    // did not record it.
    final asMade = parseServerTimestamp(stored.row['created_at']);
    if ((stored.edited?.isNotEmpty ?? false) ||
        (asMade != null && version.isAtSameMomentAs(asMade))) {
      return pushUpdate(api, stored);
    }
    await changeRow(
      stored.id,
      (existing) => identical(existing, stored)
          ? StoredFood(
              row: landed.toJson(),
              syncState: SyncState.synced,
              lastModifiedAt: version.toUtc(),
            )
          : null,
    );
  }

  /// The push may have stored the account's version already.
  @override
  Future<void> markSynced(StoredFood pushed) async {
    if (rowsById[pushed.id]?.syncState == SyncState.synced) return;
    await super.markSynced(pushed);
  }

  @override
  Future<void> pushUpdate(ApiClient api, StoredFood stored) {
    final edited = stored.edited;
    dynamic sent(String column) =>
        edited == null || edited.contains(column) ? stored.row[column] : null;
    double? amount(String column) => (sent(column) as num?)?.toDouble();
    return api.updateFoodLog(
      stored.id,
      itemName: sent('item_name') as String?,
      mealSlot: sent('meal_slot') as String?,
      calories: amount('calories'),
      clearCalories: stored.cleared.contains('calories'),
      proteinG: amount('protein_g'),
      clearProteinG: stored.cleared.contains('protein_g'),
      carbsG: amount('carbs_g'),
      clearCarbsG: stored.cleared.contains('carbs_g'),
      fatG: amount('fat_g'),
      clearFatG: stored.cleared.contains('fat_g'),
      fiberG: amount('fiber_g'),
      sugarG: amount('sugar_g'),
      sodiumMg: amount('sodium_mg'),
      saturatedFatG: amount('saturated_fat_g'),
      cholesterolMg: amount('cholesterol_mg'),
      isPublic: sent('is_public') as bool?,
      lastModifiedAt: stored.lastModifiedAt,
    );
  }

  @override
  Future<void> pushDelete(ApiClient api, StoredFood stored) async =>
      noteDeleteAnswer(
        stored.id,
        await sendDelete(
          api,
          DeletedItemKind.food,
          stored.id,
          promise: deletePromiseOf(stored.id),
          permanently: () => api.deleteFoodLog(stored.id),
        ),
      );
}
