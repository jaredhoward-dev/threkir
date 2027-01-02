import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'backend_timeout.dart';
import 'deleted_items.dart';
import 'row_file.dart';

/// Sync state for a single offline-first row. Mirrors the lifecycle of an
/// offline CRUD entry: a freshly-created row is `pendingCreate` until the
/// INSERT succeeds; an edit becomes `pendingUpdate`; a deleted row is kept
/// as a tombstone with `pendingDelete` until the server DELETE returns 2xx.
///
/// Shared by the per-row stores (gear / gym / food) via the
/// `GearSyncState` / `GymSyncState` / `FoodSyncState` typedef aliases so the
/// store tests + screens keep their existing names.
enum SyncState { synced, pendingCreate, pendingUpdate, pendingDelete }

extension SyncStateWire on SyncState {
  String get wire {
    switch (this) {
      case SyncState.synced:
        return 'synced';
      case SyncState.pendingCreate:
        return 'pending_create';
      case SyncState.pendingUpdate:
        return 'pending_update';
      case SyncState.pendingDelete:
        return 'pending_delete';
    }
  }
}

SyncState syncStateFromWire(String? s) {
  switch (s) {
    case 'pending_create':
      return SyncState.pendingCreate;
    case 'pending_update':
      return SyncState.pendingUpdate;
    case 'pending_delete':
      return SyncState.pendingDelete;
    case 'synced':
    default:
      return SyncState.synced;
  }
}

/// The shape every per-row stored entry exposes to [OfflineSyncStore]. The
/// concrete stores ([StoredGear] / [StoredGymWorkout] / [StoredFood]) carry
/// their own typed fields on top of this.
abstract class SyncEntry {
  String get id;
  SyncState get syncState;
  DateTime get lastModifiedAt;
  bool get isTombstone;
  Map<String, dynamic> toJson();
}

/// True when [at] falls outside the half-open fetch window `[start, end)`.
///
/// A windowed [OfflineSyncStore.replaceFromServer]-style refresh may only prune
/// a synced row the fetch COULD have returned; a row outside the window is
/// absent because it was never asked for, not because the server deleted it.
/// This is the one place that decides which, because the half-open convention
/// is the whole contract: three stores carried the predicate — two byte for
/// byte, one open-coded with the `end` bound dropped — and a drift on any one
/// of them changes which synced rows a refresh is allowed to clobber, with
/// nothing in the tree comparing them.
///
/// A null [at] cannot be placed, so it is in-window and therefore eligible for
/// prune, which is what preserves the full-replace contract when both bounds
/// are null. Compares absolute instants, so a UTC timestamp and a local window
/// bound compare correctly.
bool outsideFetchWindow(DateTime? at, DateTime? start, DateTime? end) {
  if (at == null) return false;
  if (start != null && at.isBefore(start)) return true;
  if (end != null && !at.isBefore(end)) return true;
  return false;
}

/// Where a full page of the newest rows, dated [dates], stops speaking for the
/// rest: a row before this may be past the page. Rows written together share
/// one time and the page can end partway through them, so the oldest time on it
/// is itself before the bound. Null when no row is dated.
DateTime? startOfFullPage(Iterable<DateTime?> dates) {
  DateTime? oldest;
  for (final at in dates) {
    if (at != null && (oldest == null || at.isBefore(oldest))) oldest = at;
  }
  return oldest?.add(const Duration(microseconds: 1));
}

// The strict ISO reader both named readers below go through, `parseIsoStrict`,
// lives in `core_models` (decisions § 1377) rather than here: the same
// `DateTime.tryParse` rollover reaches the stores' neighbours —
// `local_run_store`, `social_service`, `race_controller` — and the row DTOs in
// that package, and a second copy here would be the divergence it exists to
// remove. The two readers differ only in the `.toUtc()`, and that difference is
// the whole contract.

/// Reads a `timestamptz` column off a row map as an absolute instant,
/// normalised to UTC.
///
/// The UTC step is the reason this is not a bare [DateTime.tryParse]:
/// `tryParse` answers with a LOCAL `DateTime` whenever the text carries no
/// zone designator, and every value read here is re-serialised through
/// `toIso8601String()`, which then writes no zone designator either. The next
/// reader re-anchors that wall clock in whatever zone it is in — Postgres
/// among them, since it resolves a zone-less literal in the session's own
/// TimeZone, so a stored crossing pushed from a device two hours east of UTC
/// would land two hours off.
///
/// NOT for a `date` column. `gear.purchased_at` / `gear.retired_at` are
/// `date`, whose zone-less text is a calendar DAY rather than an instant:
/// parsing it gives local midnight, and converting THAT to UTC moves the day
/// itself for every device AHEAD of UTC. Use [parseCalendarDate] for those
/// (decisions § 1289, whose prose has that hemisphere backwards — § 1344).
DateTime? parseServerTimestamp(dynamic v) => parseIsoStrictValue(v)?.toUtc();

/// Reads a `date` column off a row map as the calendar DAY it names, at local
/// midnight.
///
/// Deliberately NOT normalised to UTC, and that omission is load-bearing:
/// `gear.purchased_at` / `gear.retired_at` are `date` columns whose zone-less
/// text is a calendar day rather than an instant, so `.toUtc()` would move the
/// day itself for every device AHEAD of UTC — local midnight at +03:00 is
/// 21:00 the previous day, so a shoe bought on the 3rd would read as bought on
/// the 2nd and `gearBackfillCandidates` would drop the purchase day's own
/// runs. (§ 1289 states this hemisphere backwards; measured in § 1344, and a
/// west-of-Greenwich test runner cannot tell the two apart because there the
/// day does NOT move.) Shared here rather
/// than kept as a private static so the family has two named readers with
/// their difference stated once, instead of one reader plus an exception.
DateTime? parseCalendarDate(dynamic v) => parseIsoStrictValue(v);

/// The clock a record gets when it carries none this build can read.
///
/// The epoch, because the one thing an UNKNOWN clock must not do is win
/// (decisions § 1342). It loses every `isAfter` comparison there is, which is
/// the honest answer in both directions.
final DateTime kUnknownStoredClock = DateTime.utc(1970);

/// The modification clock a stored record carries, or [kUnknownStoredClock]
/// when it carries none this build can read.
///
/// Seven `fromJson` factories spelled this out, each casting the field with
/// `as String?` before parsing it. So an absent clock, an empty one and an
/// unparseable one all fell back to a value, while a clock of the wrong TYPE
/// threw — and the load and restore paths both catch, so the whole record was
/// discarded instead. Nothing chose that: a record is not worth less than its
/// clock, and on the restore path the record came out of a backup archive
/// carrying work that exists nowhere else (decisions § 1290).
///
/// The value that fallback yields was `now`, which is a confident wrong
/// answer rather than an absent one. `now` is later than every
/// `last_modified_at` the server will ever have stamped, so a `synced` row
/// handed it wins `local.lastModifiedAt.isAfter(serverTs)` in every
/// subsequent `replaceFromServer`; `rewriteAll` then persists that clock, so
/// the row goes on winning across launches and the server copy can never
/// reach it. It also sorts such a record to the HEAD of the three
/// most-recently-modified lists (routines, recipes, meal templates), claiming
/// it is the freshest thing the user owns. The epoch loses both, and loses
/// nothing that matters: `replaceFromServer` preserves every non-`synced` row
/// before the comparison runs, so unsent work is still kept and still pushed
/// (decisions § 1342).
DateTime storedClockOrEpoch(dynamic v) =>
    parseServerTimestamp(v) ?? kUnknownStoredClock;

/// What the server said of rows a full page or a window did not hold: the [ids]
/// it was asked about, and those of them it still has.
typedef AskedRows<R> = ({Set<String> ids, List<R> rows});

/// How many such rows one refresh asks about. The rest stay as they are until
/// the next one, which has fewer to ask.
const int kMaxAskedRows = 200;

/// Disk-backed per-row sync-state machine shared by the gear / gym / food
/// stores (decisions §73 + §122). One JSON file per row under
/// `<appDocs>/<storeSubdir>/`, an in-memory `ChangeNotifier` so screens
/// refresh on every mutation, and an on-demand drain (sign-in, connectivity
/// return, manual pull-to-refresh) in create → update → delete order.
///
/// Subclasses supply the entry type [S] and the four hooks: how to parse a
/// stored record off disk ([entryFromJson]), how to clone an entry into the
/// `synced` state without bumping its modification clock ([asSynced]), and
/// the three server-push calls ([pushCreate] / [pushUpdate] / [pushDelete]).
/// Everything else — the file IO, the crash-atomic `_rewriteAll`, the UUID
/// mint, the drain loop — lives here.
///
/// `LocalRunStore` / `LocalRouteStore` deliberately do NOT extend this: they
/// use a sidecar sync-state model keyed on a per-run clock, not the per-row
/// file model (decisions §122).
abstract class OfflineSyncStore<S extends SyncEntry> extends ChangeNotifier {
  static final Random _rand = Random.secure();

  Directory? dir;
  final Map<String, S> rowsById = <String, S>{};

  /// Last-known on-disk JSON per row id. Lets [rewriteAll] skip re-writing a
  /// row whose serialized content is byte-identical to what's already on disk
  /// (the overwhelmingly common pull-to-refresh case where the server returns
  /// the same rows) — turning a populated refresh from N forced fsync writes
  /// into 0. Populated on cold-load + every write; a skipped row keeps its
  /// existing file, so the crash-atomic write-before-prune contract is intact.
  final Map<String, String> _writtenJson = <String, String>{};

