import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'imported_run_id.dart' show ImportAccountChanged;
import 'legacy_route_id.dart';
import 'offline_tile_pack.dart' show OfflineTilePackStore;
import 'row_file.dart';

/// A course marker waiting for its route to reach the server. [id] becomes the
/// row's id, so a push whose answer was lost adds nothing twice.
class PendingRouteMarker {
  final String id;
  final String kind;
  final String label;
  final double lat;
  final double lng;
  final Map<String, dynamic> meta;

  const PendingRouteMarker({
    required this.id,
    required this.kind,
    required this.label,
    required this.lat,
    required this.lng,
    this.meta = const {},
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'label': label,
        'lat': lat,
        'lng': lng,
        'meta': meta,
      };

  static PendingRouteMarker? fromJson(Object? json) => switch (json) {
        {
          'id': String id,
          'kind': String kind,
          'label': String label,
          'lat': num lat,
          'lng': num lng,
        } =>
          PendingRouteMarker(
            id: id,
            kind: kind,
            label: label,
            lat: lat.toDouble(),
            lng: lng.toDouble(),
            meta: switch (json['meta']) {
              final Map<String, dynamic> meta => meta,
              _ => const {},
            },
          ),
        _ => null,
      };
}

/// A route's id was another account's on the server, so [owner]'s copy here is
/// kept under [to] instead (decisions § 3435). [copied] once the copy is on
/// disk, [done] once nothing here names [from] for it any more.
class _RouteMove {
  const _RouteMove(this.owner, this.from, this.to,
      {this.copied = false, this.done = false});

  final String owner;
  final String from;
  final String to;
  final bool copied;
  final bool done;

  static _RouteMove? fromJson(Object? json) => switch (json) {
        {
          'owner': String owner,
          'from': String from,
          'to': String to,
          'copied': bool copied,
          'done': bool done,
        } =>
          _RouteMove(owner, from, to, copied: copied, done: done),
        _ => null,
      };

  Map<String, dynamic> toJson() => {
        'owner': owner,
        'from': from,
        'to': to,
        'copied': copied,
        'done': done,
      };
}

/// Persists routes as JSON files on disk.
class LocalRouteStore extends ChangeNotifier {
  /// Nullable so a save / saveBatch / delete that races ahead of
  /// `init()` can throw a meaningful StateError instead of
  /// LateInitializationError, and so a missed-init can be recovered
  /// from via `_ensureDir()` rather than blowing up downstream UI.
  Directory? _dir;
  List<Route> _routes = [];

  /// Sidecar set of route IDs that have been confirmed pushed to the
  /// cloud. Routes whose id is NOT in this set are queued for the
  /// next [SyncService] cycle. Mirrors `LocalRunStore._syncedIds` so
  /// the route-creation flow can save offline (signed-out, network
  /// down, Supabase init failed) and the route is preserved on disk
  /// regardless of cloud success.
  final Set<String> _syncedIds = {};
  static const _syncedIdsFilename = 'synced_route_ids.json';
  File get _syncedIdsFile => File('${_dir!.path}/$_syncedIdsFilename');

  bool _presumptionSettled = true;

  /// Routes called synced only because the list could not be read. Kept on disk
  /// once the list has been written again from that, or the next launch would
  /// take it for the truth (decisions § 3438).
  final Set<String> _presumedSynced = {};
  final Set<String> _presumedCleared = {};
  static const _presumedSyncedFilename = 'presumed_synced_route_ids.json';
  File get _presumedSyncedFile =>
      File('${_dir!.path}/$_presumedSyncedFilename');

  bool syncedOnlyPresumed(String routeId) =>
      _presumedSynced.contains(routeId) && _syncedIds.contains(routeId);

  /// [routeIds] are known to be sent, unsent or gone. [_persistSyncedIds] says
  /// so on disk. False when none was presumed.
  bool _unpresume(Iterable<String> routeIds) {
    final known = _presumedSynced.intersection(routeIds.toSet());
    _presumedSynced.removeAll(known);
    _presumedCleared.addAll(known);
    return known.isNotEmpty;
  }

  /// The server was just seen to hold [routeIds], so what was presumed of them
  /// is true.
  Future<void> confirmPresumed(Iterable<String> routeIds) =>
      _serialised(() async {
        await _settlePresumption();
        final ids = routeIds.where(syncedOnlyPresumed).toList();
        if (!_unpresume(ids)) return;
        await _persistSyncedIds();
        notifyListeners();
      });

  /// Whether the runner saved [routeId] on this phone, rather than it being
  /// pulled. An id since moved to one of the account's own can only be a pull.
  bool savedHere(String routeId) =>
      _choiceKnown.contains(routeId) &&
      !_moves.any((m) => m.copied && m.from == routeId);

  bool _presumedForeign(Route route) {
    final me = _activeOwner;
    return me != null &&
        syncedOnlyPresumed(route.id) &&
        route.userId.isNotEmpty &&
        route.userId != me;
  }

  /// The routes held for the signed-in account that name another owner and are
  /// only presumed sent. `ForeignRowCleanup` settles them.
  Set<String> get presumedForeignIds => {
        for (final r in presumedForeign) r.id,
      };

  /// The same as routes. [routes] does not list all of them.
  List<Route> get presumedForeign => [
        for (final r in _routes)
          if (_visibleToActiveOwner(r.id) && _presumedForeign(r)) r,
      ];

  /// The routes only presumed sent that name nobody and are held for nobody:
  /// built signed out, perhaps by another person who uses this phone
  /// (decisions § 3536).
  List<Route> get presumedNobodys => [
        for (final r in _routes)
          if (_activeOwner != null &&
              syncedOnlyPresumed(r.id) &&
              r.userId.isEmpty &&
              ownerTag(r.id).isEmpty &&
              !_replaced(r.id))
            r,
      ];

  bool get hasPresumedToSettle =>
      presumedForeign.isNotEmpty || presumedNobodys.isNotEmpty;

  /// By account, the routes the server was asked about since launch and could
  /// not place.
  final Map<String, Set<String>> _unplaced = {};

  void noteUnplaced(String owner, Iterable<String> routeIds) {
    _unplaced[owner] = routeIds.toSet();
    notifyListeners();
  }

  /// The routes only the runner can place: [keepUnplaced], [removeUnplaced] or
  /// [leaveUnplaced]. Another person's kept for offline is left out, because
  /// the runner already said why it is here.
  List<Route> get unplacedRoutes {
    final asked = _unplaced[_activeOwner];
    if (asked == null) return const [];
    return [
      for (final r in presumedForeign)
        if (asked.contains(r.id) && !_offlinePinnedIds.contains(r.id)) r,
      for (final r in presumedNobodys)
        if (asked.contains(r.id)) r,
    ];
  }

  /// Whether [route] names another account and nothing says the signed-in one
  /// ever held it. Its name and line may be that person's, so they are not
  /// shown, and it can be neither kept nor removed from here.
  bool mayBeAnothers(Route route) =>
      _undecided(route) && ownerTag(route.id).isEmpty;

  Route? _unplacedFor(String routeId, String? askedBy) {
    requireAccount(askedBy);
    return unplacedRoutes.where((r) => r.id == routeId).firstOrNull;
  }

  /// The runner says [routeId] is theirs: it is queued for its first push, as
  /// a private route of [askedBy], who was shown it. False when it is no
  /// longer theirs to place; throws once another account is signed in.
  Future<bool> keepUnplaced(String routeId, {required String askedBy}) =>
      _serialised(() async {
        final route = _unplacedFor(routeId, askedBy);
        if (route == null || mayBeAnothers(route)) return false;
        await _tagRoutesOwner([routeId], askedBy);
        final mine = _withJson(_privateCopy(route), {'userId': askedBy});
        await writeJsonAtomic(
            _filesIn(await _ensureDir()).of(routeId), _routeRecord(mine));
        _replaceInMemory(mine);
        await _noteChoiceKnown([routeId]);
        await _cancelDeletes([routeId]);
        await _markNeverPushed([routeId]);
        return true;
      });

  /// Remove [routeId] from this phone, which may hold the only copy.
  Future<bool> removeUnplaced(String routeId, {required String askedBy}) =>
      _serialised(() async {
        final route = _unplacedFor(routeId, askedBy);
        if (route == null || mayBeAnothers(route)) return false;
        await _delete(routeId);
        return true;
      });

  /// Hold a route that [mayBeAnothers] for the account it names. It stays on
  /// the phone, and only that account is shown it.
  Future<bool> leaveUnplaced(String routeId, {required String askedBy}) =>
      _serialised(() async {
        final route = _unplacedFor(routeId, askedBy);
        if (route == null || !mayBeAnothers(route)) return false;
        await _tagRoutesOwner([routeId], route.userId);
        return true;
      });

  /// Not the runner's as far as can be told, so neither shown nor sent as
  /// theirs until that is settled.
  bool _undecided(Route route) =>
      _presumedForeign(route) &&
      !savedHere(route.id) &&
      !_offlinePinnedIds.contains(route.id);

  /// Ids this process has deliberately dropped from [_syncedIds] (or
  /// [_offlinePinnedIds]) since its last successful sidecar write. The merge
  /// can't read a removal out of absence — absence equally means "the other
  /// isolate hasn't heard of it yet" — so removals travel explicitly while
  /// additions always win. Mirrors `LocalRunStore._clearedRemoteDeletes`.
  final Set<String> _syncedIdsCleared = {};
  final Set<String> _offlinePinnedCleared = {};

  /// Route ids whose owner tag this process has set or dropped since its last
  /// successful `route_owner_tags.json` write — the same ledger idea, for a
  /// map: only these keys override the on-disk map.
  final Set<String> _ownerTagsTouched = {};

  /// Edits to routes still waiting to reach the server, as `<route id>/<routes
  /// column>`. Separate from [_syncedIds] on purpose: a route absent from that
  /// set has never been pushed and needs an INSERT, while an edit to one the
  /// server holds is an UPDATE of these columns alone. Sharing one flag sent a
  /// starred route back through the insert, which its own row refused forever.
  final Set<String> _pendingEdits = {};
  final Set<String> _pendingEditsCleared = {};
  static const _pendingEditsFilename = 'pending_route_edits.json';
  File get _pendingEditsFile => File('${_dir!.path}/$_pendingEditsFilename');

  /// Never-pushed routes whose visibility and club are known to be the
  /// runner's current choice: saved or published by this build, or never on
  /// the server at all. One that is not here was left unpushed, or wrongly
  /// called synced, by an older build, and may be a route the runner has since
  /// deleted on the web, so [copyToPush] sends it private.
  final Set<String> _choiceKnown = {};
  static const _choiceKnownFilename = 'route_visibility_known.json';
  File get _choiceKnownFile => File('${_dir!.path}/$_choiceKnownFilename');

  /// Course markers read from an imported file, by the route they belong to,
  /// until the server holds that route and takes them. A marker row needs its
  /// route's row, and an import may be made with no signal or signed out.
  final Map<String, List<PendingRouteMarker>> _pendingMarkers = {};
  final Set<String> _pendingMarkersCleared = {};
  static const _pendingMarkersFilename = 'pending_route_markers.json';
  File get _pendingMarkersFile =>
      File('${_dir!.path}/$_pendingMarkersFilename');

  /// Ids deleted from this store since launch and not saved again.
  final Set<String> _deletedIds = {};