  /// Serialises every directory-mutating operation this store performs.
  ///
  /// Each public write below owns a whole directory transition: [persist]
  /// writes a row file then the index, [dropRow] removes a row file then
  /// rewrites the index, [rewriteAll] writes every row then prunes what is
  /// left, [clear] deletes every file outright, and [loadAll] rebuilds the
  /// resident state from what it finds. Every caller awaits its own call, but
  /// two callers over one store are ordinary — a screen firing a save
  /// unawaited, a connectivity return draining while the user edits, sign-out
  /// landing mid-save — and nothing ordered them against each other.
  ///
  /// Two measured interleavings. [clear] deletes EVERY file in the directory,
  /// including the `.tmp` sibling of an in-flight [persist], so that write's
  /// `rename` then failed with a `PathNotFoundException` naming a temp path
  /// its caller has never heard of. Worse, and silent: a delete that overtook
  /// an in-flight write to the same id renamed the row's file back into place
  /// AFTER the delete removed it, leaving `rowsById` saying the row was gone
  /// and the next cold-load resurrecting it — no exception anywhere.
  ///
  /// A whole-directory chain rather than a per-id lock, because [clear],
  /// [rewriteAll], [loadAll] and the index flush are directory-wide: per-id
  /// exclusion would still let each of them race a row write. Ordering costs
  /// nothing here — these are single small files, and every existing caller
  /// already awaited them one at a time.
  ///
  /// Keyed on the directory, NOT on the instance, because the interleaving
  /// that matters is between two instances: the sign-out wipe constructs a
  /// throwaway store per screen-owned type precisely because all instances of
  /// a type share one on-disk directory (`offline_store_wipe.dart`), so a
  /// per-instance chain would have left its [clear] free to race the live
  /// screen's write. `serialiseStoreWrite` holds that shape for the sibling
  /// file stores too (§ 828); a separate isolate is out of reach of any
  /// in-process lock, which is what `kAtomicOrphanMinAge` already allows for.
  String get _chainKey =>
      dir?.path ?? 'uninitialised:${identityHashCode(this)}';

  Future<T> _serialised<T>(Future<T> Function() body) =>
      _whileRunning(() => serialiseStoreWrite(_chainKey, body));

  /// Work of this store's that has not ended, queued writes among it.
  int _running = 0;

  Future<T> _whileRunning<T>(Future<T> Function() body) async {
    _running++;
    try {
      return await body();
    } finally {
      _running--;
    }
  }

  /// Whether another store has to leave this one's rows to it. One that has
  /// closed keeps them until nothing of it is running (decisions § 3457).
  bool get _isOpen => !_closed || _running > 0;

  /// Test-only: a future that completes once every write queued so far has
  /// finished. A widget test whose UI signal is the in-memory row (which
  /// [persist] installs synchronously, before its file write) is otherwise
  /// free to tear its temp directory down under a write still in flight.
  ///
  /// Only awaitable when the write it waits on was queued from inside
  /// `tester.runAsync`; after a fake-zone tap, wait on an observable
  /// outcome with `pumpUntil` instead. The wait is bounded and reports
  /// itself rather than hanging when it is not (decisions § 1093).
  @visibleForTesting
  Future<void> debugWritesSettled() => storeWritesSettled(_chainKey);

  /// Rows whose INSERT may have reached the server while they still read
  /// `pendingCreate`: it is in flight, its answer was lost, or the row came
  /// from a backup of this account. Deleting one has to be said to the server
  /// too, or the row comes back with the next refresh.
  final Set<String> _createSent = <String>{};

  static const _createSentKey = 'create_sent';

  /// What the runner was told about each tombstone, so the drain keeps to it
  /// however much later it is sent.
  final Map<String, DeletePromise> _promises = {};

  static const _promiseKey = 'delete_promise';

  @protected
  DeletePromise deletePromiseOf(String id) =>
      _promises[id] ?? DeletePromise.none;

  /// What each tombstone changed in its row's record, so the row can come back
  /// with its clock and its unsent edit.
  final Map<String, Map<String, dynamic>> _beforeDelete = {};

  static const _beforeDeleteKey = 'before_delete';

  /// Told of each item a drain put back because it was promised as restorable
  /// and there was no trash to take it. Static because the answer can reach any
  /// store, long after the screen that deleted the item has gone.
  static void Function(DeletedItemKind kind, String name)? onDeleteNotKept;

  /// Rows whose delete the server answered by putting them in Recently
  /// deleted, for the screen that asked to say so.
  final Set<String> _trashed = <String>{};

  bool wentToTrash(String id) =>
      _trashed.contains(id) && !rowsById.containsKey(id);

  @protected
  void noteDeleteAnswer(String id, TrashMove answer) =>
      answer == TrashMove.moved ? _trashed.add(id) : _trashed.remove(id);

  /// Whether the server holds row [id]. False for a row never sent and for one
  /// whose INSERT has no answer yet.
  bool isOnServer(String id) => switch (rowsById[id]?.syncState) {
        SyncState.synced || SyncState.pendingUpdate => true,
        _ => false,
      };

  /// Whether nothing of row [id] has left this phone, so deleting it leaves no
  /// copy anywhere.
  bool isOnlyHere(String id) =>
      rowsById[id]?.syncState == SyncState.pendingCreate &&
      !_createSent.contains(id);

  Map<String, dynamic> _recordOf(S stored) => {
        ...stored.toJson(),
        if (stored.syncState == SyncState.pendingCreate)
          _createSentKey: _createSent.contains(stored.id),
        if (stored.isTombstone) ...{
          _promiseKey: ?_promises[stored.id]?.wire,
          _beforeDeleteKey: ?_beforeDelete[stored.id],
        },
      };

  int _wipes = 0;

  StoreEra _era = StoreEra._();

  /// The one now, for a caller that has just read a row of it.
  StoreEra get era => _era;

  /// How many times [clear] has emptied this store.
  @protected
  int get wipes => _wipes;

  /// Who is signed in, wired by `main` like the run store's. Static because
  /// screens open stores of their own.
  static String? Function()? currentUserIdProvider;

  /// Taken when an action begins: a form as it opens, anything else before its
  /// first await. Every write that makes a row asks for one and is refused when
  /// the account has signed out since, unless the same one is back (decisions
  /// § 3475, § 3512). `account_mark_guard_test.dart` checks where it is taken.
  AccountMark accountMark() =>
      AccountMark._(this, _era, currentUserIdProvider?.call());

  /// Throws unless [mark] may still write. Asked in the turn of the write chain
  /// that writes, or a [clear] queued ahead of it goes unseen.
  @protected
  void requireMark(AccountMark mark) {
    if (!identical(mark._store, this)) {
      throw ArgumentError('$debugLabel: this mark is of another store');
    }
    if (!mark.mayWrite) {
      throw StateError('$debugLabel: signed out since this was begun');
    }
  }

  /// Says that the server may hold row [id] although this phone is about to
  /// keep it as one never sent, so a delete of it is sent too.
  @protected
  void noteMayBeSent(String id) => _createSent.add(id);

  /// Keeps [stored], a row made here, unless a sign-out came after [mark].
  @protected
  Future<void> addRow(S stored, AccountMark mark) => _serialised(() async {
        requireMark(mark);
        await persist(stored);
      });

  /// Reads from the server and hands the answer to [take] in one turn of the
  /// write chain, unless [clear] emptied the store since [read] began: the
  /// answer is then the departed account's, and nothing is written (decisions
  /// § 3430). The one way a screen fills this store, because a check left to
  /// each caller is one a caller forgets. Answers what was read, or null when
  /// a sign-out came first.
  ///
  /// An answer whose read began before the last one taken changes nothing, or
  /// the older of two would undo the newer (decisions § 3449). Pass [partial]
  /// for a read of some of the rows, one day or one event: it is taken
  /// whatever landed meanwhile, short of undoing the rows a newer one brought.
  Future<T?> refreshWith<T>(
    Future<T> Function() read,
    Future<void> Function(T answer) take, {
    bool partial = false,
  }) =>
      _whileRunning(() => _refreshWith(read, take, partial: partial));

  Future<T?> _refreshWith<T>(
    Future<T> Function() read,
    Future<void> Function(T answer) take, {
    required bool partial,
  }) async {
    requireInitialised('refreshWith');
    final before = _wipes;
    final meanwhile = _Meanwhile<S>(++_readsBegun, partial: partial);
    _readsOut.add(meanwhile);
    try {
      final answer = await read();
      return await _serialised(() async {
        if (before != _wipes) {
          debugPrint(
              '$debugLabel: an answer from before a sign-out was dropped');
          return null;
        }
        await _takeLeftUnsent();
        _taking = meanwhile;
        try {
          await take(answer);
        } finally {
          _taking = null;
        }
        return answer;
      });
    } finally {
      _readsOut.remove(meanwhile);
    }
  }

  /// Asks the server about rows [missing] from a full page or a window of
  /// dates, which a row that was moved off it is as much as a deleted one.
  /// Answers which ids it asked and those still there; a row not among the ids
  /// stays as it is. For inside the read of a [refreshWith]. Never throws: no
  /// answer names no ids.
  @protected
  Future<AskedRows<R>> askAbout<R>(
    Iterable<String> missing,
    Future<List<R>> Function(List<String> ids) ask,
  ) async {
    final ids = missing.take(kMaxAskedRows).toList();
    if (ids.isNotEmpty) {
      try {
        final rows = await ask(ids).timeout(kBackendLoadTimeout);
        return (ids: ids.toSet(), rows: rows);
      } catch (e) {
        debugPrint('$debugLabel: ${ids.length} rows an answer left out '
            'could not be asked about: $e');
      }
    }
    return (ids: <String>{}, rows: <R>[]);
  }

  static int _readsBegun = 0;

  /// Whether this store has already taken an answer read after the one it is
  /// being given, which it then leaves alone.
  @protected
  bool get answerOvertaken => _taking?.overtaken ?? false;

  /// Whether any open store over these files has taken an answer read after the
  /// one being taken, so what this one says of the whole account is out of
  /// date.
  @protected
  bool get answerOutdated => _taking?.outdated ?? false;

  /// One for each read out, told of every row that lands on the server or
  /// leaves it through any open store over these files.
  final Set<_Meanwhile<S>> _readsOut = {};

  /// What happened during the read whose answer is being taken.
  _Meanwhile<S>? _taking;

  void _noteMeanwhile(void Function(_Meanwhile<S> read) note) {
    for (final store in [this, ..._peers]) {
      store._readsOut.forEach(note);
    }
  }

  /// Makes this store's rows [taken], from an answer, and [kept], which it does
  /// not speak for, brought up to what the phone did while the answer was being
  /// read: a row sent since is on the account though the answer lacks it, and
  /// one deleted since is gone though the answer holds it. An answer read
  /// later, taken while this one was out, counts the same way (decisions
  /// § 3449).
  ///
  /// [whole] is false for a window of dates or a full page: a row missing from
  /// one may have moved out of it, so only the version it had is known gone.
  @protected
  void installAnswer(Map<String, S> taken, Map<String, S> kept,
      {bool whole = true}) {
    final next = {...taken, ...kept};
    final read = _taking;
    if (read != null) {
      next.removeWhere((id, row) =>
          row.syncState == SyncState.synced &&
          (read.gone.contains(id) || _sameVersion(read.left[id], row)));
      for (final MapEntry(key: id, value: sent) in read.sent.entries) {
        final merged = next.containsKey(id) ? null : mergedInto(next, sent);
        if (merged != null) {
          next[merged.id] = merged;
          continue;
        }
        final row = next[id] ?? rowsById[id];
        next[id] = row == null ||
                row.syncState == SyncState.synced &&
                    (read.written.contains(id) || supersedes(sent, row))
            ? sent
            : row;
      }
    }
    if (read != null) {
      final pruned = [
        for (final row in rowsById.values)
          if (row.syncState == SyncState.synced && !next.containsKey(row.id))
            row,
      ];
      _noteMeanwhile((older) {
        if (older.began >= read.began) return;
        older.outdated = true;
        if (!read.partial && !older.partial && _readsOut.contains(older)) {
          older.overtaken = true;
        }
        for (final id in taken.keys) {
          final row = next[id];
          if (row == null || row.syncState != SyncState.synced) continue;
          older.gone.remove(id);
          older.left.remove(id);
          older.sent[id] = row;
        }
        for (final row in pruned) {
          older.sent.remove(row.id);
          if (whole) {
            older.gone.add(row.id);
          } else {
            older.left[row.id] = row;
          }
        }
      });
    }
    rowsById
      ..clear()
      ..addAll(next);
  }

  /// [sent] put together with the row of [answered] that is the same thing
  /// under an id of the server's own, or null when there is none.
  @protected
  S? mergedInto(Map<String, S> answered, S sent) => null;

  /// Whether [row] is no later than [dropped] and dated the same.
  bool _sameVersion(S? dropped, S row) {
    if (dropped == null) return false;
    final key = summaryTimestampKey;
    DateTime? dated(S entry) =>
        key == null ? null : parseServerTimestamp(summaryOf(entry)[key]);
    return !row.lastModifiedAt.isAfter(dropped.lastModifiedAt) &&
        dated(row) == dated(dropped);
  }

  /// Whether [sent], a row a later answer brought, stands over [answered], the
  /// version in the one being taken. A row written here during the read does so
  /// without asking: this phone's clock may be behind the server's.
  @protected
  bool supersedes(S sent, S answered) =>
      !answered.lastModifiedAt.isAfter(sent.lastModifiedAt);

  /// Runs [change], which puts a server answer in this store, in one turn of
  /// the write chain, so a load queued ahead of it cannot undo it in memory.
  /// Nothing happens when [clear] emptied the store while it waited: the
  /// answer is the departed account's.
  @protected
  Future<void> takeAnswer(Future<void> Function() change) async {
    final before = _wipes;
    await _serialised(() async {
      if (before != _wipes) return;
      if (answerOvertaken) {
        debugPrint('$debugLabel: an answer older than the last was dropped');
        return;
      }
      await change();
    });
  }

  int _revision = 0;

  /// Monotonic counter bumped on every mutation (every [notifyListeners]).
  /// Subclasses cache derived views — a sorted list, an aggregate — keyed on
  /// this so a getter recomputes only after a change instead of on every
  /// read. The dashboard reads `workouts` / `rows` several times per build and
  /// rebuilds on unrelated store mutations, so an unkeyed re-sort of the whole
  /// history per access is the hot path this guards against.
  int get storeRevision => _revision;

  bool _disposed = false;

  /// Set by [dispose], or when the last [holdOpen] of a disposed store ends. A
  /// closed store never opens again.
  bool _closed = false;
  int _holds = 0;

  /// Runs [work] with this store kept open to its end, for a screen that may be
  /// left in between: a row saved here is then still sent by the same work.
  Future<T> holdOpen<T>(Future<T> Function() work) async {
    _holds++;
    try {
      return await work();
    } finally {
      _holds--;
      if (_disposed && _holds == 0) _closed = true;
    }
  }

  /// A closed store tells nobody, and a page still animating out may rebuild
  /// over one.
  @override
  void addListener(VoidCallback listener) {
    if (!_disposed) super.addListener(listener);
  }

  @override
  void notifyListeners() {
    _revision++;
    if (_disposed) return;
    super.notifyListeners();
  }

  /// Compact on-disk summary index, keyed by row id. Each value is the
  /// [summaryOf] map for a live (non-tombstone) row. Kept in lockstep with
  /// [rowsById] in memory on every mutation (cheap, no disk); flushed once to
  /// `<storeSubdir>/index.json` via [_persistIndex] at the end of each mutation
  /// method (or batch). Cold-load reads this single file instead of N per-row
  /// files when the index's id-set matches the on-disk file id-set.
  final Map<String, Map<String, dynamic>> _summaries =
      <String, Map<String, dynamic>>{};

  /// Set when [_summaries] has drifted from what's on disk. Flushed (cleared)
  /// by [_persistIndex]; a pending flag at the end of a mutation method
  /// triggers exactly one index write per mutation.
  bool _indexDirty = false;

  static const _indexFilename = 'index.json';

  File get _indexFile => File('${dir!.path}/$_indexFilename');
  RowFiles get _files => RowFiles(dir!, taken: const {_indexFilename});

  /// Subdirectory under the app-documents dir, e.g. `gear` / `gym` / `food`.
  String get storeSubdir;

  /// Prefix for this store's debug log lines, e.g. `local_gear_store`.
  String get debugLabel;

  /// Compact summary of [entry] for the on-disk index. MUST include `'id'`,
  /// `'sync_state'`, and (when [summaryTimestampKey] is non-null) the windowing
  /// timestamp. Subclasses add the few scalars their list / window surfaces
  /// read so the index can answer those without hydrating the full row.
  Map<String, dynamic> summaryOf(S entry);

  /// The key in [summaryOf]'s map carrying the ISO-8601 timestamp that
  /// [loadInWindow] / [estimateRowsInWindow] filter on. Null disables
  /// windowing (the index is then only a cold-load fast path).
  String? get summaryTimestampKey => null;

  /// Parse a stored record (the `{_v, row, sync_state, last_modified_at}`
  /// envelope plus any store-specific keys like gym's inline `sets`).
  S entryFromJson(Map<String, dynamic> json);

  /// Return a copy of [entry] in the `synced` state, preserving the
  /// modification clock (so a freshly-drained row doesn't read as newer than
  /// the server copy it was just pushed from).
  S asSynced(S entry);

  Future<void> pushCreate(ApiClient api, S entry);
  Future<void> pushUpdate(ApiClient api, S entry);
  Future<void> pushDelete(ApiClient api, S entry);

  /// True when at least one row hasn't been pushed to the server, one a closed
  /// store left in the files included: the next drain here sends it.
  bool get hasPending =>
      rowsById.values.any((e) => e.syncState != SyncState.synced) ||
      _leftIds.isNotEmpty;

  /// Count of rows not yet pushed to the server (creates, updates, and
  /// delete tombstones alike).
  int get pendingCount =>
      rowsById.values.where((e) => e.syncState != SyncState.synced).length +
      _leftIds.length;

  Future<void> init({Directory? overrideDirectory}) async {
    if (overrideDirectory != null) {
      dir = overrideDirectory;
    } else {
      final appDir = await getApplicationDocumentsDirectory();
      dir = Directory('${appDir.path}/$storeSubdir');
    }
    if (!dir!.existsSync()) {
      dir!.createSync(recursive: true);
    }
    _registerOpen();
    await loadAll();
  }

  /// Every store over each directory still in memory, closed ones too: a
  /// sign-out has to reach whatever can still write. Several screens own an
  /// instance over the same files (the routine stores), and each keeps its own
  /// rows in memory, so a tombstone dropped from the files alone is still
  /// pushed by the next drain of another instance.
  static final Map<String, List<WeakReference<OfflineSyncStore>>> _live = {};

  void _registerOpen() {
    for (final stores in _live.values) {
      stores.removeWhere((r) => r.target == null || identical(r.target, this));
    }
    _live.removeWhere((_, stores) => stores.isEmpty);
    (_live[_chainKey] ??= []).add(WeakReference(this));
  }

  Iterable<OfflineSyncStore<S>> get _others sync* {
    for (final ref in [...?_live[_chainKey]]) {
      final store = ref.target;
      if (store is OfflineSyncStore<S> && !identical(store, this)) yield store;
    }
  }

  /// The other open stores over these files.
  Iterable<OfflineSyncStore<S>> get _peers =>
      _others.where((store) => store._isOpen);

  /// The stores over a [storeSubdir] folder that no screen has closed.
  @visibleForTesting
  static List<OfflineSyncStore> debugNotClosed(String storeSubdir) => [
        for (final MapEntry(key: path, value: stores) in _live.entries)
          if (path.endsWith('/$storeSubdir'))
            for (final ref in stores)
              if (ref.target case final store? when !store._closed) store,
      ];

  /// Whether [held], another open store's copy of a row, is the record [mine].
  /// A store opened later reads the same file into an instance of its own, so
  /// identity alone would call the same unsent edit two different ones, and
  /// the store that did not send it would send it again later.
  bool _sameRecord(S? held, S? mine) =>
      held != null &&
      mine != null &&
      (identical(held, mine) ||
          jsonEncode(held.toJson()) == jsonEncode(mine.toJson()));

  /// What is under way outlives this, and until it ends the store counts as
  /// open ([_isOpen]). Once closed it starts no other drain: its unsent rows
  /// are in the files for the next store, which may already have taken them.
  /// For the screen that made the store, and never one passed in or shared.
  @override
  void dispose() {
    _disposed = true;
    if (_holds == 0) _closed = true;
    super.dispose();
  }