  /// Per-device "save for offline" pins. A pinned route is one the
  /// user has explicitly marked to keep on this phone — surfaces a
  /// download_done badge in the routes list, and (forward-looking)
  /// would survive any future LRU eviction the route cache grows.
  /// Local-only: not synced to Supabase. A starred route gates what
  /// shows up on the watch picker; an offline-pinned route gates
  /// what stays on this device.
  final Set<String> _offlinePinnedIds = {};
  static const _offlinePinnedIdsFilename = 'offline_pinned_route_ids.json';
  File get _offlinePinnedIdsFile =>
      File('${_dir!.path}/$_offlinePinnedIdsFilename');

  /// Device-local map of route id → the ACCOUNT that saved it into this
  /// store ('' = saved while signed out). Distinct from `Route.userId`,
  /// which names the route's CREATOR — a bookmarked community route
  /// carries someone else's userId but belongs to whoever bookmarked it.
  /// This is the routes counterpart of the §67 run tag
  /// (`metadata.created_by_user_id`): the store is deliberately NOT wiped
  /// on sign-out (an unsynced route built offline must survive, like an
  /// unsynced run), so the tag is what keeps user A's local library from
  /// rendering for — or sync-pushing under — user B on a shared device
  /// (issue #229). Untagged rows (pre-upgrade files, signed-out saves)
  /// stay visible to every account and are adopted on push, mirroring
  /// the §67 null-owner policy.
  final Map<String, String> _ownerTags = {};
  static const _ownerTagsFilename = 'route_owner_tags.json';
  File get _ownerTagsFile => File('${_dir!.path}/$_ownerTagsFilename');

  /// Route ids whose cloud-side delete failed on the first attempt, mapped
  /// to the user_id who queued the delete. The local copy is kept so the
  /// UI stays consistent with the cloud; [SyncService] drains this queue
  /// on its usual triggers (foreground, connectivity-on, startup) and
  /// removes ids on success. The owner tag, and a null one going under
  /// whoever signs in next, are `docs/architecture/decisions.md § 67`. Runs
  /// keep theirs in a `RunDeleteLog` instead (§ 3160).
  final Map<String, String?> _pendingRemoteDeletes = {};
  static const _pendingRemoteDeletesFilename =
      'pending_remote_route_deletes.json';

  /// The queued deletes of routes that were not known to be on the server. The
  /// id can be another member's there, in a club this account runs, so only a
  /// row of the account's own may go (decisions § 3438).
  final Set<String> _ownRowDeletes = {};

  bool deletesOwnRowOnly(String routeId) =>
      _pendingRemoteDeletes.containsKey(routeId) &&
      _ownRowDeletes.contains(routeId);

  /// Every new id given by [giveNewId], oldest first. One not done is written
  /// before anything else changes, so a stop part way is found and finished.
  List<_RouteMove> _moves = [];
  static const _movesFilename = 'moved_route_ids.json';
  static const _doneMovesKept = 2000;
  File get _movesFile => File('${_dir!.path}/$_movesFilename');

  /// Ids no run may be sent with, as `<owner>/<id>`: a route deleted before it
  /// was sent, and the old id of a deleted one that had been given a new id.
  /// The server may hold another account's route under either, and accept it.
  /// Kept for good, since a run saved on the phone can name one at any time.
  final Set<String> _deletedUnsent = {};
  final Set<String> _deletedUnsentCleared = {};
  static const _deletedUnsentFilename = 'deleted_unsent_route_ids.json';
  File get _deletedUnsentFile => File('${_dir!.path}/$_deletedUnsentFilename');

  Future<void> _persistDeletedUnsent() => _persistIdSetSidecar(
        filename: _deletedUnsentFilename,
        file: _deletedUnsentFile,
        live: _deletedUnsent,
        cleared: _deletedUnsentCleared,
        readDisk: () => _readIdSet(_deletedUnsentFile),
        pruneMissing: false,
      );

  /// Call before [routeIds] go, while it is still known what was sent.
  Future<void> _noteDeletedUnsent(Set<String> routeIds) async {
    final gone = <String>{
      for (final id in routeIds)
        if (_neverPushed(id))
          '${ownerTag(id).isEmpty ? _activeOwner ?? '' : ownerTag(id)}/$id',
    };
    final ids = {...routeIds};
    for (final m in _moves.reversed) {
      if (ids.contains(m.to) && ids.add(m.from)) gone.add('${m.owner}/${m.from}');
    }
    if (_deletedUnsent.containsAll(gone)) return;
    _deletedUnsent.addAll(gone);
    await _persistDeletedUnsent();
  }

  /// Whether the signed-in account deleted [routeId] here without the server
  /// having had it under that id, so a row there is not the runner's.
  bool deletedUnsent(String routeId) =>
      (_deletedUnsent.contains('/$routeId') ||
          _deletedUnsent.contains('$_activeOwner/$routeId')) &&
      !(_holds(routeId) && _visibleToActiveOwner(routeId));

  /// The folder's own files, which no route's id may name.
  static const _notRoutes = {
    _syncedIdsFilename,
    _pendingEditsFilename,
    _choiceKnownFilename,
    _pendingMarkersFilename,
    _offlinePinnedIdsFilename,
    _ownerTagsFilename,
    _pendingRemoteDeletesFilename,
    _movesFilename,
    _deletedUnsentFilename,
    _presumedSyncedFilename,
  };

  static RowFiles _filesIn(Directory dir) => RowFiles(dir, taken: _notRoutes);

  File get _pendingRemoteDeletesFile =>
      File('${_dir!.path}/$_pendingRemoteDeletesFilename');

  /// Session provider, same idiom as `LocalRunStore.currentUserIdProvider`
  /// (§67): wired once in main.dart to `() => api?.userId`, read at each
  /// save (stamp) and each getter (filter). Null / unset = signed out —
  /// only untagged rows are visible.
  String? Function()? currentUserIdProvider;

  /// Serialises every operation that mutates this store's DIRECTORY, on the
  /// shared per-directory chain (`serialiseStoreWrite`, § 828). Unserialised, a
  /// [delete] fired against an in-flight [save] of the same id removed the
  /// route file and the save's `rename` put it straight back — then the save
  /// re-inserted the row into `_routes`, so memory and disk agreed on a route
  /// the user had asked to delete and the next cold load kept it.
  ///
  /// The §67 owner tags were the worse half, because their sidecar is
  /// read-modify-write and `_ownerTagsTouched` is cleared by whichever write
  /// lands first: eight overlapping saves left as few as two routes tagged
  /// (measured, § 828), and an untagged route is visible to — and drainable
  /// into the cloud account of — every other account on a shared device. That
  /// is the direction `_persistOwnerTags` itself calls unrecoverable.
  ///
  /// This replaced a `FileLock.blockingExclusive` over those sidecar merges.
  /// POSIX record locks are owned by the PROCESS, so two handles in one
  /// process — including the WorkManager isolate the lock named, which shares
  /// the app process — both acquired it and excluded nothing (measured,
  /// § 829). What survives an interleaved isolate is the merge-never-replace
  /// in each writer, not the lock.
  String get _chainKey =>
      _dir?.path ?? 'uninitialised:${identityHashCode(this)}';

  Future<T> _serialised<T>(Future<T> Function() body) =>
      serialiseStoreWrite(_chainKey, body);

  /// Test-only: completes once every operation queued so far has finished.
  ///
  /// Only awaitable when the write it waits on was queued from inside
  /// `tester.runAsync`; after a fake-zone tap, wait on an observable
  /// outcome with `pumpUntil` instead. The wait is bounded and reports
  /// itself rather than hanging when it is not (decisions § 1093).
  @visibleForTesting
  Future<void> debugWritesSettled() => storeWritesSettled(_chainKey);

  String? get _activeOwner {
    final uid = currentUserIdProvider?.call();
    return (uid == null || uid.isEmpty) ? null : uid;
  }

  /// Who is signed in now, for [saveMade], [savePage] and [saveImported].
  String? get account => _activeOwner;

  final Set<String> _erasedOwners = {};

  /// Whether [owner]'s account was deleted while this store was open.
  bool isErased(String? owner) => _erasedOwners.contains(owner);

  /// Throws [ImportAccountChanged] once another account than [readFor], or
  /// none, is signed in. A null [readFor] was nobody, and allows anyone.
  void requireAccount(String? readFor) {
    if (readFor != null && readFor != _activeOwner) {
      throw const ImportAccountChanged();
    }
  }

  bool _visibleToActiveOwner(String routeId) {
    final tag = _ownerTags[routeId] ?? '';
    if (tag.isEmpty) return true;
    // An UNWIRED provider (tests, pre-bootstrap) means no filtering; a
    // wired provider returning null means signed out — tagged rows hide.
    if (currentUserIdProvider == null) return true;
    return tag == _activeOwner;
  }

  void _stampOwner(String routeId, [String? owner]) {
    final active = owner ?? _activeOwner;
    if (active != null) {
      // Last-account-to-save wins: a route two accounts both bookmark is
      // re-tagged by whichever account hydrates it, and self-heals on the
      // other account's next server hydrate.
      _ownerTags[routeId] = active;
    } else {
      _ownerTags.putIfAbsent(routeId, () => '');
    }
    _ownerTagsTouched.add(routeId);
  }

  List<Route> get routes => List.unmodifiable(
        _routes.where((r) =>
            _visibleToActiveOwner(r.id) && !_replaced(r.id) && !_undecided(r)),
      );

  /// Routes that need to be pushed to the cloud on the next sync
  /// trigger. Empty when the user is fully synced. Owner-filtered like
  /// [routes]: another account's unsynced routes must never drain into
  /// the active account (the display-side twin of §67's push filter).
  List<Route> get unsyncedRoutes => _routes
      .where((r) =>
          !_syncedIds.contains(r.id) &&
          _visibleToActiveOwner(r.id) &&
          !_replaced(r.id))
      .toList();

  int get unsyncedCount => unsyncedRoutes.length;

  /// Whether [routeId] is confirmed pushed — the sidecar state, owner-blind.
  bool isSynced(String routeId) => _syncedIds.contains(routeId);

  bool _neverPushed(String routeId) =>
      _routes.any((r) => r.id == routeId) && !_syncedIds.contains(routeId);

  /// Whether [routeId] is held here, has never reached the server, and will
  /// be pushed by the signed-in account's next sync. A run that followed it
  /// keeps its link waiting until then.
  bool awaitsPush(String routeId) =>
      _neverPushed(routeId) &&
      _visibleToActiveOwner(routeId) &&
      !_pendingRemoteDeletes.containsKey(routeId);

  /// Whether [routeId] was deleted from this device since launch, by the
  /// runner or because the server no longer has it. Not the same as being
  /// absent from [routes]: a shared route or a park course can be followed
  /// without ever being held here.
  bool wasDeleted(String routeId) => _deletedIds.contains(routeId);

  /// The account that saved [routeId] into this store, or '' when it was
  /// saved signed out.
  String ownerTag(String routeId) => _ownerTags[routeId] ?? '';

  /// What to insert for [route]: the route itself, or a private copy in no
  /// club when nothing says its stored visibility is still the runner's
  /// choice. Follow a push of a private copy with [keepPrivateCopy].
  Route copyToPush(Route route) =>
      _choiceKnown.contains(route.id) || !_isShared(route)
          ? route
          : _privateCopy(route);

  static bool _isShared(Route route) => route.isPublic || route.clubId != null;

  static Route _privateCopy(Route route) =>
      _withJson(route, const {'isPublic': false, 'clubId': null});

  static Route _withJson(Route route, Map<String, Object?> changes) =>
      Route.fromJson({..._json(route), ...changes});

  static Map<String, dynamic> _json(Route route) =>
      jsonDecode(jsonEncode(route.toJson())) as Map<String, dynamic>;

  /// Make the stored copy of [routeId] as private as the one just pushed. A
  /// choice the runner made while it was in the air stands.
  Future<void> keepPrivateCopy(String routeId) =>
      _serialised(() => _keepPrivateCopy(routeId));

  Future<void> _keepPrivateCopy(String routeId) async {
    final route = _routes.where((r) => r.id == routeId).firstOrNull;
    if (route == null || _choiceKnown.contains(routeId)) return;
    if (_isShared(route)) {
      final private = _privateCopy(route);
      await writeJsonAtomic(
          _filesIn(_dir!).of(routeId), _routeRecord(private));
      _replaceInMemory(private);
    }
    await _noteChoiceKnown([routeId]);
    notifyListeners();
  }

  Future<void> _noteChoiceKnown(Iterable<String> routeIds) async {
    final added = routeIds.toSet().difference(_choiceKnown);
    if (added.isEmpty) return;
    _choiceKnown.addAll(added);
    await _persistIdSetSidecar(
      filename: _choiceKnownFilename,
      file: _choiceKnownFile,
      live: _choiceKnown,
      cleared: {},
      readDisk: () => _readIdSet(_choiceKnownFile),
      pruneMissing: true,
    );
  }

  Set<String> _pendingFields(String routeId) => {
        for (final key in _pendingEdits)
          if (key.startsWith('$routeId/')) key.substring(routeId.length + 1),
      };

  bool hasPendingEdit(String routeId) => _pendingFields(routeId).isNotEmpty;

  /// Edits to routes the server holds that have not reached it, with the
  /// `routes` columns each one changed. Owner-filtered like [unsyncedRoutes];
  /// an edit to a route that was never pushed goes up inside its insert.
  List<({Route route, Set<String> fields})> get pendingEdits => [
        for (final r in _routes)
          if (_syncedIds.contains(r.id) &&
              _visibleToActiveOwner(r.id) &&
              !_undecided(r) &&
              hasPendingEdit(r.id))
            (route: r, fields: _pendingFields(r.id)),
      ];

  /// Unmodifiable snapshot of every route the user has pinned for
  /// offline access. Order matches `_routes` (newest-first).
  List<Route> get offlinePinnedRoutes => List.unmodifiable(
        _routes.where((r) =>
            _offlinePinnedIds.contains(r.id) && _visibleToActiveOwner(r.id)),
      );

  bool isOfflinePinned(String routeId) =>
      _offlinePinnedIds.contains(currentRouteId(routeId));

  Set<String> get offlinePinnedIds => Set.unmodifiable(_offlinePinnedIds);

  /// Route ids the user asked to delete but whose remote-side
  /// `api.deleteRoute` failed (network error, RLS, transient 5xx). The
  /// SyncService retries these on the next sync trigger. Surfaced as
  /// an unmodifiable view so callers can't mutate the set directly —
  /// use [markPendingRemoteDelete] / [clearPendingRemoteDelete].
  ///
  /// Includes every queued id regardless of owner — use
  /// [pendingRemoteDeletesForUser] for the per-user drainable subset.
  Set<String> get pendingRemoteDeleteIds =>
      Set<String>.unmodifiable(_pendingRemoteDeletes.keys);

  /// Subset of [pendingRemoteDeleteIds] that the currently-signed-in
  /// [userId] is allowed to drain. Mirrors
  /// `LocalRunStore.pendingRemoteDeletesForUser` — see that method's
  /// doc for the owner-tag / null-owner-adoption rationale.
  Set<String> pendingRemoteDeletesForUser(String? userId) {
    if (userId == null) return const <String>{};
    return _pendingRemoteDeletes.entries
        .where((e) => e.value == null || e.value == userId)
        .map((e) => e.key)
        .toSet();
  }

  /// The owner user_id stamped on a pending-delete entry, or null when
  /// the entry is untagged (legacy / queued-while-signed-out) or the id
  /// isn't in the queue. Exposed for tests that need to assert the tag.
  @visibleForTesting
  String? debugPendingRemoteDeleteOwner(String routeId) =>
      _pendingRemoteDeletes[routeId];

  /// Test-only seed that populates the in-memory list directly,
  /// bypassing `init()` + `_loadAll()`. Mirrors `LocalRunStore.debugSeed`
  /// — same flutter_test fake-async hazard. Production code never
  /// touches it.
  @visibleForTesting
  void debugSeed(Iterable<Route> routes, {Directory? dir, bool markSynced = true}) {
    if (dir != null) _dir = dir;
    _routes = List<Route>.from(routes);
    if (markSynced) {
      _syncedIds
        ..clear()
        ..addAll(_routes.map((r) => r.id));
    }
    notifyListeners();
  }

  /// [renamePack] moves an offline tile pack to a route's new id during the
  /// clock-time id migration; tests pass their own with [overrideDirectory].
  Future<void> init({
    Directory? overrideDirectory,
    Future<void> Function(String oldId, String newId)? renamePack,
  }) async {
    final Directory dir;
    if (overrideDirectory != null) {
      dir = overrideDirectory;
    } else {
      final appDir = await getApplicationDocumentsDirectory();
      dir = Directory('${appDir.path}/routes');
    }
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    _dir = dir;
    await _serialised(() async {
      final migrated = await _rekeyLegacyFiles(dir);
      await _loadAll();
      await _loadMoves();
      _deletedUnsent
        ..clear()
        ..addAll(await _readIdSet(_deletedUnsentFile) ?? const <String>{});
      await _loadSyncedIds(neverPushed: {
        ...migrated.keys,
        for (final m in _moves)
          if (!m.done) ...[m.from, m.to],
      });
      await _loadOfflinePinnedIds();
      await _loadOwnerTags();
      await _loadPendingRemoteDeletes();
      await _loadPendingEdits();
      await _loadPendingMarkers();
      _choiceKnown
        ..clear()
        ..addAll(await _readIdSet(_choiceKnownFile) ?? const <String>{});
      final rename = renamePack ??
          (overrideDirectory == null ? OfflineTilePackStore.renamePack : null);
      for (final move in _moves.toList()) {
        if (move.done || !_holds(move.from)) continue;
        try {
          if (_replaced(move.from)) {
            await _moveState(move);
          } else {
            await _giveNewId(move.from, move.owner);
          }
          if (_replaced(move.from)) await rename?.call(move.from, move.to);
        } catch (e) {
          debugPrint('local_route_store: move of ${move.from} waits: $e');
        }
      }
      await _noteChoiceKnown([...migrated.keys, ..._unmigratedFiles.keys]);
      if (migrated.isEmpty) return;
      await _finishRekey(migrated, rename);
    });
  }

  /// Files still under a clock-time id because their copy could not be written
  /// (a full disk) or they could not be removed, by the id the route is held
  /// under in memory. Tried again on the next launch, so deleting the route
  /// has to delete the old file too.
  final Map<String, File> _unmigratedFiles = {};

  /// Copy every route stored under a clock-time import id to its uuid
  /// (`legacy_route_id.dart`), returning the old files by new id.
  ///
  /// The old file goes last ([_finishRekey]), so wherever this stops, the next
  /// launch finds it and runs again to the same result. A copy that already
  /// exists is kept, because it may have been edited since. The sidecars need
  /// no step of their own: every reader maps an old id to its new one.
  Future<Map<String, File>> _rekeyLegacyFiles(Directory dir) async {
    _unmigratedFiles.clear();
    final out = <String, File>{};
    for (final file in dir.listSync().whereType<File>()) {
      final oldId = _idOfFile(file);
      if (!isLegacyRouteId(oldId)) continue;
      final id = canonicalRouteId(oldId);
      try {
        final copy = _filesIn(dir).of(id);
        if (!copy.existsSync()) {
          final data =
              jsonDecode(await file.readAsString()) as Map<String, dynamic>;
          await writeJsonAtomic(
              copy, _routeRecord(Route.fromJson({...data, 'id': id})));
        }
        out[id] = file;
      } catch (e) {
        debugPrint('local_route_store: could not re-key $oldId: $e');
        _unmigratedFiles[id] = file;
      }
    }
    return out;
  }

  Future<void> _finishRekey(
    Map<String, File> migrated,
    Future<void> Function(String oldId, String newId)? renamePack,
  ) async {
    await _persistSyncedIds();
    await _persistOfflinePinnedIds();
    await _persistOwnerTags();
    await _persistPendingRemoteDeletes();
    // Without a readable sidecar the next cold load presumes every route is
    // synced, and these have never been pushed. The old files are then the
    // only record of that, so they stay for the next launch.
    if (await _readSyncedIdsFromDisk() == null) {
      _unmigratedFiles.addAll(migrated);
      return;
    }
    for (final e in migrated.entries) {
      final oldId = _idOfFile(e.value);
      try {
        await renamePack?.call(oldId, e.key);
        if (e.value.existsSync()) await e.value.delete();
      } catch (err) {
        debugPrint('local_route_store: could not retire $oldId: $err');
        _unmigratedFiles[e.key] = e.value;
      }
    }
  }

  /// Recover from a missed / failed init() by lazily creating the
  /// directory. Without this, a routeStore that booted before
  /// `getApplicationDocumentsDirectory()` was ready (rare, but
  /// observed in field reports) would throw LateInitializationError
  /// on the first save and stay broken until app relaunch.
  Future<Directory> _ensureDir() async {
    final existing = _dir;
    if (existing != null) return existing;
    final appDir = await getApplicationDocumentsDirectory();
    final dir = Directory('${appDir.path}/routes');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    _dir = dir;
    return dir;
  }

  bool _holds(String routeId) => _routes.any((r) => r.id == routeId);

  /// Whether [routeId] is a copy [giveNewId] has replaced and [finishMove] has
  /// yet to remove.
  bool _replaced(String routeId) => _moves.any(
      (m) => m.copied && !m.done && m.from == routeId && _holds(m.to));

  /// The id the signed-in account's route [routeId] is kept under now. A page,
  /// a watch or a run in progress may still name the one it had.
  String currentRouteId(String routeId) {
    final owner = _activeOwner;
    if (owner == null) return routeId;
    var now = routeId;
    for (var i = 0; i < 4; i++) {
      if (_holds(now) && _visibleToActiveOwner(now) && !_replaced(now)) break;
      final next = _moves
          .where((m) => m.owner == owner && m.from == now && _holds(m.to))
          .lastOrNull;
      if (next == null) break;
      now = next.to;
    }
    return now;
  }

  /// [route] under the id it has now.
  Route currentRoute(Route route) {
    final id = currentRouteId(route.id);
    return id == route.id ? route : _withJson(route, {'id': id});
  }

  /// Whether the signed-in account's route [routeId] is held here and has not
  /// been sent. A row the server has under that id can be somebody else's, so
  /// no run may go up naming it yet.
  bool holdsUnsent(String routeId) =>
      _neverPushed(routeId) && _visibleToActiveOwner(routeId);

  /// Keep [owner]'s unsent route [routeId] under an id of the account's own,
  /// because the server holds [routeId] for somebody else and will never take
  /// it. Returns the route to send, or null when there is no such route.
  ///
  /// The old copy stays, unseen, until [finishMove]. What outside this store
  /// names the old id is the caller's to change in between.
  Future<Route?> giveNewId(String routeId, String owner) =>
      _serialised(() => _giveNewId(routeId, owner));