  /// The rows whose file was last written with unsent work, by directory, so a
  /// refresh or a drain finds what a closed store left without reading every
  /// file. The file decides: another isolate may have changed it since.
  static final Map<String, Set<String>> _unsentFiles = {};

  void _noteUnsentFile(String id) => (_unsentFiles[_chainKey] ??= {}).add(id);

  void _noteFileSettled(String id) => _unsentFiles[_chainKey]?.remove(id);

  static bool _holdsUnsent(OfflineSyncStore store, String id) =>
      (store.rowsById[id]?.syncState ?? SyncState.synced) != SyncState.synced;

  /// Rows whose file holds unsent work no open store does.
  List<String> get _leftIds {
    final ids = _unsentFiles[_chainKey];
    if (ids == null || ids.every((id) => _holdsUnsent(this, id))) {
      return const [];
    }
    final peers = _peers.toList();
    return [
      for (final id in ids)
        if (!_holdsUnsent(this, id) &&
            !peers.any((store) => _holdsUnsent(store, id)))
          id,
    ];
  }

  /// Takes unsent work no open store holds into this one, which then shows and
  /// sends it: the store that wrote it has closed (decisions § 3449). A row
  /// this store has unsent work on keeps that work. Runs in a turn of the write
  /// chain, after the wipe check, so the files are the signed-in account's.
  Future<void> _takeLeftUnsent() async {
    var took = false;
    for (final id in _leftIds) {
      try {
        final file = _files.existing(id);
        if (file == null || _unsentIn(file) == null) {
          _noteFileSettled(id);
          continue;
        }
        await _hold(file, id);
        took = true;
      } catch (e) {
        debugPrint('$debugLabel: unsent row $id was not taken: $e');
      }
    }
    if (!took) return;
    await _persistIndex();
    notifyListeners();
  }

  /// The file of row [id] when it holds unsent work no open store does: one
  /// that has closed wrote it after this store's own version. Judged by what
  /// the file says and not by the clocks, which can be set back.
  File? _leftUnsent(String id) {
    if (!(_unsentFiles[_chainKey]?.contains(id) ?? false)) return null;
    final file = _files.existing(id);
    if (file == null) return null;
    try {
      final raw = file.readAsStringSync();
      final left = _entryIn(raw, file);
      if (left.syncState == SyncState.synced) return null;
      for (final store in [this, ..._peers]) {
        final held = store.rowsById[id];
        if (held == null || held.syncState == SyncState.synced) continue;
        if (store._writtenJson[id] == raw || _sameRecord(held, left)) {
          return null;
        }
      }
      return file;
    } catch (e) {
      debugPrint('$debugLabel: unreadable row ${file.path}: $e');
      return null;
    }
  }

  S _entryIn(String raw, File file) => entryFromJson(
      migrateRecord(jsonDecode(raw) as Map<String, dynamic>, file.path));

  /// Brings row [id] up to the files before anything here writes over them:
  /// what [_leftUnsent] finds is taken, in place of older unsent work, by
  /// every open store that held the same as this one (decisions § 3457). Runs
  /// in a turn of the write chain, and callers read the row after it.
  ///
  /// A store that has closed is told nothing by the others, so it takes
  /// whatever the file says, or a late write would be built on an old copy.
  Future<void> _catchUp(String id) async {
    if (dir == null) return;
    final file = _closed ? _fileIfOther(id) : _leftUnsent(id);
    if (file == null) return;
    final mine = rowsById[id];
    for (final store in [..._peers, this]) {
      if (!identical(store, this) &&
          (mine == null ||
              mine.syncState == SyncState.synced ||
              !_sameRecord(store.rowsById[id], mine))) {
        continue;
      }
      await store._hold(file, id);
      await store._persistIndex();
      store.notifyListeners();
    }
  }

  /// [_catchUp] for a caller about to make row [id] unless it is there.
  @protected
  Future<void> catchUpRow(String id) => _serialised(() => _catchUp(id));

  File? _fileIfOther(String id) {
    final file = _files.existing(id);
    if (file == null) return null;
    try {
      final entry = _entryIn(file.readAsStringSync(), file);
      return _sameRecord(rowsById[id], entry) ? null : file;
    } catch (e) {
      debugPrint('$debugLabel: unreadable row ${file.path}: $e');
      return null;
    }
  }

  /// Holds what [file] says of row [id]. The store that wrote it may not have
  /// known that a create of the row had been sent, so this one adds that, in
  /// the file too: a delete has to be said to the server, and an edit has to go
  /// up as one.
  Future<void> _hold(File file, String id) async {
    final mine = rowsById[id];
    final maySent = mine != null && !isOnlyHere(id);
    _promises.remove(id);
    _beforeDelete.remove(id);
    _createSent.remove(id);
    var stored = _loadRow(file);
    if (maySent && stored.syncState == SyncState.pendingCreate) {
      _createSent.add(id);
      rowsById[id] = stored = laidOverSent(stored, mine);
      if (jsonEncode(_recordOf(stored)) != _writtenJson[id]) {
        try {
          await _writeRow(stored);
        } catch (e) {
          debugPrint('$debugLabel: could not mark $id as sent: $e');
        }
      }
    }
    if (stored.isTombstone) {
      _summaries.remove(id);
    } else {
      _summaries[id] = summaryOf(stored);
    }
    _indexDirty = true;
  }

  /// [left], a create another store kept without knowing that [sent] may have
  /// reached the server, as an edit of [sent], for a store whose creates leave
  /// alone what the server already has.
  @protected
  S laidOverSent(S left, S sent) => left;

  Future<void> loadAll() => _serialised(_loadAll);

  Future<void> _loadAll() async {
    rowsById.clear();
    _summaries.clear();
    _writtenJson.clear();
    _createSent.clear();
    _promises.clear();
    _beforeDelete.clear();
    _indexDirty = false;
    final d = dir;
    if (d == null) return;

    // Walk the per-row files. These stores expose full rows directly
    // (`rowsById` drives `workouts` / `rows` / `byId`), so unlike the windowed
    // LocalRunStore they always hydrate every row at cold-load. The index's
    // payoff here is (a) a cheap drift-validated summary view + (b) the
    // windowed `loadInWindow` / `estimateRowsInWindow` API that doesn't touch
    // the whole store.
    for (final entity in d.listSync()) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      if (entity.path.endsWith(_indexFilename)) continue;
      try {
        _loadRow(entity);
      } catch (e) {
        debugPrint('$debugLabel: corrupt row ${entity.path}: $e');
      }
    }

    sweepStoreScratchFiles(d, onError: (m) => debugPrint('$debugLabel: $m'));