  Future<Route?> _giveNewId(String routeId, String owner) async {
    final route = _routes.where((r) => r.id == routeId).firstOrNull;
    final tag = ownerTag(routeId);
    if (route == null ||
        owner.isEmpty ||
        _syncedIds.contains(routeId) ||
        _replaced(routeId) ||
        (tag.isNotEmpty && tag != owner)) {
      return null;
    }
    // Made from the two ids, so a second try lands on the same copy.
    final move = _RouteMove(owner, routeId, restoredCopyId(owner, routeId));
    final copy = _withJson(route, {'id': move.to, 'userId': owner});
    final others = [
      for (final m in _moves)
        if (m.owner != owner || m.from != routeId) m,
    ];
    await _writeMoves([...others, move]);
    await writeJsonAtomic(
        _filesIn(await _ensureDir()).of(copy.id), _routeRecord(copy));
    final at = _routes.indexWhere((r) => r.id == routeId);
    _routes
      ..insert(at, copy)
      ..removeWhere((r) => r.id == copy.id && !identical(r, copy));
    _deletedIds.remove(copy.id);
    _unpresume([copy.id]);
    _syncedIds.remove(copy.id);
    _syncedIdsCleared.add(copy.id);
    await _persistSyncedIds();
    await _clearPendingRemoteDelete(copy.id);
    await _writeMoves([
      ...others,
      _RouteMove(owner, routeId, copy.id, copied: true),
    ]);
    await _moveState(move);
    notifyListeners();
    return copy;
  }

  /// Give [move]'s new copy everything this store keeps beside the old one.
  /// Each file is written once with both changes, so repeating this after a
  /// stop never brings back a pin or a marker dealt with since.
  Future<void> _moveState(_RouteMove move) async {
    final _RouteMove(:owner, :from, :to) = move;
    // The old copy too: untagged, another account would be shown it.
    for (final id in [from, to]) {
      _ownerTags[id] = owner;
      _ownerTagsTouched.add(id);
    }
    await _persistOwnerTags();
    if (_choiceKnown.contains(from)) await _noteChoiceKnown([to]);
    if (_offlinePinnedIds.remove(from)) {
      _offlinePinnedCleared.add(from);
      _offlinePinnedIds.add(to);
      _offlinePinnedCleared.remove(to);
      await _persistOfflinePinnedIds();
    }
    final fields = _pendingFields(from);
    if (fields.isNotEmpty) {
      for (final field in fields) {
        _pendingEdits
          ..remove('$from/$field')
          ..add('$to/$field');
        _pendingEditsCleared
          ..add('$from/$field')
          ..remove('$to/$field');
      }
      await _persistPendingEdits();
    }
    if (_pendingMarkers.remove(from) case final markers?) {
      _pendingMarkersCleared
        ..add(from)
        ..remove(to);
      _pendingMarkers[to] = markers;
      await _persistPendingMarkers();
    }
  }

  /// The moves still to be finished, whoever is signed in.
  List<({String owner, String from, String to})> get openMoves => [
        for (final m in _moves)
          if (m.copied && !m.done && _holds(m.to))
            (owner: m.owner, from: m.from, to: m.to),
      ];

  /// Remove the old copy of a route [giveNewId] gave a new id, now that nothing
  /// else names it. False when what was kept beside it is not on disk under
  /// the new id yet; the move then stays open.
  Future<bool> finishMove(String from, String owner) =>
      _serialised(() => _finishMove(from, owner));

  Future<bool> _finishMove(String from, String owner) async {
    final at = _moves.indexWhere(
        (m) => m.copied && !m.done && m.from == from && m.owner == owner);
    if (at < 0) return true;
    if (!_holds(_moves[at].to)) return false;
    // A sidecar that could not be written keeps its ledger.
    if (_syncedIdsCleared.isNotEmpty) await _persistSyncedIds();
    if (_ownerTagsTouched.isNotEmpty) await _persistOwnerTags();
    if (_offlinePinnedCleared.isNotEmpty) await _persistOfflinePinnedIds();
    if (_pendingMarkersCleared.isNotEmpty) await _persistPendingMarkers();
    if (_syncedIdsCleared.isNotEmpty ||
        _ownerTagsTouched.isNotEmpty ||
        _offlinePinnedCleared.isNotEmpty ||
        _pendingMarkersCleared.isNotEmpty) {
      return false;
    }
    await _removeReplaced(at);
    notifyListeners();
    return true;
  }

  Future<void> _removeReplaced(int at) async {
    final move = _moves[at];
    await _deleteRouteFile(await _ensureDir(), move.from);
    _routes.removeWhere((r) => r.id == move.from);
    if (_ownerTags.remove(move.from) != null) {
      _ownerTagsTouched.add(move.from);
      await _persistOwnerTags();
    }
    await _writeMoves([
      for (final (i, m) in _moves.indexed)
        i == at
            ? _RouteMove(m.owner, m.from, m.to, copied: true, done: true)
            : m,
    ]);
  }

  /// Deleting a route part way through a move deletes the copy it replaces.
  Future<void> _dropReplacedBy(Set<String> routeIds) async {
    for (var i = 0; i < _moves.length; i++) {
      final m = _moves[i];
      if (m.copied &&
          !m.done &&
          routeIds.contains(m.to) &&
          _holds(m.to)) {
        await _removeReplaced(i);
      }
    }
  }

  Future<void> _loadMoves() async {
    _moves = [];
    final file = _movesFile;
    if (!file.existsSync()) return;
    try {
      final data = jsonDecode(await file.readAsString());
      if (data case {'moves': final List<dynamic> moves}) {
        _moves = [for (final m in moves) ?_RouteMove.fromJson(m)];
      }
    } catch (e) {
      debugPrint('Failed to read moved route ids: $e');
    }
  }

  /// Throws when it cannot be written, before anything it names has changed.
  Future<void> _writeMoves(List<_RouteMove> moves) async {
    var spare = moves.where((m) => m.done).length - _doneMovesKept;
    final kept = [
      for (final m in moves)
        if (!m.done || spare-- <= 0) m,
    ];
    await _ensureDir();
    await writeJsonAtomic(_movesFile, {
      kLocalStoreVersionKey: kLocalStoreSchemaVersion,
      'moves': [for (final m in kept) m.toJson()],
    });
    _moves = kept;
  }

  /// Persist [route] to disk. By default marks it **unsynced** so the
  /// next [SyncService] cycle pushes it to the cloud — the canonical
  /// path for user-created routes from the in-app builder.
  ///
  /// Pass [markSynced]: true when the route is already known to exist
  /// in the cloud (e.g. a server-pulled route landing in the store
  /// via `saveBatch` after a remote fetch). Without that override
  /// every refresh would re-push every route the next sync cycle.
  /// The on-disk record for a route: the route JSON plus the schema-version
  /// stamp. The stamp is a flat key — `Route.fromJson` ignores unrecognised
  /// keys, so legacy bare-route files still parse and stamped files lose
  /// nothing.
  Map<String, dynamic> _routeRecord(Route route) => {
        kLocalStoreVersionKey: kLocalStoreSchemaVersion,
        ...route.toJson(),
      };

  Future<void> save(Route route, {bool markSynced = false}) =>
      _serialised(() => _save(_withCanonicalId(route), markSynced));

  /// [save] for a route made on this phone by [owner]: it is theirs whoever is
  /// signed in by now, hidden from everyone else and pushed when they are back
  /// (decisions § 3490). A null [owner] goes by [save].
  ///
  /// False, with nothing saved, when [owner]'s account has been deleted: the
  /// route is nobody else's (decisions § 3501).
  Future<bool> saveMade(Route route, {required String? owner}) async {
    if (owner == null) {
      await save(route);
      return true;
    }
    return _serialised(() async {
      if (isErased(owner)) return false;
      await _save(_withCanonicalId(route), false, owner: owner);
      return true;
    });
  }

  /// A backup made before the import ids changed still names the old ones.
  static Route _withCanonicalId(Route route) => isLegacyRouteId(route.id)
      ? _withJson(route, {'id': canonicalRouteId(route.id)})
      : route;

  /// Save a route read from a file together with the markers the file carried.
  /// The markers are written first, so a route is never left without the ones
  /// it came with; markers whose route was never written are dropped at launch.
  /// Saves nothing once [readFor], who opened the file, is not signed in
  /// ([requireAccount]): the file is still there to open again.
  Future<void> saveImported(Route route, List<PendingRouteMarker> markers,
          {required String? readFor}) =>
      _serialised(() async {
        requireAccount(readFor);
        final kept = _withCanonicalId(route);
        _filesIn(await _ensureDir()).of(kept.id);
        if (markers.isNotEmpty) {
          _pendingMarkers[kept.id] = List.unmodifiable(markers);
          _pendingMarkersCleared.remove(kept.id);
          await _persistPendingMarkers();
        }
        await _save(kept, false);
      });

  /// The markers [routeId] is still waiting to give the server.
  List<PendingRouteMarker> pendingMarkersFor(String routeId) =>
      _pendingMarkers[routeId] ?? const [];

  /// Markers whose route the server now holds, for the signed-in account's
  /// own routes ([unsyncedRoutes] says why others wait).
  Map<String, List<PendingRouteMarker>> get pushableMarkers => {
        for (final e in _pendingMarkers.entries)
          if (_syncedIds.contains(e.key) &&
              _visibleToActiveOwner(e.key) &&
              !_routes.any((r) => r.id == e.key && _undecided(r)))
            e.key: e.value,
      };

  /// [routeId]'s markers reached the server, or never can.
  Future<void> settleMarkers(String routeId) =>
      _serialised(() => _settleMarkers([routeId]));

  Future<void> _settleMarkers(Iterable<String> routeIds) async {
    final held = routeIds.where(_pendingMarkers.containsKey).toList();
    if (held.isEmpty) return;
    for (final id in held) {
      _pendingMarkers.remove(id);
      _pendingMarkersCleared.add(id);
    }
    await _persistPendingMarkers();
    notifyListeners();
  }

  Future<void> _save(Route given, bool markSynced, {String? owner}) async {
    final route = given.asSaved;
    final dir = await _ensureDir();
    final file = _filesIn(dir).of(route.id);
    await writeJsonAtomic(file, _routeRecord(route));
    _routes.removeWhere((r) => r.id == route.id);
    _routes.insert(0, route);
    _deletedIds.remove(route.id);
    _unpresume([route.id]);
    if (markSynced) {
      _syncedIds.add(route.id);
      _syncedIdsCleared.remove(route.id);
    } else {
      // User-created route, so any synced flag is stale. A change to a route
      // the server holds goes through [editRoute], which leaves it alone.
      _syncedIds.remove(route.id);
      _syncedIdsCleared.add(route.id);
    }
    // Always persist so a cold-start can distinguish "tracking is
    // active but nothing's synced yet" (sidecar exists, empty list)
    // from "no sidecar yet, upgrade path" (sidecar absent). Without
    // this, the first unsynced save would never write the sidecar
    // and the cold-start would falsely promote the new route to
    // synced via the upgrade-safety default.
    await _persistSyncedIds();
    if (!markSynced) {
      await _noteChoiceKnown([route.id]);
      await _cancelDeletes([route.id]);
    }
    _stampOwner(route.id, owner);
    await _persistOwnerTags();
    notifyListeners();
  }

  /// Change [routeId]'s stored copy, leaving every other field and its sync
  /// state as they are, and return the result (null when it is not held).
  ///
  /// [pushed] says the server already took the change. Otherwise, or when the
  /// route has never been pushed, the changed columns stay in [pendingEdits]
  /// until a sync lands them.
  Future<Route?> editRoute(
    String routeId, {
    bool? isPublic,
    bool? isStarred,
    List<String>? tags,
    required bool pushed,
  }) =>
      _serialised(() => _editRoute(
          currentRouteId(routeId), isPublic, isStarred, tags, pushed));

  Future<Route?> _editRoute(String routeId, bool? isPublic, bool? isStarred,
      List<String>? tags, bool pushed) async {
    final at = _routes.indexWhere((r) => r.id == routeId);
    if (at < 0 || _undecided(_routes[at])) return null;
    final dir = await _ensureDir();
    final edited = _routes[at]
        .copyWith(isPublic: isPublic, isStarred: isStarred, tags: tags);
    await writeJsonAtomic(
        _filesIn(dir).of(routeId), _routeRecord(edited));
    _replaceInMemory(edited);
    if (isPublic != null) await _noteChoiceKnown([routeId]);
    final keys = {
      if (isPublic != null) '$routeId/${RouteRow.colIsPublic}',
      if (isStarred != null) '$routeId/${RouteRow.colIsStarred}',
      if (tags != null) '$routeId/${RouteRow.colTags}',
    };
    if (pushed && _syncedIds.contains(routeId)) {
      await _clearPendingEdits(keys);
    } else {
      _pendingEdits.addAll(keys);
      _pendingEditsCleared.removeAll(keys);
      await _persistPendingEdits();
    }
    notifyListeners();
    return edited;
  }

  void _replaceInMemory(Route route) {
    final at = _routes.indexWhere((r) => r.id == route.id);
    if (at >= 0) _routes[at] = route;
  }

  /// Drop the pending [fields] of [sent] that the server now holds. One that
  /// was edited again while the push was in the air stays pending.
  Future<void> settleEdit(Route sent, Set<String> fields) =>
      _serialised(() => _settleEdit(sent, fields));

  Future<void> _settleEdit(Route sent, Set<String> fields) async {
    final now = _routes.where((r) => r.id == sent.id).firstOrNull;
    if (now == null) return;
    await _clearPendingEdits({
      for (final field in fields)
        if (!_differs(now, sent, field)) '${sent.id}/$field',
    });
  }

  /// Give up on [routeId]'s pending edit: the server has no such route of the
  /// caller's to apply it to.
  Future<void> dropPendingEdit(String routeId) =>
      _serialised(() => _clearPendingEdits(
          {for (final f in _pendingFields(routeId)) '$routeId/$f'}));

  Future<void> _clearPendingEdits(Set<String> keys) async {
    final held = _pendingEdits.intersection(keys);
    if (held.isEmpty) return;
    _pendingEdits.removeAll(held);
    _pendingEditsCleared.addAll(held);
    await _persistPendingEdits();
    notifyListeners();
  }

  /// Keep [route] on this device. A copy already held is what stays, and so
  /// does its sync state: the caller's copy is the one its page opened with,
  /// and a route not pushed yet still has to be. Only a route this account
  /// does not hold, or holds without a line, is written, as one the server
  /// already has.
  Future<void> keepOffline(Route route) =>
      _serialised(() => _keepOffline(_withCanonicalId(route)));

  Future<void> _keepOffline(Route given) async {
    // Another account's own route can have the id a copy here had.
    final ours = given.userId.isEmpty || given.userId == _activeOwner;
    final id = ours ? currentRouteId(given.id) : given.id;
    final route = id == given.id ? given : _withJson(given, {'id': id});
    final held = _routes.where((r) => r.id == route.id).firstOrNull;
    final replace = held == null ||
        _syncedIds.contains(route.id) &&
            (!_visibleToActiveOwner(route.id) || held.waypoints.isEmpty);
    if (replace) await _save(route, true);
    await _pinOffline(route.id);
  }

  /// Bulk variant of [save] — writes every file in parallel and only
  /// notifies once. Used by the routes screen's remote-sync path so a
  /// 100-route pull doesn't fire 100 listener callbacks (each rebuilding
  /// the list). Server-pulled routes are already in the cloud, so the
  /// default here is [markSynced]=true (opposite of [save] — keeps the
  /// remote-pull path from re-pushing routes on the next sync).
  Future<void> saveBatch(
    Iterable<Route> routes, {
    bool markSynced = true,
  }) =>
      _serialised(() => _saveBatch(routes, markSynced));

  /// [saveBatch] for rows the server gave [readFor]. Writes none of them once
  /// that account is not signed in ([requireAccount]): tagged with the next
  /// one, they would be listed as its own.
  Future<void> savePage(Iterable<Route> rows, {required String? readFor}) =>
      _serialised(() async {
        requireAccount(readFor);
        await _saveBatch(rows, true);
      });

  Future<void> _saveBatch(Iterable<Route> routes, bool markSynced) async {
    if (routes.isEmpty) return;
    // Server-ingest path (markSynced): a route never confirmed pushed keeps
    // its local copy, because overwriting it AND flagging it synced would
    // silently drop the push. A route with a pending edit takes the server's
    // copy with the edited columns laid back on top, as runs do (decisions
    // § 2147), so a star waiting to sync does not stop everything else the
    // web changed. The non-markSynced path is a local save and is unaffected.
    final dir = await _ensureDir();
    final storable = routes.where((r) => _filesIn(dir).names(r.id)).toList();
    if (storable.length < routes.length) {
      debugPrint('local_route_store: skipped '
          '${routes.length - storable.length} route(s) whose id cannot name '
          'a file');
    }
    final list = [
      for (final r in storable)
        if (!markSynced)
          r.asSaved
        else if (!_neverPushed(r.id))
          _withPendingEdit(r.asSaved),
    ];
    if (list.isEmpty) return;
    await Future.wait(list.map((route) {
      final file = _filesIn(dir).of(route.id);
      return writeJsonAtomic(file, _routeRecord(route));
    }));
    for (final route in list) {
      _routes.removeWhere((r) => r.id == route.id);
      _routes.insert(0, route);
      _deletedIds.remove(route.id);
    }
    _unpresume(list.map((r) => r.id));
    if (markSynced) {
      _syncedIds.addAll(list.map((r) => r.id));
      _syncedIdsCleared.removeAll(list.map((r) => r.id));
    } else {
      _syncedIds.removeAll(list.map((r) => r.id));
      _syncedIdsCleared.addAll(list.map((r) => r.id));
    }
    await _persistSyncedIds();
    if (!markSynced) {
      await _noteChoiceKnown(list.map((r) => r.id));
      await _cancelDeletes(list.map((r) => r.id));
    }
    for (final route in list) {
      _stampOwner(route.id);
    }
    await _persistOwnerTags();
    notifyListeners();
  }

  Route _withPendingEdit(Route server) {
    final fields = _pendingFields(server.id);
    final local = _routes.where((r) => r.id == server.id).firstOrNull;
    if (fields.isEmpty || local == null) return server;
    final values = _json(local);
    return _withJson(server, {
      for (final MapEntry(key: column, value: key) in _editColumns.entries)
        if (fields.contains(column)) key: values[key],
    });
  }

  /// The `routes` columns an edit can carry, by the [Route] field each is.
  static const Map<String, String> _editColumns = {
    RouteRow.colName: 'name',
    RouteRow.colDescription: 'description',
    RouteRow.colSurface: 'surface',
    RouteRow.colTags: 'tags',
    RouteRow.colIsStarred: 'isStarred',
    RouteRow.colIsPublic: 'isPublic',
    RouteRow.colWaypoints: 'waypoints',
    RouteRow.colDistanceM: 'distanceMetres',
    RouteRow.colElevationM: 'elevationGainMetres',
  };

  /// Whether [a] and [b] hold different values for [column] once stored: the
  /// line keeps only its points, and the two lengths two decimals.
  static bool _differs(Route a, Route b, String column) => switch (column) {
        RouteRow.colName => a.name != b.name,
        RouteRow.colDescription =>
          (a.description?.trim() ?? '') != (b.description?.trim() ?? ''),
        RouteRow.colSurface => a.surface != b.surface,
        RouteRow.colTags => !listEquals(a.tags, b.tags),
        RouteRow.colIsStarred => a.isStarred != b.isStarred,
        RouteRow.colIsPublic => a.isPublic != b.isPublic,
        RouteRow.colWaypoints => !listEquals(_line(a), _line(b)),
        RouteRow.colDistanceM =>
          (a.distanceMetres - b.distanceMetres).abs() > 0.01,
        RouteRow.colElevationM =>
          (a.elevationGainMetres - b.elevationGainMetres).abs() > 0.01,
        _ => false,
      };

  static List<(double, double, double?)> _line(Route route) =>
      [for (final w in route.waypoints) (w.lat, w.lng, w.elevationMetres)];

  /// An insert found this account's own row, [server], already there. Mark the
  /// route synced, and keep what the phone's copy says as an edit to send.
  ///
  /// A copy this build saved is the runner's latest act (a backup restored
  /// over the route, or a push whose answer was lost), so every column it
  /// changes goes up. One an older build left in the queue may be behind the
  /// web, so only edits made since are kept. Either way the phone never makes
  /// a route public that the server holds private.
  Future<void> adoptServerRow(Route server) =>
      _serialised(() => _adoptServerRow(server));

  Future<void> _adoptServerRow(Route server) async {
    final id = server.id;
    final local = _routes.where((r) => r.id == id).firstOrNull;
    if (local == null) return;
    final fields = {
      ..._pendingFields(id),
      if (_choiceKnown.contains(id)) ..._editColumns.keys,
    }..removeWhere((column) => !_differs(local, server, column));
    if (!server.isPublic) fields.remove(RouteRow.colIsPublic);
    final keys = {for (final f in fields) '$id/$f'};
    final stale = {for (final f in _pendingFields(id)) '$id/$f'}
      ..removeAll(keys);
    _pendingEdits
      ..removeAll(stale)
      ..addAll(keys);
    _pendingEditsCleared
      ..addAll(stale)
      ..removeAll(keys);
    // The edit first: with the route marked synced and no edit on disk, the
    // next pull would replace the phone's copy.
    await _persistPendingEdits();
    final merged = _withPendingEdit(server);
    await writeJsonAtomic(
        _filesIn(_dir!).of(id), _routeRecord(merged));
    _replaceInMemory(merged);
    await _markManyRoutesSynced([id]);
    notifyListeners();
  }

  /// Record that the signed-in account's own row for [routeId] is on the
  /// server. An edit made here that the row may lack stays pending.
  Future<void> markRouteSynced(String routeId) =>
      _serialised(() => _markRouteSynced(routeId));

  Future<void> _markRouteSynced(String routeId) async {
    await _stampAsServerCopy(routeId, _activeOwner);
    await _markManyRoutesSynced([routeId]);
  }

  /// Record that [pushed] landed in [owner]'s account as they were sent. A
  /// route starred or published while its push was in the air keeps that edit
  /// pending.
  Future<void> markRoutesPushed(Iterable<Route> pushed, String? owner) =>
      _serialised(() => _markRoutesPushed(pushed, owner));

  Future<void> _markRoutesPushed(Iterable<Route> pushed, String? owner) async {
    for (final sent in pushed) {
      await _stampAsServerCopy(sent.id, owner);
      await _settleEdit(sent, _pendingFields(sent.id));
    }
    await _markManyRoutesSynced(pushed.map((r) => r.id));
  }