    // Reuse a valid, matching on-disk index for the summary view — its id-set
    // must equal the on-disk row-file id-set (membership only, no reads). A
    // missing / corrupt / drifted index (crash between a row write and the
    // index flush, a hand-planted / removed file) triggers a one-time rebuild
    // + persist: the post-crash self-heal and the first-launch migration.
    final liveRowIds = rowsById.values
        .where((e) => !e.isTombstone)
        .map((e) => e.id)
        .toSet();
    final index = await _readIndex();
    if (index != null &&
        index.keys.toSet().length == liveRowIds.length &&
        index.keys.toSet().containsAll(liveRowIds)) {
      _summaries.addAll(index);
    } else {
      _rebuildSummaries();
      // Skip writing an index for a fresh empty store (no rows AND no prior
      // index file) — there's nothing to cache, the rebuild-from-empty path is
      // O(0), and it avoids a pointless disk write on every cold-load of an
      // unused store. Removing it was measured (decisions § 1196) and does not
      // merely cost that write: `_readIndex` short-circuits on a missing file,
      // so this is the ONLY real-async await a fresh empty store's `init()`
      // would carry, and a widget test that inits one outside
      // `tester.runAsync` then never completes it. That failure is a HANG, not
      // a teardown report — the store-write watch (§ 1129) speaks at teardown
      // and a test that never ends never reaches it.
      if (rowsById.isNotEmpty || _indexFile.existsSync()) {
        await _persistIndex();
      } else {
        _indexDirty = false;
      }
    }
    notifyListeners();
  }

  /// Holds the row [file] keeps, with what it says was sent and promised.
  S _loadRow(File file) {
    final raw = file.readAsStringSync();
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final stored = entryFromJson(migrateRecord(json, file.path));
    rowsById[stored.id] = stored;
    // A record from before the mark was kept cannot say, so it counts as
    // sent: a DELETE the server did not need does nothing.
    if (stored.syncState == SyncState.pendingCreate &&
        json[_createSentKey] != false) {
      _createSent.add(stored.id);
    }
    if (stored.isTombstone) {
      _promises[stored.id] = DeletePromise.fromWire(json[_promiseKey]);
      final before = json[_beforeDeleteKey];
      if (before is Map<String, dynamic>) {
        _beforeDelete[stored.id] = before;
      }
    }
    // Baseline for the rewriteAll diff: the bytes actually on disk. If a
    // later rewrite's serialized form matches this, the write is skipped;
    // if the on-disk form was a drifted/older shape it won't match and the
    // row is rewritten (upgraded).
    _writtenJson[stored.id] = raw;
    if (stored.syncState != SyncState.synced) _noteUnsentFile(stored.id);
    return stored;
  }

  /// Rebuild [_summaries] from the resident [rowsById] (live rows only —
  /// tombstones never enter the index). Marks the index dirty.
  void _rebuildSummaries() {
    _summaries.clear();
    for (final entry in rowsById.values) {
      if (entry.isTombstone) continue;
      _summaries[entry.id] = summaryOf(entry);
    }
    _indexDirty = true;
  }

  /// Read + structurally validate the on-disk index. Returns a map keyed by id,
  /// or null on any error / structural invalidity (missing file, bad JSON,
  /// `summaries` absent or not a List, an element without a String `id`). A
  /// null return is a cache miss, never a crash.
  Future<Map<String, Map<String, dynamic>>?> _readIndex() async {
    final d = dir;
    if (d == null) return null;
    final file = _indexFile;
    if (!file.existsSync()) return null;
    try {
      final raw = await file.readAsString();
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final version = localStoreRecordVersion(data);
      if (version > kLocalStoreSchemaVersion) {
        debugPrint(
            '$debugLabel: index has _v=$version (> $kLocalStoreSchemaVersion); reading known fields only');
      }
      final summaries = data['summaries'];
      if (summaries is! List) return null;
      final out = <String, Map<String, dynamic>>{};
      for (final element in summaries) {
        if (element is! Map) return null;
        final summary = Map<String, dynamic>.from(element);
        final id = summary['id'];
        if (id is! String) return null;
        out[id] = summary;
      }
      return out;
    } catch (e) {
      debugPrint('$debugLabel: corrupt index, falling back to full walk: $e');
      return null;
    }
  }

  /// Flush [_summaries] to `index.json` when dirty. Self-heals by dropping any
  /// summary whose id is no longer resident before writing. A failed write is
  /// non-fatal — the in-memory index stays correct for the session and the next
  /// flush retries.
  Future<void> _persistIndex() async {
    // Only stores with a windowed surface persist the index — it's the backing
    // store for `loadInWindow` / `estimateRowsInWindow`. A store with no
    // windowing key (gear) reads its rows eagerly at cold-load and has no
    // window query, so an on-disk index would be dead weight; `summaryOf` still
    // exists for the in-memory summary view + any future opt-in.
    if (summaryTimestampKey == null) {
      _indexDirty = false;
      return;
    }
    if (!_indexDirty) return;
    final d = dir;
    if (d == null) return;
    final liveIds = rowsById.values
        .where((e) => !e.isTombstone)
        .map((e) => e.id)
        .toSet();
    _summaries.removeWhere((id, _) => !liveIds.contains(id));
    try {
      await writeJsonAtomic(_indexFile, {
        kLocalStoreVersionKey: kLocalStoreSchemaVersion,
        'summaries': _summaries.values.toList(),
      });
      _indexDirty = false;
    } catch (e) {
      debugPrint('$debugLabel: failed to persist index: $e');
    }
  }

  /// Forward-migration hook for a stored record read off disk. Resolves the
  /// `_v` schema stamp; the current shape (v1) is forward-compatible with the
  /// legacy unstamped shape (v0), so this is a pass-through today. A future
  /// incompatible change bumps [kLocalStoreSchemaVersion] and branches here.
  Map<String, dynamic> migrateRecord(Map<String, dynamic> json, String path) {
    final version = localStoreRecordVersion(json);
    if (version > kLocalStoreSchemaVersion) {
      debugPrint(
          '$debugLabel: record $path has _v=$version (> $kLocalStoreSchemaVersion); reading known fields only');
    }
    return json;
  }

  /// Push every pending row to the server in create → update → delete order
  /// (the natural `_rows` iteration is fine since each entry self-describes
  /// its state). Returns the count successfully drained — callers surface a
  /// banner when ≥1. Per-row failures are isolated: a failed push leaves the
  /// row in its pending state for the next drain.
  Future<int> syncWithServer(ApiClient api) async {
    // Drain guard, mirroring SyncService._syncing. `session_detail_screen`
    // fires this unawaited and several screens drain on both a manual refresh
    // and a connectivity return, so two concurrent drains over one store are
    // reachable — they would push the same row twice and race each other's
    // state writes.
    if (_closed || _draining != null) return 0;
    final run = _whileRunning(() => _drain(api));
    _draining = run;
    try {
      return await run;
    } finally {
      _draining = null;
    }
  }

  /// The drain under way, for a caller that needs its answer and not a second
  /// drain: [syncRowBriefly] waits for it.
  Future<int>? _draining;

  Future<int> _drain(ApiClient api) async {
    // In a turn of the write chain, where a row another store has just taken
    // is seen as held, and a sign-out's clear has emptied the files.
    if (_leftIds.isNotEmpty) await _serialised(_takeLeftUnsent);
    {
      var drained = 0;
      for (final id in List<String>.from(rowsById.keys)) {
        final stored = await _claimForPush(id);
        if (stored == null) continue;
        try {
          switch (stored.syncState) {
            case SyncState.pendingCreate:
              await pushCreate(api, stored);
              await markSynced(stored);
              drained++;
              break;
            case SyncState.pendingUpdate:
              await pushUpdate(api, stored);
              await markSynced(stored);
              drained++;
              break;
            case SyncState.pendingDelete:
              try {
                await pushDelete(api, stored);
              } on DeleteNotKept catch (e) {
                if (await _putBack(stored)) _sayNotKept(e.kind, stored);
                break;
              } finally {
                _deletesOut.remove(id)?.complete();
              }
              await dropIfUnchanged(stored);
              drained++;
              break;
            case SyncState.synced:
              break;
          }
        } catch (e) {
          debugPrint('$debugLabel: sync failed for ${stored.id}: $e');
        }
      }
      return drained;
    }
  }

  /// The row to push for [id] as it is now, or null once it is gone. Read
  /// inside the write chain, so a delete queued before this one is seen, and a
  /// delete queued after it finds the row marked as sent. The mark is on disk
  /// before the request leaves, so it outlives the app being killed mid-push.
  Future<S?> _claimForPush(String id) => _serialised(() async {
        final stored = rowsById[id];
        if (stored != null && stored.isTombstone) {
          _deletesOut[id] = Completer<void>();
        }
        if (stored != null &&
            stored.syncState == SyncState.pendingCreate &&
            dir != null) {
          final first = _createSent.add(id);
          try {
            // Asked on a retry too: another store may have left a later
            // version since the first attempt.
            final left = _leftUnsent(id);
            if (left != null) {
              await _markLeftSent(left, stored);
            } else if (first) {
              await _writeRow(stored);
            }
          } catch (e) {
            debugPrint('$debugLabel: could not mark $id as sent: $e');
          }
        }
        if (stored != null && stored.syncState == SyncState.pendingCreate) {
          // A delete made in another open store must be said to the server
          // too once this create may have reached it.
          for (final store in _peers) {
            if (store._sameRecord(store.rowsById[id], stored)) {
              store._createSent.add(id);
            }
          }
        }
        return stored;
      });

  /// Says in [left], a closed store's later version of [stored], that a create
  /// of the row is on its way. [stored] still goes first, and the later version
  /// is taken once it has.
  Future<void> _markLeftSent(File left, S stored) async {
    final raw = left.readAsStringSync();
    final entry = _entryIn(raw, left);
    if (entry.syncState != SyncState.pendingCreate) return;
    await writeJsonAtomic(left, {
      ...jsonDecode(raw) as Map<String, dynamic>,
      ...laidOverSent(entry, stored).toJson(),
      _createSentKey: true,
    });
  }

  /// The DELETEs a drain has claimed and not yet heard back about, by row id.
  final Map<String, Completer<void>> _deletesOut = {};

  /// Take back a delete of row [id] that has not reached the server, in every
  /// open store over these files, before the server is asked to restore it.
  ///
  /// A tombstone left behind would delete the restored row for good on the next
  /// drain, and until then hide it: a refresh keeps every pending row over the
  /// server's copy. A DELETE already on the wire can land after the restore, so
  /// this waits for its answer, and throws a [TimeoutException] when none comes
  /// within [wait]: the caller must not restore then.
  Future<void> forgetDelete(
    String id, {
    Duration wait = kBackendLoadTimeout,
  }) async {
    requireInitialised('forgetDelete');
    final stores = [this, ..._peers];
    await _serialised(() async {
      await _catchUp(id);
      for (final store in stores) {
        if (store.rowsById[id]?.isTombstone ?? false) await store._dropRow(id);
      }
      // One a closed store left would be taken up by the next refresh.
      final left = _files.existing(id);
      if (left != null && _unsentIn(left)?.state == SyncState.pendingDelete) {
        left.deleteSync();
        _noteFileSettled(id);
      }
      // The row is on its way back, so an answer that holds it may show it.
      _noteMeanwhile((read) => read.gone.remove(id));
    });
    await Future.wait([
      for (final store in stores) ?store._deletesOut[id]?.future,
    ]).timeout(wait);
  }

  /// Show [restored], a row the server has just put back, in every open store
  /// over these files. Unsent work on the same row, a delete made since
  /// included, is newer than the restore and stays.
  ///
  /// [mark] is from before the server was read: nothing is written when the
  /// account it was read for has signed out since.
  Future<void> installRestored(
    S restored, {
    required AccountMark mark,
  }) async {
    requireInitialised('installRestored');
    await _serialised(() async {
      if (!mark.stands) return;
      await _catchUp(restored.id);
      final kept = _heldUnsent(restored.id);
      for (final store in [..._peers, this]) {
        final held = store.rowsById[restored.id];
        if (held != null && held.syncState != SyncState.synced) continue;
        await store._persistRow(restored, toFile: !kept);
        await store._persistIndex();
        store.notifyListeners();
      }
    });
  }

  /// Whether any open store over these files holds unsent work on row [id],
  /// which the file then has to keep.
  bool _heldUnsent(String id) => [this, ..._peers].any((store) =>
      (store.rowsById[id]?.syncState ?? SyncState.synced) != SyncState.synced);

  /// Drop row [id] from every open store over these files, because the server
  /// no longer has it. A row with unsent work is kept: that work exists nowhere
  /// else.
  Future<void> dropGone(String id) async {
    requireInitialised('dropGone');
    await _serialised(() async {
      await _catchUp(id);
      final kept = _heldUnsent(id);
      for (final store in [..._peers, this]) {
        if (store.rowsById[id]?.syncState != SyncState.synced) continue;
        await store._dropRow(id, withFile: !kept);
      }
    });
  }

  /// Delete row [id]: at once when the server cannot have it, otherwise as the
  /// tombstone [tombstoneOf] builds, so the next drain sends the delete.
  @protected
  Future<void> deleteRow(
    String id,
    S Function(S existing) tombstoneOf, {
    DeletePromise promise = DeletePromise.none,
  }) =>
      _serialised(() async {
        await _catchUp(id);
        final existing = rowsById[id];
        if (existing == null) return;
        if (existing.syncState == SyncState.pendingCreate &&
            !_createSent.contains(id)) {
          await dropRow(id);
          return;
        }
        final tombstone = tombstoneOf(existing);
        final promised = _promises[id];
        _promises[id] = promise;
        if (promise == DeletePromise.restorable && !existing.isTombstone) {
          final after = tombstone.toJson();
          _beforeDelete[id] = {
            for (final MapEntry(:key, :value) in existing.toJson().entries)
              if (jsonEncode(value) != jsonEncode(after[key])) key: value,
          };
        }
        try {
          await persist(tombstone);
        } catch (_) {
          if (promised == null) {
            _promises.remove(id);
          } else {
            _promises[id] = promised;
          }
          if (!existing.isTombstone) _beforeDelete.remove(id);
          rethrow;
        }
      });

  /// Replace row [id] with what [change] makes of it as it stands when this
  /// write's turn comes (null when it is not here), in every open store over
  /// these files: another one's refresh would otherwise write its older copy
  /// over the file. A peer holding other unsent work on the row keeps it.
  /// Answers null, with nothing written, when [change] does.
  ///
  /// A [change] that makes a row where there is none needs the [mark] of what
  /// it was made from, and throws when the account has signed out since. One
  /// that only alters a row needs none: a sign-out takes the row away.
  ///
  /// [promise] is for a [change] that makes a tombstone, as in [deleteRow].
  @protected
  Future<S?> changeRow(
    String id,
    S? Function(S? existing) change, {
    AccountMark? mark,
    DeletePromise? promise,
  }) {
    requireInitialised('changeRow');
    return _serialised(() async {
      await _catchUp(id);
      final existing = rowsById[id];
      final next = change(existing);
      if (next == null) return null;
      if (existing == null) {
        if (mark == null) {
          throw StateError('$debugLabel: a row was made without a mark');
        }
        requireMark(mark);
      }
      for (final store in [..._peers, this]) {
        if (!identical(store, this)) {
          final held = store.rowsById[id];
          if (held == null) {
            // Only the store that made a row knows whether it was sent.
            if (next.syncState == SyncState.pendingCreate) continue;
          } else if (held.syncState != SyncState.synced &&
              !store._sameRecord(held, existing)) {
            continue;
          }
        }
        if (promise != null) store._promises[id] = promise;
        await store._persistRow(next);
        await store._persistIndex();
        store.notifyListeners();
      }
      await _keepNewerUnsent(
        id,
        next.syncState == SyncState.synced
            ? (existing ?? next).lastModifiedAt
            : next.lastModifiedAt,
      );
      return next;
    });
  }

  /// Put back on disk the newest unsent record of row [id] another open store
  /// holds that is later than [than], after this store wrote or dropped the
  /// row's file. That store keeps a different record in memory on purpose, but
  /// the file is the only copy that outlives the app being killed, and this
  /// store has just written an older state over it.
  Future<void> _keepNewerUnsent(String id, DateTime than) async {
    OfflineSyncStore<S>? holder;
    for (final store in _peers) {
      final held = store.rowsById[id];
      if (held == null || held.syncState == SyncState.synced) continue;
      final newest = holder?.rowsById[id]?.lastModifiedAt ?? than;
      if (held.lastModifiedAt.isAfter(newest)) holder = store;
    }
    final kept = holder?.rowsById[id];
    if (holder == null || kept == null) return;
    await holder._persistRow(kept);
    await holder._persistIndex();
  }

  /// Undo the delete [pushed] stands for, in every open store over these files,
  /// because it could not be done as promised. The row returns as it was before
  /// the delete, so nothing is left to send but an edit already waiting then.
  /// Answers false when the runner has done something else with it meanwhile.
  Future<bool> _putBack(S pushed) => _serialised(() async {
        final id = pushed.id;
        await _catchUp(id);
        if (!identical(rowsById[id], pushed)) return false;
        final before = _beforeDelete[id];
        final kept = before == null
            ? asSynced(pushed)
            : entryFromJson({...pushed.toJson(), ...before});
        await persist(kept);
        for (final store in _peers) {
          if (store.rowsById[id]?.isTombstone != true ||
              store.deletePromiseOf(id) != DeletePromise.restorable) {
            continue;
          }
          await store.persist(kept);
        }
        return true;
      });

  void _sayNotKept(DeletedItemKind kind, S item) {
    final row = item.toJson()['row'];
    final name =
        row is Map ? row['title'] ?? row['item_name'] ?? row['name'] : null;
    try {
      onDeleteNotKept?.call(kind, name is String ? name.trim() : '');
    } catch (e) {
      debugPrint('$debugLabel: delete-not-kept notice failed: $e');
    }
  }

  /// Drains for at most [wait], then answers whether row [id] has reached the
  /// server (a deleted row counts once it is gone). The drain keeps running
  /// past [wait]; only the caller stops waiting for it. A save that has
  /// already landed on the phone confirms within [wait] and says whether it
  /// also synced, instead of holding its spinner for a whole-store drain on a
  /// weak signal (issue #1374 FS-15).
  Future<bool> syncRowBriefly(
    ApiClient api,
    String id, {
    Duration wait = kLocalSaveSyncWait,
  }) =>
      holdOpen(() => _syncRowBriefly(api, id, wait));

  Future<bool> _syncRowBriefly(ApiClient api, String id, Duration wait) async {
    final watch = Stopwatch()..start();
    try {
      // A drain already under way may be sending this very row. Starting
      // another answers 0 at once, and the row would read as unsendable while
      // it is being sent.
      final running = _draining;
      if (running != null) {
        await running.then<void>((_) {}, onError: (_) {}).timeout(wait);
      }
      final left = wait - watch.elapsed;
      if (left > Duration.zero) await syncWithServer(api).timeout(left);
    } on TimeoutException {
      debugPrint('$debugLabel: drain still running after ${wait.inSeconds}s');
    }
    final row = rowsById[id];
    return row == null || row.syncState == SyncState.synced;
  }

  /// Flip [pushed] to `synced` — but only while it is still the resident copy.
  ///
  /// [syncWithServer] snapshots the rows, awaits a network push, then marks.
  /// Marking by id alone flipped WHATEVER was resident at that later moment,
  /// so an edit made during the push was recorded as synced and never sent;
  /// `replaceFromServer`'s newer-wins then preserved the local copy, leaving a
  /// divergence that is permanent and invisible on both sides. The
  /// delete-during-push variant was worse: it flipped the fresh tombstone to
  /// `synced`, so the server row survived with no local record that it should
  /// be gone.
  ///
  /// Entries are immutable and every mutation installs a new instance, so
  /// identity is an exact "did this row change under us" test. A false
  /// negative only costs one more drain.
  ///
  /// The test runs INSIDE the write chain, because [persist] only QUEUES:
  /// a screen's edit fired while the chain was busy — which is where the
  /// drain's own previous mark leaves it — had not yet installed its new
  /// instance when the check looked, so the check passed and the pre-push
  /// copy then landed on top of the edit, marked `synced`. That is the loss
  /// this guard exists to prevent, moved one step later and made permanent:
  /// a `synced` row is never pushed again, and `replaceFromServer`'s
  /// newer-wins keeps the local copy. `LocalRunStore.markSynced` had it
  /// inside its chain already.
  /// [serialiseStoreWrite] is re-entrant, so the [persist] inside runs INLINE
  /// rather than queueing behind the chain this already holds — which is what
  /// lets the decision and the write it implies be one step, without closing
  /// the subclass seam that lets a fake store persist nowhere.
  Future<void> markSynced(S pushed) async {
    await _serialised(() async {
      await _catchUp(pushed.id);
      final existing = rowsById[pushed.id];
      if (existing == null) return;
      if (!identical(existing, pushed)) {
        debugPrint('$debugLabel: ${pushed.id} changed during its push — left '
            'pending for the next drain');
        return;
      }
      final synced = asSynced(existing);
      await persist(synced);
      // Another open store holding this same unsent record has had it sent
      // too. Left pending there, its next drain would send it again, over
      // whatever the server has been given since.
      for (final store in _peers) {
        if (!store._sameRecord(store.rowsById[pushed.id], pushed)) continue;
        await store._persistRow(synced);
        await store._persistIndex();
        store.notifyListeners();
      }
      await _keepNewerUnsent(pushed.id, pushed.lastModifiedAt);
    });
  }

  /// Drop [pushed] now that its server DELETE has returned — but only while
  /// it is still the resident copy, and decided inside the write chain for
  /// exactly the reason [markSynced] is. A row re-created during the push is
  /// a NEW local row that has never been sent, and dropping it deletes a row
  /// the runner is looking at.
  @protected
  Future<void> dropIfUnchanged(S pushed) async {
    await _serialised(() async {
      await _catchUp(pushed.id);
      final existing = rowsById[pushed.id];
      if (existing == null) return;
      if (!identical(existing, pushed)) {
        debugPrint('$debugLabel: ${pushed.id} was replaced during its delete '
            'push — keeping the resident row');
        return;
      }
      await dropRow(pushed.id);
      for (final store in _peers) {
        if (!store._sameRecord(store.rowsById[pushed.id], pushed)) continue;
        await store._dropRow(pushed.id);
      }
      await _keepNewerUnsent(pushed.id, pushed.lastModifiedAt);
    });
  }

  /// Refuse a write on a store that was never [init]ed.
  ///
  /// [dir] is null only in that case, and every write path then dies on a bare
  /// `dir!` — an opaque "Null check operator used on a null value" that reads
  /// like a bug in the caller. Worse, the in-memory mutation happened first, so
  /// the row appeared in the list, the screen reported a failure over the top
  /// of it, and nothing was ever written to disk or drained to the server
  /// (`NutritionScreen` shipped in exactly that state). Raising here, BEFORE
  /// `rowsById` is touched, keeps the resident state honest: a write that
  /// cannot be durable leaves no trace that says it was.
  @protected
  void requireInitialised(String op) {
    if (dir != null) return;
    throw StateError(
        '$debugLabel: $op before init() — the store has no directory, so this '
        'write could never reach disk or the server');
  }

  Future<void> dropRow(String id) async {
    requireInitialised('dropRow');
    await _serialised(() => _dropRow(id));
  }

  Future<void> _dropRow(String id, {bool withFile = true}) async {
    rowsById.remove(id);
    _createSent.remove(id);
    _promises.remove(id);
    _beforeDelete.remove(id);
    _writtenJson.remove(id);
    if (withFile) {
      _files.existing(id)?.deleteSync();
      _noteFileSettled(id);
    }
    _noteMeanwhile((read) => read
      ..sent.remove(id)
      ..gone.add(id));
    if (_summaries.remove(id) != null) _indexDirty = true;
    await _persistIndex();
    notifyListeners();
  }

  /// A write that throws leaves the row as it was, in memory as on disk: the
  /// caller says it failed, so nothing may show or push it later. One still
  /// queued when [clear] runs is refused, being the departed account's.
  Future<void> persist(S stored) async {
    requireInitialised('persist');
    final wipes = _wipes;
    return _serialised(() async {
      if (wipes != _wipes) {
        throw StateError('$debugLabel: the store was cleared before this write');
      }
      await _persistRow(stored);
      await _persistIndex();
      notifyListeners();
    });
  }

  /// Write a single row + reflect it in [_summaries] without flushing the
  /// index. Callers that persist a batch ([restoreFromBackup]) loop over this
  /// then flush once via [_persistIndex]. A tombstone leaves the index (it's
  /// not a live row) but still writes its on-disk file so the drain can push
  /// the server DELETE.
  ///
  /// [toFile] is false for a row whose file keeps another store's unsent work.
  Future<void> _persistRow(S stored, {bool toFile = true}) async {
    requireInitialised('persist');
    final previous = rowsById[stored.id];
    final unsentFile = _unsentFiles[_chainKey]?.contains(stored.id) ?? false;
    rowsById[stored.id] = stored;
    // With the row and not after its write, or the row this store has just
    // settled reads as one a closed store left until the write lands.
    if (toFile) _noteFile(stored);
    _trashed.remove(stored.id);
    try {
      if (toFile) {
        await _writeRow(stored);
      } else {
        _writtenJson[stored.id] = jsonEncode(_recordOf(stored));
      }
    } catch (_) {
      if (toFile) {
        unsentFile ? _noteUnsentFile(stored.id) : _noteFileSettled(stored.id);
      }
      if (identical(rowsById[stored.id], stored)) {
        if (previous == null) {
          rowsById.remove(stored.id);
        } else {
          rowsById[stored.id] = previous;
        }
        notifyListeners();
      }
      rethrow;
    }
    if (stored.isTombstone) {
      _noteMeanwhile((read) => read.sent.remove(stored.id));
    } else if (stored.syncState == SyncState.synced) {
      _noteMeanwhile((read) => read
        ..gone.remove(stored.id)
        ..left.remove(stored.id)
        ..written.add(stored.id)
        ..sent[stored.id] = stored);
    }
    // Only once the row is written: a tombstone that stays must keep its word.
    if (!stored.isTombstone) {
      _promises.remove(stored.id);
      _beforeDelete.remove(stored.id);
    }
    if (stored.isTombstone) {
      if (_summaries.remove(stored.id) != null) _indexDirty = true;
    } else {
      _summaries[stored.id] = summaryOf(stored);
      _indexDirty = true;
    }
  }

  void _noteFile(S written) => written.syncState == SyncState.synced
      ? _noteFileSettled(written.id)
      : _noteUnsentFile(written.id);

  Future<void> _writeRow(S stored) async {
    final json = _recordOf(stored);
    await writeJsonAtomic(_files.of(stored.id), json);
    _writtenJson[stored.id] = jsonEncode(json);
    _noteFile(stored);
  }

  /// Re-point the on-disk state at the current `rowsById`. Writes every row
  /// first — each through `writeJsonAtomic`, which writes a `.tmp` sibling
  /// then renames it over the target, so a crash mid-rewrite leaves either
  /// the prior file or the fully written new one, never a partial or a wiped
  /// directory (which would silently lose unsynced pendingCreate rows). Only
  /// once the new state is durably on disk do we delete files for ids that no
  /// longer exist. A file holding work not sent yet that this store does not
  /// know of is neither written over nor deleted: it is another store's, and
  /// the only copy once the app is killed (decisions § 3437). Both passes
  /// isolate per-file failures so one bad row can't abort the rest; a row whose
  /// write throws is still kept so its prior file (left intact by the atomic
  /// write) isn't then deleted as an orphan.
  ///
  /// Refuses on an uninitialised store like every other write path (§ 660).
  /// The callers are the subclasses' `replaceFromServer`, which have already
  /// rebuilt `rowsById` from the fetch by the time they get here, so each of
  /// them re-checks BEFORE that rebuild — a silent return here left the
  /// resident rows replaced and nothing on disk agreeing with them.
  Future<void> rewriteAll() async {
    requireInitialised('rewriteAll');
    await _serialised(_rewriteAll);
  }

  /// Whether the last [rewriteAll] put every row it held on disk. False while
  /// one runs, so one that threw reads as not landed. For a write queued
  /// straight behind it that claims something about all of them.
  @protected
  bool get lastRewriteLanded => _lastRewriteLanded;
  bool _lastRewriteLanded = true;

  Future<void> _rewriteAll() async {
    final d = dir!;
    final keep = <String>{};
    _lastRewriteLanded = false;
    var landed = true;
    // A copy: a store that refreshes outside the chain changes the rows while
    // this waits for a write.
    for (final stored in rowsById.values.toList()) {
      final File file;
      try {
        file = _files.of(stored.id);
      } on UnusableRowId {
        debugPrint('$debugLabel: a row whose id cannot name a file was not written');
        continue;
      }
      keep.add(file.path); // keep regardless of whether we rewrite below
      final json = _recordOf(stored);
      final encoded = jsonEncode(json);
      // Skip the fsync when this row's serialized form is already on disk —
      // the common refresh case where the server returned identical rows. The
      // file is in `keep`, so the prune pass below won't touch it.
      if (_writtenJson[stored.id] == encoded) continue;
      ({String id, DateTime at, SyncState state})? unsent;
      try {
        unsent = _unsentIn(file);
      } on FileSystemException catch (e) {
        debugPrint('$debugLabel: row not read ${file.path}: $e');
        if (stored.syncState == SyncState.synced) {
          landed = false;
          continue;
        }
      }
      if (unsent != null &&
          (stored.syncState == SyncState.synced ||
              unsent.at.isAfter(stored.lastModifiedAt) ||
              _leftUnsent(stored.id) != null)) {
        // Counted as written, or a later refresh would write this row back
        // once that work, a delete perhaps, has been sent and its file is gone.
        _writtenJson[stored.id] = encoded;
        continue;
      }
      try {
        await writeJsonAtomic(file, json);
        _writtenJson[stored.id] = encoded;
        rewriteAtomicWrites++;
        _noteFile(stored);
      } catch (e) {
        debugPrint('$debugLabel: rewrite write failed ${file.path}: $e');
        landed = false;
      }
    }
    for (final entity in d.listSync()) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      if (entity.path.endsWith(_indexFilename)) continue;
      if (keep.contains(entity.path)) continue;
      try {
        final unsent = _unsentIn(entity);
        if (unsent != null && !rowsById.containsKey(unsent.id)) continue;
        await entity.delete();
        // And forget what that file held. The diff-skip above trusts
        // `_writtenJson` to say what is already on disk, so a row pruned here
        // and handed back UNCHANGED by a later fetch matched its own stale
        // entry and was never rewritten: resident, rendered, and absent from
        // disk until the next cold load dropped it.
        final id = _idOfRowFile(entity.path);
        _writtenJson.remove(id);
        _noteFileSettled(id);
      } catch (e) {
        debugPrint('$debugLabel: orphan delete failed ${entity.path}: $e');
      }
    }
    _rebuildSummaries();
    await _persistIndex();
    _lastRewriteLanded = landed;
  }

  /// The row whose unsent work [file] holds, or null when it holds none or
  /// cannot be read as a row. Asked of the file, because whoever wrote it may
  /// have closed, or be in an isolate of its own.
  ///
  /// Throws a [FileSystemException] when the file is there and the read itself
  /// fails: it may hold unsent work, so nobody may delete or replace it on this
  /// answer.
  ({String id, DateTime at, SyncState state})? _unsentIn(File file) {
    if (!file.existsSync()) return null;
    final bytes = file.readAsBytesSync();
    try {
      final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final state = syncStateFromWire(json['sync_state'] as String?);
      if (state == SyncState.synced) return null;
      final id = (json['row'] as Map)['id'] as String;
      _noteUnsentFile(id);
      return (
        id: id,
        state: state,
        at: storedClockOrEpoch(json['last_modified_at']),
      );
    } catch (e) {
      debugPrint('$debugLabel: unreadable row ${file.path}: $e');
      return null;
    }
  }

  /// Bring every other open store over these files up to what this one has just
  /// written. One with unsent work of its own, or a send under way, is told it
  /// has fallen behind instead: its rows are not all in the files.
  @protected
  Future<void> rereadPeers() async {
    for (final store in _peers.toList()) {
      final ownWork = store._draining != null ||
          store.rowsById.values.any((e) =>
              e.syncState != SyncState.synced &&
              !_sameRecord(e, rowsById[e.id]));
      try {
        if (ownWork) {
          store.onFellBehind();
        } else {
          await store.loadAll();
        }
      } catch (e) {
        debugPrint('$debugLabel: another open store was not read again: $e');
      }
    }
  }

  /// Another store over these files took a refresh this one could not.
  @protected
  void onFellBehind() {}

  /// The row id a `<id>.json` path carries.
  static String _idOfRowFile(String path) {
    final name = path.split(Platform.pathSeparator).last;
    return name.endsWith('.json')
        ? name.substring(0, name.length - '.json'.length)
        : name;
  }

  /// Hydrate rows from a backup archive (the entry `toJson()` shape). Each is
  /// written as `pendingCreate` so [syncWithServer] pushes it once the user
  /// signs in. Additive + idempotent: an id already present is left untouched
  /// so re-running a restore can't clobber a locally-newer copy. Throws, with
  /// nothing written, when a sign-out came after [mark].
  Future<int> restoreFromBackup(
    List<Map<String, dynamic>> records, {
    required AccountMark mark,
    bool generateNewIds = false,
  }) =>
      _serialised(() {
        requireMark(mark);
        return _restoreFromBackup(records, generateNewIds);
      });

  Future<int> _restoreFromBackup(
    List<Map<String, dynamic>> records,
    bool generateNewIds,
  ) async {
    var imported = 0;
    for (final json in records) {
      try {
        final record = generateNewIds ? _reKeyed(json) : json;
        if (record == null) {
          debugPrint('$debugLabel: restore refused a record it cannot re-key');
          continue;
        }
        final parsed = entryFromJson(record);
        await _catchUp(parsed.id);
        if (rowsById.containsKey(parsed.id)) continue;
        _files.of(parsed.id);
        if (!generateNewIds) _createSent.add(parsed.id);
        await _persistRow(asPendingCreate(parsed));
        imported++;
      } catch (e) {
        debugPrint('$debugLabel: restore skipped a record: $e');
      }
    }
    if (imported > 0) {
      await _persistIndex();
      notifyListeners();
    }
    return imported;
  }

  /// Re-mint a restored record's id, so restoring SOMEONE ELSE's archive
  /// can't queue a create against a primary key that already exists. Returns
  /// null when the record's shape carries no id to re-mint — refusing is the
  /// only safe answer there, because a queued foreign id produces a
  /// `pendingCreate` whose INSERT can never succeed: `pushCreate` fails on the
  /// PK (or RLS), the failure is swallowed, `hasPending` never clears, and
  /// every refresh re-runs the drain forever with no backoff.
  ///
  /// Every subclass keeps its id at `row['id']` and serialises the same
  /// `{row, sync_state, last_modified_at}` envelope, so this is generic; a
  /// future entry shape that breaks that gets refused rather than corrupted.
  Map<String, dynamic>? _reKeyed(Map<String, dynamic> json) {
    final row = json['row'];
    if (row is! Map || row['id'] is! String) return null;
    return {
      ...json,
      'row': {...Map<String, dynamic>.from(row), 'id': newUuid()},
    };
  }

  /// Return a copy of [entry] forced into `pendingCreate`, preserving its
  /// modification clock. Used by [restoreFromBackup].
  S asPendingCreate(S entry);

  /// Crypto-strong v4 UUID. Avoids a dedicated `uuid` dep — `Random.secure()`
  /// is enough. The local id becomes the server id once the INSERT succeeds.
  static String newUuid() {
    final b = List<int>.generate(16, (_) => _rand.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    String hex(int n) => n.toRadixString(16).padLeft(2, '0');
    final s = b.map(hex).join();
    return '${s.substring(0, 8)}-${s.substring(8, 12)}-'
        '${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
  }

  /// Test-only: count of per-row atomic writes [rewriteAll] has performed.
  /// The diff-before-write skip means a refresh that changes nothing leaves
  /// this flat — the regression guard for the write-amplification fix.
  @visibleForTesting
  int rewriteAtomicWrites = 0;

  /// Wipe this store's in-memory state AND its on-disk files. Called on
  /// sign-out so a different user signing in on the same device can't read
  /// (or re-sync under their own account) the prior user's rows — including
  /// unsynced `pendingCreate` rows, which `replaceFromServer` would otherwise
  /// preserve and `syncWithServer` would push into the new account. The
  /// per-user scoping the settings cache gets via keyed entries (decisions
  /// §72) isn't available here — these stores aren't user-namespaced on disk —
  /// so sign-out clears them outright. Idempotent; tolerates a per-file delete
  /// failure so one undeletable file can't strand the rest still on disk.
  ///
  /// Every other store over these files is emptied with it. Sign-out clears
  /// through an instance of its own, and a screen still holding the departed
  /// account's rows would write them back for the next one, a closed one with
  /// something under way included.
  Future<void> clear() => _serialised(() async {
        for (final store in _others.toList()) {
          store
            .._forget()
            ..notifyListeners();
        }
        await _clear();
      });

  void _forget() {
    _wipes++;
    _era
      .._left = Map.of(rowsById)
      .._createSent = {..._createSent};
    _era = StoreEra._();
    rowsById.clear();
    _createSent.clear();
    _promises.clear();
    _beforeDelete.clear();
    _trashed.clear();
    _summaries.clear();
    _writtenJson.clear();
    _indexDirty = false;
  }

  Future<void> _clear() async {
    _forget();
    _unsentFiles.remove(_chainKey);
    final d = dir;
    if (d != null && d.existsSync()) {
      // Delete EVERY file, not just `*.json`. The store owns this directory
      // outright, and `writeStringAtomic` leaves a `<name>.json.<n>.tmp`
      // sibling behind whenever the process dies between its flush and its
      // rename — an orphan that every listing in this layer filters out, so it
      // survives sign-out carrying a full row (for LocalCrossingsStore, a bib
      // number and weigh-in fields). The contract here is "nothing of the
      // prior user survives", which a filename filter can only ever
      // approximate.
      for (final entity in d.listSync()) {
        if (entity is! File) continue;
        try {
          entity.deleteSync();
        } catch (e) {
          debugPrint('$debugLabel: clear failed to delete ${entity.path}: $e');
        }
      }
    }
    notifyListeners();
  }

  @visibleForTesting
  void debugClear() {
    rowsById.clear();
    _writtenJson.clear();
    notifyListeners();
  }

  /// The full stored entry (including sync state + modification clock) for
  /// [id], or null. Test-only — production reads go through the store's typed
  /// getters.
  @visibleForTesting
  S? debugStored(String id) => rowsById[id];

  /// Read the on-disk index as a list of summary maps (newest the file's own
  /// order). Returns null on a missing / corrupt / structurally-invalid index.
  /// Test-only — production cold-load consumes the index via [loadAll].
  @visibleForTesting
  Future<List<Map<String, dynamic>>?> debugReadIndex() async {
    final index = await _readIndex();
    return index?.values.toList();
  }

  /// Load the full rows whose [summaryTimestampKey] timestamp falls in the
  /// half-open window `[from, to)`. Filters the in-memory index first, then
  /// hydrates only the matching ids from disk (their `<id>.json` files). Throws
  /// [StateError] when this store has no windowing timestamp.
  ///
  /// The single-day nutrition view uses this to replace its full-history scan.
  Future<List<S>> loadInWindow(DateTime from, DateTime to) async {
    final key = summaryTimestampKey;
    if (key == null) {
      throw StateError(
          '$debugLabel: loadInWindow requires a summaryTimestampKey');
    }
    final ids = _idsInWindow(key, from, to);
    final out = <S>[];
    for (final id in ids) {
      final resident = rowsById[id];
      if (resident != null) {
        if (!resident.isTombstone) out.add(resident);
        continue;
      }
      final hydrated = await _readRow(id);
      if (hydrated != null && !hydrated.isTombstone) out.add(hydrated);
    }
    return out;
  }

  /// Count the index rows whose timestamp falls in the half-open window
  /// `[from, to)` — without hydrating any full row. Throws [StateError] when
  /// this store has no windowing timestamp.
  Future<int> estimateRowsInWindow(DateTime from, DateTime to) async {
    final key = summaryTimestampKey;
    if (key == null) {
      throw StateError(
          '$debugLabel: estimateRowsInWindow requires a summaryTimestampKey');
    }
    return _idsInWindow(key, from, to).length;
  }

  List<String> _idsInWindow(String key, DateTime from, DateTime to) {
    final ids = <String>[];
    for (final summary in _summaries.values) {
      final raw = summary[key];
      final at = parseServerTimestamp(raw);
      if (at == null) continue;
      if (!at.isBefore(from) && at.isBefore(to)) {
        ids.add(summary['id'] as String);
      }
    }
    return ids;
  }

  Future<S?> _readRow(String id) async {
    final file = _files.existing(id);
    if (file == null) return null;
    try {
      final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      return entryFromJson(migrateRecord(json, file.path));
    } catch (e) {
      debugPrint('$debugLabel: corrupt row $id: $e');
      return null;
    }
  }
}