  /// Whether this copy of [route] is known to have been on the server: pulled
  /// from it, or pushed and stamped by [_stampAsServerCopy]. Read off
  /// `createdAt`, which the server sends in UTC and a route made on the phone
  /// leaves out or fills with local time. A synced route without it was only
  /// ever called synced by an older build.
  static bool isServerCopy(Route route) => route.createdAt?.isUtc ?? false;

  Future<void> _stampAsServerCopy(String routeId, String? owner) async {
    final route = _routes.where((r) => r.id == routeId).firstOrNull;
    if (route == null) return;
    final stamped = route.copyWith(
      userId: owner,
      createdAt: (route.createdAt ?? DateTime.now()).toUtc(),
    );
    try {
      await writeJsonAtomic(
          _filesIn(_dir!).of(routeId), _routeRecord(stamped));
      _replaceInMemory(stamped);
    } catch (e) {
      debugPrint('local_route_store: could not stamp $routeId: $e');
    }
  }

  /// Queue routes for their first push that an older build called synced and
  /// the server does not hold. One pushed by that build and since deleted on
  /// the web looks the same, so each goes back private ([keepPrivateCopy]).
  Future<void> markNeverPushed(Iterable<String> routeIds) =>
      _serialised(() => _markNeverPushed(routeIds));

  Future<void> _markNeverPushed(Iterable<String> routeIds) async {
    final ids = _syncedIds.intersection(routeIds.toSet());
    if (ids.isEmpty) return;
    for (final id in ids) {
      await _keepPrivateCopy(id);
    }
    _unpresume(ids);
    _syncedIds.removeAll(ids);
    _syncedIdsCleared.addAll(ids);
    await _persistSyncedIds();
    notifyListeners();
  }

  /// The server has just said it holds no [routeId]. When this account's own
  /// copy is only called synced by an older build ([isServerCopy]) or presumed
  /// to be, queue it for its first push. Returns whether the route is now
  /// waiting to go up.
  Future<bool> requeueUnlessOnServer(String routeId) =>
      _serialised(() => _requeueUnlessOnServer(routeId));

  Future<bool> _requeueUnlessOnServer(String routeId) async {
    final route = _routes.where((r) => r.id == routeId).firstOrNull;
    final owner = _activeOwner;
    if (route != null &&
        owner != null &&
        ownerTag(routeId) == owner &&
        (route.userId.isEmpty || route.userId == owner) &&
        (!isServerCopy(route) || syncedOnlyPresumed(routeId))) {
      await _markNeverPushed([routeId]);
    }
    return awaitsPush(routeId);
  }

  Future<void> _markManyRoutesSynced(Iterable<String> routeIds) async {
    final confirmed = _unpresume(routeIds);
    final added = [
      for (final id in routeIds)
        if (_syncedIds.add(id)) id,
    ];
    if (added.isEmpty && !confirmed) return;
    _syncedIdsCleared.removeAll(added);
    await _persistSyncedIds();
    notifyListeners();
  }

  /// Adoption stamp for the drain loop: after `api.saveRoute` lands an
  /// untagged (signed-out-built) route in [owner]'s account, tag it so
  /// it stops being visible to every other account on the device.
  /// Mirrors §67's push-time adoption of null-owner runs.
  Future<void> tagRoutesOwner(Iterable<String> routeIds, String owner) =>
      _serialised(() => _tagRoutesOwner(routeIds, owner));

  Future<void> _tagRoutesOwner(Iterable<String> routeIds, String owner) async {
    if (owner.isEmpty) return;
    var touched = false;
    for (final id in routeIds) {
      if (_ownerTags[id] != owner) {
        _ownerTags[id] = owner;
        _ownerTagsTouched.add(id);
        touched = true;
      }
    }
    if (!touched) return;
    await _persistOwnerTags();
    notifyListeners();
  }

  Future<void> delete(String routeId) => _serialised(() => _delete(routeId));

  Future<void> _delete(String routeId) async {
    await _noteDeletedUnsent({routeId});
    await _dropReplacedBy({routeId});
    await _deleteRouteFile(await _ensureDir(), routeId);
    _routes.removeWhere((r) => r.id == routeId);
    _deletedIds.add(routeId);
    await _clearPendingEdits(
        {for (final f in _pendingFields(routeId)) '$routeId/$f'});
    await _settleMarkers([routeId]);
    _unpresume([routeId]);
    if (_syncedIds.remove(routeId)) {
      _syncedIdsCleared.add(routeId);
      await _persistSyncedIds();
    }
    if (_offlinePinnedIds.remove(routeId)) {
      _offlinePinnedCleared.add(routeId);
      await _persistOfflinePinnedIds();
    }
    if (_ownerTags.remove(routeId) != null) {
      _ownerTagsTouched.add(routeId);
      await _persistOwnerTags();
    }
    notifyListeners();
  }

  Future<void> _deleteRouteFile(Directory dir, String routeId) async {
    for (final file in [
      ?_filesIn(dir).existing(routeId),
      ?_unmigratedFiles.remove(routeId),
    ]) {
      if (file.existsSync()) await file.delete();
    }
  }

  /// Bulk-delete a set of routes. Used by the multi-select / bulk-
  /// delete UI on `routes_screen.dart`. Issues a single
  /// `notifyListeners()` call instead of one per row so the list
  /// doesn't flicker through N intermediate states. Idempotent on
  /// already-deleted ids (the per-id file delete is best-effort).
  Future<void> deleteMany(Iterable<String> routeIds) =>
      _serialised(() => _deleteMany(routeIds));

  Future<void> _deleteMany(Iterable<String> routeIds) async {
    if (routeIds.isEmpty) return;
    final ids = routeIds.toSet();
    await _noteDeletedUnsent(ids);
    await _dropReplacedBy(ids);
    final dir = await _ensureDir();
    for (final id in ids) {
      await _deleteRouteFile(dir, id);
    }
    _routes.removeWhere((r) => ids.contains(r.id));
    _deletedIds.addAll(ids);
    await _clearPendingEdits({
      for (final id in ids)
        for (final f in _pendingFields(id)) '$id/$f',
    });
    await _settleMarkers(ids);
    final touchedSynced = _syncedIds.intersection(ids).isNotEmpty;
    final touchedPinned = _offlinePinnedIds.intersection(ids).isNotEmpty;
    final touchedTags = ids.any(_ownerTags.containsKey);
    final touchedPresumed = _unpresume(ids);
    _syncedIds.removeAll(ids);
    _offlinePinnedIds.removeAll(ids);
    _ownerTags.removeWhere((id, _) => ids.contains(id));
    _syncedIdsCleared.addAll(ids);
    _offlinePinnedCleared.addAll(ids);
    _ownerTagsTouched.addAll(ids);
    if (touchedSynced || touchedPresumed) await _persistSyncedIds();
    if (touchedPinned) await _persistOfflinePinnedIds();
    if (touchedTags) await _persistOwnerTags();
    notifyListeners();
  }

  /// Delete the routes the runner asked to, under the ids they have now, and
  /// return those. One not known to be on the server is also queued for
  /// [ownerUserId]'s next sync to delete there, in case its push had landed.
  /// So is each of [notAsked], the ones the caller did not ask the server to
  /// delete because they had not been sent: they may have been since.
  Future<Set<String>> deleteAsked(Iterable<String> routeIds,
          {String? ownerUserId, Set<String> notAsked = const {}}) =>
      _serialised(() async {
        final asked = routeIds.toSet();
        final ids = {for (final id in asked) currentRouteId(id)};
        final unsure = {
          for (final id in ids)
            if (_neverPushed(id) ||
                syncedOnlyPresumed(id) ||
                !asked.contains(id))
              id,
          for (final id in asked.intersection(notAsked)) currentRouteId(id),
        };
        if (ownerUserId != null && unsure.isNotEmpty) {
          await _markManyPendingRemoteDelete(unsure, ownerUserId,
              ownRow: true);
        }
        await _deleteMany(ids);
        return ids;
      });

  /// Mark a route as kept-on-device. The pin is local-only — never
  /// pushed to Supabase. Idempotent (re-pinning is a no-op).
  Future<void> pinOffline(String routeId) =>
      _serialised(() => _pinOffline(currentRouteId(routeId)));

  Future<void> _pinOffline(String routeId) async {
    if (!_offlinePinnedIds.add(routeId)) return;
    _offlinePinnedCleared.remove(routeId);
    await _persistOfflinePinnedIds();
    notifyListeners();
  }

  Future<void> unpinOffline(String routeId) =>
      _serialised(() => _unpinOffline(currentRouteId(routeId)));

  Future<void> _unpinOffline(String routeId) async {
    if (!_offlinePinnedIds.remove(routeId)) return;
    _offlinePinnedCleared.add(routeId);
    await _persistOfflinePinnedIds();
    notifyListeners();
  }

  /// Record that a route's remote-side delete failed and should be
  /// retried by the SyncService on the next sync trigger. Idempotent —
  /// repeated calls don't grow the queue. Mirrors
  /// `LocalRunStore.markPendingRemoteDelete`.
  ///
  /// [ownerUserId] is stamped onto the queued entry so the drain path
  /// can skip foreign-owned deletes on a shared device. Pass the
  /// currently-signed-in user id at the time of failure; pass null
  /// when no user is signed in (legacy adoption — first signed-in
  /// user picks it up).
  Future<void> markPendingRemoteDelete(
    String routeId, {
    String? ownerUserId,
  }) =>
      _serialised(() => _markPendingRemoteDelete(routeId, ownerUserId));

  Future<void> _markPendingRemoteDelete(
      String routeId, String? ownerUserId) async {
    final existed = _pendingRemoteDeletes.containsKey(routeId);
    final prevOwner = existed ? _pendingRemoteDeletes[routeId] : null;
    if (existed &&
        prevOwner == ownerUserId &&
        !_ownRowDeletes.contains(routeId)) {
      return;
    }
    _pendingRemoteDeletes[routeId] = ownerUserId;
    _ownRowDeletes.remove(routeId);
    _clearedRemoteDeletes.remove(routeId);
    await _persistPendingRemoteDeletes();
    notifyListeners();
  }

  /// Bulk variant for the routes_screen batch-delete path — folds N
  /// failures into a single sidecar write + single notify.
  Future<void> markManyPendingRemoteDelete(
    Iterable<String> routeIds, {
    String? ownerUserId,
  }) =>
      _serialised(() => _markManyPendingRemoteDelete(routeIds, ownerUserId));

  Future<void> _markManyPendingRemoteDelete(
      Iterable<String> routeIds, String? ownerUserId,
      {bool ownRow = false}) async {
    var changed = false;
    for (final id in routeIds) {
      final existed = _pendingRemoteDeletes.containsKey(id);
      final prevOwner = existed ? _pendingRemoteDeletes[id] : null;
      if (!existed ||
          prevOwner != ownerUserId ||
          _ownRowDeletes.contains(id) != ownRow) {
        _pendingRemoteDeletes[id] = ownerUserId;
        ownRow ? _ownRowDeletes.add(id) : _ownRowDeletes.remove(id);
        _clearedRemoteDeletes.remove(id);
        changed = true;
      }
    }
    if (!changed) return;
    await _persistPendingRemoteDeletes();
    notifyListeners();
  }

  /// The routes here that belong to [userId]: tagged as saved by it, or
  /// untagged and the account's own on the server. A tag with no route left is
  /// among them, from an erasure that was cut short.
  Set<String> routeIdsOwnedBy(String userId) => {
        for (final e in _ownerTags.entries)
          if (e.value == userId) e.key,
        for (final r in _routes)
          if (r.userId == userId && ownerTag(r.id).isEmpty) r.id,
      };

  /// Remove everything here that belongs to [userId], whose account the server
  /// has confirmed deleted. False when a route file could not be removed; that
  /// route keeps its tag, so the next call tries it again.
  Future<bool> eraseOwner(String userId) => _serialised(() async {
        if (userId.isEmpty) return true;
        _erasedOwners.add(userId);
        var complete = true;
        final ids = routeIdsOwnedBy(userId);
        try {
          await _deleteMany(ids);
        } catch (_) {
          // One file that will not go must not keep the rest.
          for (final id in ids) {
            try {
              await _deleteMany([id]);
            } catch (e) {
              debugPrint('Account erasure: route not removed: $e');
              complete = false;
            }
          }
        }
        if (_moves.any((m) => m.owner == userId)) {
          try {
            await _writeMoves([
              for (final m in _moves)
                if (m.owner != userId) m,
            ]);
          } catch (e) {
            debugPrint('Account erasure: moved route ids not removed: $e');
            complete = false;
          }
        }
        final gone = {
          for (final e in _deletedUnsent)
            if (e.startsWith('$userId/')) e,
        };
        if (gone.isNotEmpty) {
          _deletedUnsent.removeAll(gone);
          _deletedUnsentCleared.addAll(gone);
          await _persistDeletedUnsent();
        }
        final queued = {
          for (final e in _pendingRemoteDeletes.entries)
            if (e.value == userId) e.key,
        };
        if (queued.isNotEmpty) {
          queued.forEach(_pendingRemoteDeletes.remove);
          _clearedRemoteDeletes.addAll(queued);
          await _persistPendingRemoteDeletes();
          notifyListeners();
        }
        return complete;
      });

  /// Drop a route id from the retry queue. Called by the SyncService
  /// after a successful retry, or by the user if they purge the
  /// orphan locally.
  Future<void> clearPendingRemoteDelete(String routeId) =>
      _serialised(() => _clearPendingRemoteDelete(routeId));

  Future<void> _clearPendingRemoteDelete(String routeId) async {
    // containsKey guard, not `remove() != null` — entries can have a
    // null value (untagged / legacy) and Map.remove returns the value,
    // which would silently skip the persistence + notify for those.
    if (!_pendingRemoteDeletes.containsKey(routeId)) return;
    _pendingRemoteDeletes.remove(routeId);
    _clearedRemoteDeletes.add(routeId);
    await _persistPendingRemoteDeletes();
    notifyListeners();
  }

  /// The runner saved these again, so a delete still queued must not take them.
  /// Another account's stays: the row it is for is its own.
  Future<void> _cancelDeletes(Iterable<String> routeIds) async {
    for (final id in routeIds) {
      final owner = _pendingRemoteDeletes[id];
      if (owner == null || owner == _activeOwner) {
        await _clearPendingRemoteDelete(id);
      }
    }
  }

  /// [_cancelDeletes] for a route saved again signed out, when it was not yet
  /// known whose it is. One noted as deleted unsent and held here all the same
  /// was saved after its delete.
  Future<void> cancelDeletesOfSavedAgain(String? userId) =>
      _serialised(() async {
        for (final id in pendingRemoteDeletesForUser(userId)) {
          if (_neverPushed(id) &&
              ownerTag(id).isEmpty &&
              _deletedUnsent.contains('$userId/$id')) {
            await _clearPendingRemoteDelete(id);
          }
        }
      });

  /// Ids this process has cleared from [_pendingRemoteDeletes] since its
  /// last successful sidecar write. Needed because the merge can't read a
  /// removal out of absence — see [_persistPendingRemoteDeletes]
  /// (decisions.md § 303).
  final Set<String> _clearedRemoteDeletes = <String>{};

  /// Merge, never replace, under the cross-process sidecar lock — see
  /// decisions.md § 303. This sidecar was added after § 303 landed and
  /// originally used a whole-map overwrite; extended here to the same
  /// read-merge-write-under-lock shape the run store's equivalent sidecar
  /// and this store's other three sidecars already use, for the same
  /// reason: `background_sync.dart` runs a second `LocalRouteStore` over
  /// this directory, and a dropped entry here is a route delete that never
  /// retries.
  ///
  /// Additions always win; removals travel via [_clearedRemoteDeletes]
  /// rather than by absence, because absence can't distinguish "I cleared
  /// this" from "the other instance queued this while I was running".
  Future<void> _persistPendingRemoteDeletes() async {
    await _serialised(() async {
      final disk = await _readPendingRemoteDeletes();
      final merged = <String, String?>{
        for (final e in (disk?.owners ?? const <String, String?>{}).entries)
          if (!_clearedRemoteDeletes.contains(e.key)) e.key: e.value,
      }..addAll(_pendingRemoteDeletes);
      final ownRow = [
        for (final id in merged.keys)
          if ((_pendingRemoteDeletes.containsKey(id)
                  ? _ownRowDeletes
                  : disk!.ownRow)
              .contains(id))
            id,
      ];
      try {
        if (merged.isEmpty) {
          if (_pendingRemoteDeletesFile.existsSync()) {
            await _pendingRemoteDeletesFile.delete();
          }
          _clearedRemoteDeletes.clear();
          return;
        }
        await writeJsonAtomic(_pendingRemoteDeletesFile, {
          kLocalStoreVersionKey: kLocalStoreSchemaVersion,
          'deletes': merged,
          if (ownRow.isNotEmpty) 'own_row_only': ownRow,
        });
        _clearedRemoteDeletes.clear();
      } catch (e) {
        debugPrint(
            'Failed to persist pending_remote_route_deletes sidecar: $e');
      }
    });
  }

  Future<void> _loadPendingRemoteDeletes() async {
    _pendingRemoteDeletes.clear();
    _ownRowDeletes.clear();
    _clearedRemoteDeletes.clear();
    final loaded = await _readPendingRemoteDeletes();
    if (loaded == null) return;
    _pendingRemoteDeletes.addAll(loaded.owners);
    _ownRowDeletes.addAll(loaded.ownRow);
  }

  Future<({Map<String, String?> owners, Set<String> ownRow})?>
      _readPendingRemoteDeletes() async {
    final file = _pendingRemoteDeletesFile;
    if (!file.existsSync()) return null;
    try {
      final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      if (data['deletes'] is Map) {
        final raw = data['deletes'] as Map;
        final out = <String, String?>{};
        for (final entry in raw.entries) {
          final key = canonicalRouteId(entry.key as String);
          final value = entry.value;
          out[key] = value is String ? value : null;
        }
        final ownRow = data['own_row_only'];
        return (
          owners: out,
          ownRow: {
            if (ownRow is List)
              for (final id in ownRow)
                if (id is String) canonicalRouteId(id),
          },
        );
      }
      return null;
    } catch (e) {
      debugPrint('Failed to read pending_remote_route_deletes sidecar: $e');
      return null;
    }
  }

  Future<void> _loadAll() async {
    _routes = [];
    _syncedIdsCleared.clear();
    _offlinePinnedCleared.clear();
    _ownerTagsTouched.clear();
    _pendingEditsCleared.clear();
    _pendingMarkersCleared.clear();
    final dir = _dir;
    if (dir == null) return; // init() not yet completed — nothing to load.
    sweepStoreScratchFiles(dir,
        onError: (m) => debugPrint('local_route_store: $m'));
    // listSync is intentional — see LocalRunStore._loadAll for the
    // explanation (async _dir.list() deadlocks under `testWidgets`).
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .where((f) => !f.path.endsWith(_syncedIdsFilename))
        .where((f) => !f.path.endsWith(_offlinePinnedIdsFilename))
        .where((f) => !f.path.endsWith(_ownerTagsFilename))
        .where((f) => !f.path.endsWith(_pendingRemoteDeletesFilename))
        .where((f) => !f.path.endsWith(_pendingEditsFilename))
        .where((f) => !f.path.endsWith(_pendingMarkersFilename))
        .where((f) => !f.path.endsWith(_choiceKnownFilename))
        .where((f) => !f.path.endsWith(_movesFilename))
        .where((f) => !f.path.endsWith(_deletedUnsentFilename))
        .where((f) => !f.path.endsWith(_presumedSyncedFilename))
        .where((f) => !isLegacyRouteId(_idOfFile(f)))
        .toList();
    files.addAll([
      for (final e in _unmigratedFiles.entries)
        if (e.value.existsSync() && _filesIn(dir).existing(e.key) == null)
          e.value,
    ]);

    // Read all files in parallel — cold-start is bounded by the slowest
    // single read, not the sum of them. Same pattern as LocalRunStore.
    final loaded = await Future.wait(
      files.map(_readRouteFile),
      eagerError: false,
    );
    for (final route in loaded) {
      if (route != null) _routes.add(route);
    }
    notifyListeners();
  }

  static String _idOfFile(File file) {
    final name = file.uri.pathSegments.last;
    return name.endsWith('.json')
        ? name.substring(0, name.length - '.json'.length)
        : name;
  }

  Future<Route?> _readRouteFile(File file) async {
    try {
      final raw = await file.readAsString();
      final data = jsonDecode(raw) as Map<String, dynamic>;
      // Forward-migration hook: v1 stamps `_v` as a flat key alongside the
      // route fields; legacy (v0) files are a bare Route.toJson(). Both
      // parse — Route.fromJson ignores the `_v` key — so the read is a
      // pass-through today. A future incompatible change bumps
      // kLocalStoreSchemaVersion and branches on this version.
      final version = localStoreRecordVersion(data);
      if (version > kLocalStoreSchemaVersion) {
        debugPrint(
            'local_route_store: ${file.path} has _v=$version (> $kLocalStoreSchemaVersion); reading known fields only');
      }
      final id = data['id'];
      if (id is String && !_filesIn(file.parent).names(canonicalRouteId(id))) {
        debugPrint('local_route_store: ${file.path} holds an id that cannot '
            'name a file; not loaded');
        return null;
      }
      return Route.fromJson(
          id is String ? {...data, 'id': canonicalRouteId(id)} : data);
    } catch (e) {
      debugPrint('Failed to load route file ${file.path}: $e');
      return null;
    }
  }

  /// On cold-start, restore the synced-ids sidecar. When the sidecar
  /// is absent (first run, or upgrading from a pre-sync-tracking
  /// build), default every existing route to synced — the routes were
  /// already on disk before sync tracking existed, so they're
  /// presumed-pushed. Without this, the first sync after upgrade
  /// would re-push the user's entire route library.
  ///
  /// [neverPushed] are the routes just moved off a clock-time id. The server
  /// refused every push of one, so neither default covers them.
  Future<void> _loadSyncedIds({Set<String> neverPushed = const {}}) async {
    final dir = _dir;
    if (dir == null) return;
    _syncedIds.clear();
    _presumptionSettled = true;
    _presumedCleared.clear();
    _presumedSynced
      ..clear()
      ..addAll(await _readIdSet(_presumedSyncedFile) ?? const <String>{});
    final file = _syncedIdsFile;
    if (!file.existsSync()) {
      // Pre-existing routes count as synced for the upgrade path.
      _syncedIds
        ..addAll(_routes.map((r) => r.id))
        ..removeAll(neverPushed)
        ..removeAll(_unmigratedFiles.keys);
      return;
    }
    final parsed = await _readSyncedIdsFromDisk();
    if (parsed != null) {
      _syncedIds.addAll(parsed);
      return;
    }
    // Fail CLOSED to the same presumed-synced default the absent-file branch
    // uses. An empty set means "every route is unsynced", which makes
    // drainUnsyncedRoutes push the entire library and then tagRoutesOwner stamp
    // every pushed route as the CURRENT user — so on a shared device whose
    // routes are still untagged, an unreadable sidecar silently copies user A's
    // whole route library into user B's cloud account and drops it out of A's
    // local view. A re-push we skipped is recoverable; a cross-account transfer
    // is not.
    _syncedIds
      ..clear()
      ..addAll(_routes.map((r) => r.id))
      ..removeAll(neverPushed)
      ..removeAll(_unmigratedFiles.keys);
    _presumptionSettled = false;
    _presumedSynced.addAll(_syncedIds);
  }