/// The time between two sign-outs of one store. Once it is [over] it says how
/// the sign-out found a row, so whoever read the row before knows what was sent
/// of it meanwhile and has no need to guess (decisions § 3512). The store lets
/// go of it: the rows are gone with the last form that holds it.
final class StoreEra {
  StoreEra._();

  Map<String, SyncEntry>? _left;
  Set<String> _createSent = const {};

  bool get over => _left != null;

  /// Row [id] as the sign-out took it, null when it was not here then.
  SyncEntry? left(String id) => _left?[id];

  /// Whether a create of row [id] had been sent by then.
  bool createMaySent(String id) => _createSent.contains(id);
}

/// The account a store held rows for when something began: a form opened, a
/// button was pressed.
final class AccountMark {
  const AccountMark._(this._store, this.era, this.owner);

  final OfflineSyncStore _store;
  final StoreEra era;

  /// Null when nobody was signed in, or nothing says who is.
  final String? owner;

  /// Whether the store has not been emptied by a sign-out since. Stays false
  /// once the same account is back: the rows held then are gone.
  bool get stands => !era.over;

  /// Whether what was begun then may be stored now: [stands], or the account
  /// it was begun under is signed in again. Never once another one is.
  bool get mayWrite {
    final now = OfflineSyncStore.currentUserIdProvider?.call();
    if (owner != null && now != null) return owner == now;
    return stands;
  }
}

/// What the phone did while one read was out.
class _Meanwhile<S extends SyncEntry> {
  _Meanwhile(this.began, {required this.partial});

  /// Counts up over every read, so a lower one began earlier.
  final int began;
  final bool partial;
  bool overtaken = false;
  bool outdated = false;

  /// Rows the server came to hold, or a later answer brought, as they are now.
  final Map<String, S> sent = {};

  /// Those of [sent] written here, and not only read.
  final Set<String> written = {};

  /// Rows deleted here, or that a later answer for everything no longer had.
  final Set<String> gone = {};

  /// Rows a later answer for some dates or one page no longer had, as they
  /// were.
  final Map<String, S> left = {};
}