  /// Before the first write of the list since it could not be read. When it can
  /// be read after all, what it says stands; otherwise what was presumed is
  /// noted beside it. False when that could not be written: the list must then
  /// stay as it is, or the next launch takes what was presumed for the truth.
  Future<bool> _settlePresumption() async {
    if (_presumptionSettled) return true;
    final disk = await _readSyncedIdsFromDisk();
    if (disk != null) {
      _syncedIds.removeAll(_presumedSynced.difference(disk));
      // What the other isolate had to presume, in the list or not.
      _presumedSynced.retainAll(
          await _readIdSet(_presumedSyncedFile) ?? const <String>{});
    } else if (!await _persistPresumedSynced()) {
      return false;
    }
    return _presumptionSettled = true;
  }

  Future<bool> _persistPresumedSynced() =>
      _persistIdSetSidecar(
        filename: _presumedSyncedFilename,
        file: _presumedSyncedFile,
        live: _presumedSynced,
        cleared: _presumedCleared,
        readDisk: () => _readIdSet(_presumedSyncedFile),
        pruneMissing: true,
      );

  /// Parse half of [_loadSyncedIds]: the ids the sidecar actually records, or
  /// null when the file is absent / unreadable / malformed. Deliberately
  /// WITHOUT the presumed-synced fallback, which belongs only on cold load —
  /// a merge that inherited it would mark every local route synced. A
  /// clock-time id is dropped: "Save for offline" recorded one as synced, but
  /// the server can never have held it.
  Future<Set<String>?> _readSyncedIdsFromDisk() async {
    final file = _syncedIdsFile;
    if (!file.existsSync()) return null;
    try {
      final data = jsonDecode(await file.readAsString());
      if (data is Map && data['ids'] is List) {
        return {
          for (final id in data['ids'] as List)
            if (id is String && !isLegacyRouteId(id)) id,
        };
      }
      debugPrint('Synced route ids sidecar has an unexpected shape');
    } catch (e) {
      debugPrint('Failed to load synced route ids sidecar: $e');
    }
    return null;
  }

  Future<Map<String, String>?> _readOwnerTagsFromDisk() async {
    final file = _ownerTagsFile;
    if (!file.existsSync()) return null;
    try {
      final data = jsonDecode(await file.readAsString());
      if (data is Map && data['tags'] is Map) {
        final out = <String, String>{};
        (data['tags'] as Map).forEach((id, owner) {
          if (id is String && owner is String) {
            out[canonicalRouteId(id)] = owner;
          }
        });
        return out;
      }
    } catch (e) {
      debugPrint('Failed to load route owner tags sidecar: $e');
    }
    return null;
  }

  Future<Set<String>?> _readOfflinePinnedFromDisk() async =>
      (await _readIdSet(_offlinePinnedIdsFile))?.map(canonicalRouteId).toSet();

  Future<Set<String>?> _readPendingEditsFromDisk() =>
      _readIdSet(_pendingEditsFile);

  Future<Set<String>?> _readIdSet(File file) async {
    if (!file.existsSync()) return null;
    try {
      final data = jsonDecode(await file.readAsString());
      if (data is Map && data['ids'] is List) {
        return (data['ids'] as List).whereType<String>().toSet();
      }
    } catch (e) {
      debugPrint('Failed to load ${file.uri.pathSegments.last}: $e');
    }
    return null;
  }

  /// Merge-write one id-set sidecar. [live] is this process's
  /// current set, [cleared] the ids it has deliberately dropped since the last
  /// successful write.
  ///
  /// Additions always win and removals travel by the explicit ledger, because
  /// absence on disk equally means "the other isolate hasn't heard of it yet".
  /// That asymmetry is the one the route store already chose on cold load
  /// (`_loadSyncedIds` fails closed to presumed-synced): a re-push we skipped
  /// is recoverable, a route pushed into the wrong cloud account is not.
  ///
  /// [pruneMissing] bounds sidecar growth the way
  /// `LocalRunStore._persistSyncedIds` does — an id for a route this process
  /// no longer holds AND whose file is gone is dropped. Off for the offline
  /// pins, which are a forward-looking intent set: pinning an id before its
  /// route lands is supported.
  Future<bool> _persistIdSetSidecar({
    required String filename,
    required File file,
    required Set<String> live,
    required Set<String> cleared,
    required Future<Set<String>?> Function() readDisk,
    required bool pruneMissing,
  }) async {
    final dir = await _ensureDir();
    final known = _routes.map((r) => r.id).toSet();
    if (pruneMissing) live.retainWhere(known.contains);
    return _serialised(() async {
      final merged = <String>{...live};
      for (final id in await readDisk() ?? const <String>{}) {
        if (cleared.contains(id)) continue;
        // An id this process has never heard of is the other isolate's newer
        // view; the route FILE is the process-independent liveness test.
        if (!pruneMissing ||
            known.contains(id) ||
            _filesIn(dir).existing(id) != null) {
          merged.add(id);
        }
      }
      try {
        await writeJsonAtomic(file, {
          kLocalStoreVersionKey: kLocalStoreSchemaVersion,
          'ids': merged.toList(),
        });
        cleared.clear();
        return true;
      } catch (e) {
        // Not fatal — the in-memory set is still correct for this
        // session; the next sync attempt will write it again.
        debugPrint('local_route_store: failed to persist $filename: $e');
        return false;
      }
    });
  }

  Future<void> _persistSyncedIds() async {
    if (!await _settlePresumption()) return;
    await _persistIdSetSidecar(
      filename: _syncedIdsFilename,
      file: _syncedIdsFile,
      live: _syncedIds,
      cleared: _syncedIdsCleared,
      readDisk: _readSyncedIdsFromDisk,
      pruneMissing: true,
    );
    // Only behind the list: until it has let go of an id on disk, what was
    // presumed of it is all that says it may be unsent.
    if (_presumedCleared.isNotEmpty && _syncedIdsCleared.isEmpty) {
      await _persistPresumedSynced();
    }
  }

  Future<void> _loadOfflinePinnedIds() async {
    if (_dir == null) return;
    _offlinePinnedIds
      ..clear()
      ..addAll(await _readOfflinePinnedFromDisk() ?? const <String>{});
  }

  Future<void> _persistOfflinePinnedIds() => _persistIdSetSidecar(
        filename: _offlinePinnedIdsFilename,
        file: _offlinePinnedIdsFile,
        live: _offlinePinnedIds,
        cleared: _offlinePinnedCleared,
        readDisk: _readOfflinePinnedFromDisk,
        pruneMissing: false,
      );

  Future<void> _loadPendingEdits() async {
    _pendingEdits
      ..clear()
      ..addAll(await _readPendingEditsFromDisk() ?? const <String>{});
  }

  Future<void> _loadPendingMarkers() async {
    final known = {for (final r in _routes) r.id};
    _pendingMarkers
      ..clear()
      ..addAll(await _readPendingMarkers() ?? const {})
      ..removeWhere((id, _) => !known.contains(id));
  }

  Future<Map<String, List<PendingRouteMarker>>?> _readPendingMarkers() async {
    final file = _pendingMarkersFile;
    if (!file.existsSync()) return null;
    try {
      final data = jsonDecode(await file.readAsString());
      if (data is! Map || data['routes'] is! Map) return null;
      return {
        for (final e in (data['routes'] as Map).entries)
          if (e.key is String && e.value is List)
            e.key as String: [
              for (final m in e.value as List)
                if (PendingRouteMarker.fromJson(m) case final marker?) marker,
            ],
      };
    } catch (e) {
      debugPrint('Failed to read pending_route_markers sidecar: $e');
      return null;
    }
  }

  /// Merge, never replace, for the reason [_persistIdSetSidecar] gives.
  Future<void> _persistPendingMarkers() async {
    await _serialised(() async {
      final merged = {
        for (final e in (await _readPendingMarkers() ?? const {}).entries)
          if (!_pendingMarkersCleared.contains(e.key)) e.key: e.value,
        ..._pendingMarkers,
      };
      try {
        if (merged.isEmpty) {
          if (_pendingMarkersFile.existsSync()) {
            await _pendingMarkersFile.delete();
          }
        } else {
          await writeJsonAtomic(_pendingMarkersFile, {
            kLocalStoreVersionKey: kLocalStoreSchemaVersion,
            'routes': {
              for (final e in merged.entries)
                e.key: [for (final m in e.value) m.toJson()],
            },
          });
        }
        _pendingMarkersCleared.clear();
      } catch (e) {
        debugPrint('Failed to persist pending_route_markers sidecar: $e');
      }
    });
  }

  Future<void> _persistPendingEdits() => _persistIdSetSidecar(
        filename: _pendingEditsFilename,
        file: _pendingEditsFile,
        live: _pendingEdits,
        cleared: _pendingEditsCleared,
        readDisk: _readPendingEditsFromDisk,
        pruneMissing: false,
      );

  /// Absent sidecar (first run, pre-tag upgrade) leaves the map empty:
  /// every existing route reads as untagged → visible to any account,
  /// the same presumed-shared default the §67 run tag chose.
  Future<void> _loadOwnerTags() async {
    final dir = _dir;
    if (dir == null) return;
    _ownerTags
      ..clear()
      ..addAll(await _readOwnerTagsFromDisk() ?? const <String, String>{});
  }

  /// Merge-write the §67 owner tags under the sidecar lock.
  ///
  /// A map can't carry removals in absence either, so only the keys this
  /// process actually touched override the on-disk map — otherwise a
  /// foreground `save()` from a snapshot taken before the WorkManager
  /// isolate's `tagRoutesOwner` reverts that route to untagged, and an
  /// untagged route is visible to (and drainable by) every account on a
  /// shared device. That is the unrecoverable direction: the next account's
  /// drain copies the other user's route into their cloud account.
  Future<void> _persistOwnerTags() async {
    final dir = await _ensureDir();
    await _serialised(() async {
      final merged = <String, String>{
        ...?await _readOwnerTagsFromDisk(),
      };
      for (final id in _ownerTagsTouched) {
        final tag = _ownerTags[id];
        if (tag == null) {
          merged.remove(id);
        } else {
          merged[id] = tag;
        }
      }
      final known = _routes.map((r) => r.id).toSet();
      merged.removeWhere((id, _) =>
          !known.contains(id) && _filesIn(dir).existing(id) == null);
      try {
        await writeJsonAtomic(_ownerTagsFile, {
          kLocalStoreVersionKey: kLocalStoreSchemaVersion,
          'tags': merged,
        });
        _ownerTagsTouched.clear();
      } catch (e) {
        // Not fatal — the in-memory map is still correct for this session.
        debugPrint('Failed to persist route owner tags sidecar: $e');
      }
    });
  }
}
