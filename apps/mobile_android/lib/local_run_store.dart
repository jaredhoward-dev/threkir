import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'deleted_items.dart' show DeletePromise;
import 'heart_rate_series.dart';
import 'imported_run_id.dart';
import 'legacy_route_id.dart';
import 'row_file.dart';
import 'run_delete_log.dart';
import 'run_notice_log.dart';
import 'run_stats.dart' show haversineMetres;
import 'run_upload_signal.dart';

/// The account a recording's checkpoint says it was started under, null for
/// one started signed out or written before checkpoints said so.
String? recordingOwner(Run checkpoint) {
  final owner = checkpoint.metadata?[MetadataKeys.createdByUserId];
  return owner is String && owner.isNotEmpty ? owner : null;
}

/// Persists runs as JSON files on disk for offline-first sync.
///
/// Each run is stored as a separate file: `<run-id>.json`.
/// Unsynced runs have `"synced": false` in the JSON.
///
/// An in-progress run is stored separately as `in_progress.json` and is
/// rewritten every few seconds during a recording, so a crash mid-run can
/// be recovered on next launch.
class LocalRunStore extends ChangeNotifier {
  /// The app's one live store, registered by main.dart, for a screen reached
  /// from somewhere that does not pass it (a health-consent withdrawal).
  static LocalRunStore? app;

  /// Fires when runs are marked synced or written from the server, so plan
  /// completion can be re-read without listening to every store change.
  final RunUploadSignal landed = RunUploadSignal();

  Directory? _dirOrNull;
  Directory get _dir => _dirOrNull!;
  List<Run> _runs = [];
  // The authoritative full-history projection — one lightweight RunSummary per
  // run on disk, newest-first, kept in lockstep with the per-run files. Unlike
  // `_runs` (which becomes a resident window) `_summaries` always holds every
  // row, so cold-load reads ONE index file instead of N, all-time consumers
  // see the whole history via `summaryRuns`, and the windowing of `_runs` never
  // shrinks the set the sync drain / filters work over. Persisted to
  // `index.json` (batched, atomic) as a cache of the per-run files — never the
  // sole source of truth (a missing / drifted index self-heals from the files).
  List<RunSummary> _summaries = [];
  final Set<String> _syncedIds = {};
  // Run ids whose push cannot succeed as they stand, mapped to why. A blocked
  // run is PARKED, not failed-and-queued: it is absent from `unsyncedRuns`, so
  // no drain re-sends bytes the server has already refused, and absent from the
  // residency invariant, whose whole purpose is to keep the drainable set in
  // memory. Any local mutation of the run clears the entry — the verdict is
  // about the exact bytes that were refused, and an edited run is different
  // bytes (decisions § 1070).
  final Map<String, RunPushBlockReason> _blocked = {};
  // Runs a bulk import saved that have not reached the server yet. Like a
  // parked run, and unlike every other unsynced one, they are not resident: a
  // ten-year history held in memory until it uploads is gigabytes of track.
  // [loadQueuedImports] reads them back a few at a time for
  // `drainImportQueue`. An edit takes a run out, because an edited run is an
  // ordinary unsynced one (decisions § 3019).
  final Set<String> _importQueue = {};
  // Runs the server refused over the row itself, with when to try each again.
  // Unlike a blocked run the refusal may be lifted by a server change, so the
  // run stays in `unsyncedRuns` and still reads as not synced; only an
  // automatic push leaves it out ([pushableRuns]) until then.
  final Map<String, RunRefusal> _refused = {};

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  // The deletes made on this phone, as [RunDeleteLog] last read them. The log
  // on disk decides; this is for the getters a build reads. It is read again
  // by every change made here and at the head of every sync ([syncDeletes]),
  // which is how this store learns what the other isolate's did.
  //
  // The owner on a record parallels the run owner-tag pattern (decisions §67):
  // on a shared device where User A queues a delete then signs out and User B
  // signs in, B's drain MUST skip A's. Null is untagged (queued signed out, or
  // by a build before the tag) and goes under whoever signs in next.
  Map<String, RunDeleteRecord> _deletes = {};
  static const _deletesDirname = 'deletes';
  RunDeleteLog get _deleteLog =>
      RunDeleteLog(Directory('${_dir.path}/$_deletesDirname'), () => clock());
  RunNoticeLog get _notices =>
      RunNoticeLog(Directory('${_dir.path}/run_notices'));

  /// Write down something the runner is owed a word about, for when the app is
  /// open. Auxiliary (L4): a notice that cannot be kept never stops a sync.
  void addNotice(RunNotice notice, Iterable<String> ids, String owner) {
    try {
      _notices.add(notice, ids, owner);
    } catch (e) {
      debugPrint('Run notice not kept: $e');
    }
  }

  /// Write down which of [pushed] left this phone because the account has them
  /// in Recently deleted, [inTrash]. For after [yieldToStored]: a copy it kept
  /// is parked, and its page says so. A Strava archive's runs come
  /// [fromImportQueue], and are said on the import's card.
  void noteLeftOut(List<Run> pushed, Set<String> inTrash,
      {required String owner, bool fromImportQueue = false}) {
    for (final r in pushed) {
      if (!inTrash.contains(r.id) || hasRun(r.id)) continue;
      final strava = fromImportQueue &&
          (r.externalId?.startsWith('strava:') ?? false);
      addNotice(strava ? RunNotice.leftOutOfStrava : RunNotice.leftOut, [r.id],
          owner);
    }
  }

  Set<String> noticesOf(RunNotice notice, String? owner) {
    if (_dirOrNull == null || owner == null) return const {};
    try {
      return _notices.read(notice, owner);
    } catch (e) {
      debugPrint('Run notices not read: $e');
      return const {};
    }
  }

  void clearNotices(RunNotice notice, Iterable<String> ids, String owner) {
    try {
      _notices.remove(notice, ids, owner);
    } catch (e) {
      debugPrint('Run notices not cleared: $e');
    }
  }

  // Local edits to runs that have already reached the server, by run id: the
  // fields changed and the server `updated_at` they were made on. Such a run
  // stays synced — its row exists — and is pushed by
  // `pushPendingRunEdits` as a compare-and-swap of only those columns, never
  // by the whole-row upsert, which would re-upload its track and write every
  // other field back over whatever another device changed (decisions § 2147).
  final Map<String, PendingRunEdit> _pendingEdits = {};

  /// Serialises every operation that mutates this store's DIRECTORY, on the
  /// shared per-directory chain (`serialiseStoreWrite`, § 828). Unserialised, a
  /// [delete] fired against an in-flight [save] of the same id removed the row
  /// file and the save's `rename` put it straight back — and, unlike the
  /// resurrection § 821 found on `OfflineSyncStore`, the save rebuilt `_runs`
  /// and `_summaries` too, so memory and disk AGREED on a row the user had
  /// asked to delete and no cold load could recover from it. The sidecars are
  /// worse: they are read-modify-write, so two overlapping saves each merged
  /// from a snapshot taken before the other wrote and one lost its work.
  ///
  /// This replaced a `FileLock.blockingExclusive` held over the sidecar
  /// read-modify-writes. POSIX record locks are owned by the PROCESS, so two
  /// handles in one process — including the WorkManager isolate the lock named,
  /// which shares the app process — both acquired it and excluded nothing
  /// (measured, § 829). What survives an interleaved isolate is the
  /// merge-never-replace in each writer below, not the lock.
  ///
  /// The in-progress recording path is deliberately NOT on this chain — see
  /// [saveInProgress]. Nothing here may delay an L1 write during a recording.
  String get _chainKey =>
      _dirOrNull?.path ?? 'uninitialised:${identityHashCode(this)}';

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

  /// Returns the currently-signed-in user id (or `null` for the
  /// "offline / not signed in" case). Set once at app bootstrap so
  /// every locally-saved run stamps `metadata.created_by_user_id` —
  /// the owner tag the SyncService consults during drain to keep
  /// User A's runs from accidentally syncing under User B's account
  /// on a shared device.
  ///
  /// Null by default — tests don't set it, so saved runs land
  /// without the stamp (treated as untagged / adoptable). Production
  /// wires `() => apiClient?.userId` in `main.dart`.
  ///
  /// See `docs/architecture/decisions.md § 67` for the owner-tag design.
  String? Function()? currentUserIdProvider;

  /// The id a route the runner followed is kept under now
  /// (`LocalRouteStore.currentRouteId`). A run saved after its route was given
  /// a new one may still name the old.
  String Function(String routeId)? currentRouteIdProvider;

  static const _inProgressFilename = 'in_progress.json';
  static const _inProgressRouteFilename = 'in_progress_route.json';
  // Empty, and names nobody: left where the checkpoint of a deleted account's
  // recording was, so the next launch can say why there is no run.
  static const _erasedRecordingFilename = 'in_progress_erased';
  // Sidecar file listing the ids of runs that have synced to the cloud.
  // The per-run JSON used to carry a `synced` boolean and `markSynced`
  // read-decoded-re-encoded-rewrote the whole run file just to flip that
  // bool — for a 50-run offline backlog that was 50 full round-trips
  // through the filesystem + JSON codec. The sidecar is a few kilobytes,
  // written once per markSynced call (or once per batch).
  static const _syncedIdsFilename = 'synced_ids.json';
  static const _pendingRemoteDeletesFilename = 'pending_remote_deletes.json';
  // Sidecar listing the runs whose push is parked, and why. Beside
  // `synced_ids.json` rather than inside it: that file answers "did this land",
  // this one answers "will trying again help", and folding the second into the
  // first would make an unparked run indistinguishable from a synced one.
  static const _blockedRunsFilename = 'blocked_runs.json';
  static const _importQueueFilename = 'import_queue.json';

  // Heart-rate series of imported runs whose file had no positions, one file
  // per run, kept until the series is on the server (decisions § 3174).
  static const _importedHeartRateDirname = 'import_heart_rate';
  static const _importedHeartRateSuffix = '.hr.json.gz';
  static const _heartRateRefusalsFilename = 'refused.json';

  /// Refusals of a waiting heart-rate series, hours apart, before it is
  /// parked ([noteHeartRateRefused]).
  static const int heartRateRefusalsToPark = 3;

  /// The refusal of a series whose run has no row on the server.
  static const String heartRateRunMissing = 'no_run';

  /// How long after it was parked a series is tried once more by itself, for a
  /// fault put right on the server alone (decisions § 3415).
  static const Duration heartRateParkedRetry = Duration(days: 7);
  // Sidecar of [_pendingEdits]. Absent on a store written before § 2147,
  // which reads as no pending edit.
  static const _pendingEditsFilename = 'pending_edits.json';
  // Compact on-disk projection of every run (one RunSummary each). Read first
  // on cold-load so a large history doesn't pay N file decodes up front.
  static const _indexFilename = 'index.json';

  File get _inProgressFile => File('${_dir.path}/$_inProgressFilename');
  File get _inProgressRouteFile =>
      File('${_dir.path}/$_inProgressRouteFilename');
  File get _erasedRecordingFile =>
      File('${_dir.path}/$_erasedRecordingFilename');
  File get _syncedIdsFile => File('${_dir.path}/$_syncedIdsFilename');
  File get _pendingRemoteDeletesFile =>
      File('${_dir.path}/$_pendingRemoteDeletesFilename');
  File get _blockedRunsFile => File('${_dir.path}/$_blockedRunsFilename');
  File get _importQueueFile => File('${_dir.path}/$_importQueueFilename');
  File get _pendingEditsFile => File('${_dir.path}/$_pendingEditsFilename');
  File get _indexFile => File('${_dir.path}/$_indexFilename');

  // Per-active-run waypoint cursor — how many waypoints of the
  // current in-progress run we've already persisted. Lets
  // saveInProgress append ONLY new waypoints since the last save
  // instead of re-encoding the whole track every tick. Persona-hunt
  // Round 3 finding Ultra #2: pre-fix a 50-hour 100-mile race
  // re-encoded + atomically rewrote the entire ~14 MB JSON every
  // 10 s — ~250 GB cumulative writes, battery + flash wear. Per-
  // tick cost is now O(new-waypoints) instead of O(total).
  int _inProgressWaypointsWritten = 0;
  String? _inProgressRunId;

  /// The in-flight [saveInProgress] append, or null. Two roles: it makes
  /// overlapping ticks mutually exclusive (the cursor above is read before an
  /// isolate hop and written after it, so two would append the same waypoints
  /// twice), and [clearInProgress] awaits it before deleting — the append
  /// opens in `writeOnlyAppend`, so one that lands after the delete RECREATES
  /// the file as a phantom partial for a run that has already been saved.
  Future<void>? _inFlightSave;

  /// The in-flight [clearInProgress], or null. The discard path calls
  /// `clearInProgress()` as a bare statement from a `void` method, so the
  /// future is dropped at the call site: [setInProgressAside] waits for it
  /// here, and [debugInProgressSettled] sees it.
  Future<void>? _inFlightClear;

  /// Nothing has been checkpointed since the last [clearInProgress], so a file
  /// still there is one that could not be deleted, not a run that waits.
  bool _checkpointDropped = false;

  /// Test-only: completes once the in-progress recording path is quiet.
  ///
  /// [saveInProgress] and [clearInProgress] are deliberately OFF the write
  /// chain — nothing there may delay an L1 write during a recording — so
  /// [debugWritesSettled] does not cover them. Both of their drivers then
  /// DISCARD the future: a `Timer.periodic` tick in `run_screen`'s
  /// `_attachRecordingSideEffects`, and a bare `clearInProgress()` in
  /// `_discard`. That left a real file write under the store's own directory
  /// with no observable completion anywhere, which is exactly the shape
  /// decisions § 991 closed one layer up — a widget test's `tearDown` deletes
  /// the directory while the append is still in the air.
  ///
  /// Deliberately NOT the same signal as [debugWritesSettled]: joining the two
  /// would put the recording path on the serialised chain, which is the one
  /// thing the chain's own comment forbids.
  @visibleForTesting
  Future<void> debugInProgressSettled() async {
    // Loop rather than await once: a clear awaits the in-flight save, and a
    // tick may have armed a new save while we were waiting on the last one.
    for (var i = 0; i < 8; i++) {
      final save = _inFlightSave;
      final clear = _inFlightClear;
      if (save == null && clear == null) return;
      try {
        await Future.wait([if (save != null) save, if (clear != null) clear]);
      } catch (_) {/* each path reports its own failure to its own caller */}
      if (identical(_inFlightSave, save) && identical(_inFlightClear, clear)) {
        return;
      }
    }
  }

  /// Display-side half of the §67 owner tag (issue #230): every public read
  /// seam filters to the active account's rows ∪ untagged rows, so user A's
  /// runs (with their GPS tracks + home start points) stop rendering for
  /// user B on a shared device. The push side has filtered on the same tag
  /// since §67; untagged rows (legacy, or recorded signed out) stay visible
  /// to everyone and are adopted on push, matching the §67 null-owner rule.
  bool _ownerTagVisible(String? ownerTag) {
    if (ownerTag == null || ownerTag.isEmpty) return true;
    // An UNWIRED provider (tests, pre-bootstrap) means no filtering; a
    // wired provider returning null means signed out — tagged rows hide.
    final provider = currentUserIdProvider;
    if (provider == null) return true;
    return provider() == ownerTag;
  }

  bool _runVisible(Run r) => _ownerTagVisible(
      r.metadata?[MetadataKeys.createdByUserId] as String? ??
          _indexOwners[r.id]);

  /// Beside `run` in a pulled run's file: whom it was pulled for. Not in the
  /// run's own metadata, which is the server's.
  static const String _ownerKey = 'owner';

  /// Owner tags the index holds, by run id. A pulled run's metadata carries
  /// none (decisions § 3177).
  final Map<String, String> _indexOwners = {};

  void _noteIndexOwners() {
    _indexOwners.clear();
    for (final s in _summaries) {
      if (!_untagged(s)) _indexOwners[s.id] = s.createdByUserId!;
    }
  }

  bool _summaryVisible(RunSummary s) => _ownerTagVisible(s.createdByUserId);

  List<Run> get runs =>
      List.unmodifiable(_runs.where(_runVisible));

  /// The full-history lightweight index (every visible row, newest-first).
  /// Filters / sorts that need the whole set read this instead of [runs]
  /// (which becomes a resident window). Carries scalars only — no track.
  List<RunSummary> get summaries =>
      List.unmodifiable(_summaries.where(_summaryVisible));

  /// Full history as track-less [Run]s rebuilt from [summaries]. The seam every
  /// all-time consumer (fitness, mileage, goals, gear backfill, period summary,
  /// recap, intensity) reads so it keeps whole-history correctness without the
  /// store holding every full [Run] resident. Anything needing a track must
  /// hydrate the real run via [runById].
  List<Run> get summaryRuns =>
      [for (final s in _summaries.where(_summaryVisible)) s.toRun()];

  // Unsynced runs are ALWAYS resident in `_runs` (the residency invariant:
  // window ∪ unsynced), and they carry their GPS track — which the sync drain
  // uploads — so this reads the full Runs from `_runs`, never the track-less
  // summaries. Correctness after windowing rests on that invariant; the
  // architecture guards pin it. Owner-filtered like every read seam — the
  // drain's filterRunsForCurrentUser applies the same rule, so this is
  // defence in depth plus an honest unsyncedCount badge.
  //
  // Refused runs go last, so that finding them again cannot use up the
  // requests a push has for the runs that would land.
  List<Run> get unsyncedRuns {
    final out = _runs
        .where((r) =>
            !_syncedIds.contains(r.id) &&
            !_blocked.containsKey(r.id) &&
            !_importQueue.contains(r.id) &&
            !_deletes.containsKey(r.id) &&
            _runVisible(r))
        .toList();
    if (_refused.isEmpty) return out;
    return [
      ...out.where((r) => !_refused.containsKey(r.id)),
      ...out.where((r) => _refused.containsKey(r.id)),
    ];
  }

  int get unsyncedCount => unsyncedRuns.length;

  /// [unsyncedRuns] without the ones whose last refusal is too recent to ask
  /// about again ([noteRefused]). What an automatic push sends.
  List<Run> get pushableRuns {
    final now = clock();
    return [
      for (final r in unsyncedRuns)
        if (_refused[r.id]?.holdsAt(now) != true) r,
    ];
  }

  /// Record which runs a push had refused over their own row, by reason. The
  /// same reason again doubles the wait, from an hour up to a day. Any local
  /// change to a run, or its landing, forgets it: that is a different row, so
  /// one changed while [sent] was on its way is not held either.
  Future<void> noteRefused(Map<String, String> reasons,
          {required Iterable<Run> sent}) =>
      _serialised(() => _noteRefused(reasons, sent));

  Future<void> _noteRefused(
      Map<String, String> reasons, Iterable<Run> sent) async {
    if (reasons.isEmpty) return;
    final now = clock();
    final pushed = {for (final r in sent) r.id: r};
    final changed = {
      for (final r in _runs)
        if (pushed[r.id] case final p? when !identical(p, r)) r.id,
    };
    reasons.forEach((id, reason) {
      if (changed.contains(id)) return;
      // An automatic push never sends a run that is still waiting, so this is
      // the runner asking again. That must not push the automatic try back.
      final last = _refused[id];
      if (last != null && last.reason == reason && last.holdsAt(now)) return;
      _refused[id] = RunRefusal.after(last, reason, now);
      _clearedBlocked.remove(id);
    });
    await _persistBlockedRuns();
  }

  /// Whether [runId] is confirmed pushed — the sidecar state, owner-blind.
  bool isSynced(String runId) => _syncedIds.contains(runId);

  /// The id of every run on the device, owner-blind — the full-history index,
  /// not the resident window. The missing-run reconcile diffs the server's
  /// owned set against this, so a row the owner tag hides is still "held" and
  /// is not re-fetched on every refresh.
  Set<String> get knownIds => {for (final s in _summaries) s.id};

  /// Runs whose push is parked, mapped to why. Keyed by id because a parked
  /// run is deliberately NOT resident — see [_blocked].
  Map<String, RunPushBlockReason> get blockedRuns => Map.unmodifiable(_blocked);

  RunPushBlockReason? blockedReason(String runId) =>
      _blocked[currentRunId(runId)];

  /// The parked runs this account can see, newest-first. Read from
  /// `_summaries` (every local row) rather than `_runs` (the drainable window),
  /// because a parked run is evicted from residency by construction.
  List<RunSummary> get blockedSummaries => _summaries
      .where((s) => _blocked.containsKey(s.id) && _summaryVisible(s))
      .toList();

  int get blockedCount => blockedSummaries.length;

  /// How many of [blockedSummaries] wait on a run deleted elsewhere rather
  /// than on an upload the server refused; the two are told differently.
  int get deletedElsewhereCount => blockedSummaries
      .where((s) => _blocked[s.id] == RunPushBlockReason.deletedElsewhere)
      .length;

  /// Default count of newest full [Run]s held resident once the store windows.
  /// The resident set is this newest slice UNION all unsynced runs (which must
  /// always be reachable for the sync drain — see [unsyncedRuns]).
  static const int kResidentWindow = 200;

  /// Effective resident-window size for cold-load hydration. Overridable in
  /// tests so the windowing behaviour can be exercised without seeding hundreds
  /// of run files.
  @visibleForTesting
  int residentWindow = kResidentWindow;

  /// The newest [count] resident runs ∪ all unsynced, newest-first. The History
  /// timeline + run-list feed read this rather than [summaries] when they need
  /// full [Run]s (not just scalars). Identical to [runs] until the store
  /// windows; afterwards it's an explicit, sized view.
  List<Run> recentWindow([int count = kResidentWindow]) {
    // Sort by date first — `save` inserts a new run at the front assuming it's
    // the newest, which a manual back-dated add-run can violate, so `_runs`
    // insertion order isn't a reliable date order. Owner-filter BEFORE the
    // take so another account's rows can't shrink the visible window.
    final sorted = _runs.where(_runVisible).toList()
      ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
    final out = sorted.take(count).toList();
    final ids = out.map((r) => r.id).toSet();
    for (final r in sorted) {
      if (!_syncedIds.contains(r.id) &&
          !_importQueue.contains(r.id) &&
          ids.add(r.id)) {
        out.add(r);
      }
    }
    out.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return out;
  }

  /// Resolve a full [Run] (with track + complete metadata) by id: a resident
  /// copy if present, else hydrated from its on-disk file, else null when the id
  /// isn't in the index at all. The on-demand hydration path every detail /
  /// nav surface uses so it works for a run outside the resident window.
  Future<Run?> runById(String id) async {
    final run = await _runByIdRaw(currentRunId(id));
    if (run == null || !_runVisible(run)) return null;
    return run;
  }

  /// Unfiltered resolve for the store's own ingest paths (the remote merge
  /// must see another account's local copy to avoid clobbering it).
  Future<Run?> _runByIdRaw(String id) async {
    for (final r in _runs) {
      if (r.id == id) return r;
    }
    if (!_summaries.any((s) => s.id == id)) return null;
    final loaded = await _readRunOf(id);
    return loaded?.run;
  }

  /// The runs among [ids] whose file holds no track, read in full.
  ///
  /// A run the index knows to have a track is not opened. A row whose index
  /// does not say (written before the index carried it) is opened as before,
  /// and what the file showed is kept in the index so the next call does not
  /// open it again. Keeping it is its own effect: when it fails the runs are
  /// still returned.
  Future<List<Run>> tracklessRuns(Iterable<String> ids) async {
    final wanted = ids.toSet();
    final known = {
      for (final s in _summaries)
        if (wanted.contains(s.id)) s.id: s.hasTrack,
    };
    final out = <Run>[];
    final learned = <String, bool>{};
    final tracklessWritesBefore = _tracklessWrites;
    for (final id in ids) {
      if (known[id] == true) continue;
      final run = await runById(id);
      if (run == null) continue;
      if (known[id] == null && known.containsKey(id)) {
        learned[id] = finiteWaypoints(run.track).isNotEmpty;
      }
      if (run.track.isEmpty) out.add(run);
    }
    if (learned.isNotEmpty) {
      try {
        // Inside the write chain, so no run file is part-way written, and a
        // track seen in a file that has since been written without one is
        // not kept.
        await _serialised(() async {
          if (_tracklessWrites != tracklessWritesBefore) {
            learned.removeWhere((_, has) => has);
          }
          for (var i = 0; i < _summaries.length; i++) {
            final has = learned[_summaries[i].id];
            if (has != null && _summaries[i].hasTrack == null) {
              _summaries[i] = _summaries[i].withHasTrack(has);
            }
          }
          if (learned.isNotEmpty) await _persistIndex();
        });
      } catch (e) {
        debugPrint('local_run_store: could not note which runs have a track: $e');
      }
    }
    return out;
  }

  /// Hydrate the next [count] oldest not-yet-resident runs (by index order)
  /// into [_runs] from disk, returning how many were added. The run-list's
  /// "load more" calls this to extend the window before falling back to a cloud
  /// fetch. A no-op (returns 0) while every row is already resident.
  Future<int> hydrateOlder(int count) async {
    if (count <= 0) return 0;
    final residentIds = _runs.map((r) => r.id).toSet();
    final missing = _summaries
        .where((s) => !residentIds.contains(s.id))
        .take(count)
        .map((s) => s.id)
        .toList();
    if (missing.isEmpty) return 0;
    final loaded = await Future.wait(
      missing.map((id) => _readRunOf(id)),
      eagerError: false,
    );
    var added = 0;
    for (final entry in loaded) {
      if (entry == null) continue;
      _runs.add(entry.run);
      added++;
    }
    if (added > 0) {
      _runs.sort((a, b) => b.startedAt.compareTo(a.startedAt));
      notifyListeners();
    }
    return added;
  }

  /// Run ids that the user asked to delete but whose remote-side
  /// `api.deleteRun` failed (network error, RLS, transient 5xx). The
  /// SyncService retries these on the next sync trigger. Surfaced as
  /// an unmodifiable view so callers can't mutate the set directly —
  /// use [markPendingRemoteDelete] / [clearPendingRemoteDelete].
  ///
  /// Includes every queued id regardless of owner — use
  /// [pendingRemoteDeletesForUser] for the per-user drainable subset.
  Set<String> get pendingRemoteDeleteIds =>
      Set<String>.unmodifiable(
          _deletes.values.where((d) => d.wanted).map((d) => d.id));

  /// Runs with something never uploaded that a delete holds back from the
  /// queue: asked for, on its way, or kept while the request was out. The
  /// backup takes them, since no other copy exists.
  List<Run> get runsHeldByDelete => [
        for (final r in _runs)
          if (!_syncedIds.contains(r.id) &&
              _deletes.containsKey(r.id) &&
              _runVisible(r))
            r,
      ];

  /// Whether the runner chose to keep [runId] while its delete was out.
  bool keptFromDelete(String runId) =>
      _deletes[runId]?.state == RunDeleteState.kept;

  /// Subset of [pendingRemoteDeleteIds] that the currently-signed-in
  /// [userId] is allowed to drain. A pending delete is drainable when:
  ///
  ///  * its owner tag matches [userId], OR
  ///  * its owner tag is null (untagged / legacy / queued while signed-
  ///    out — adopts to whoever is signed in next, mirroring the run
  ///    owner-adoption rule).
  ///
  /// Used by [SyncService._drainPendingDeletes] to keep User A's
  /// queued deletes from being attempted under User B's session on a
  /// shared device. See `docs/architecture/decisions.md § 67` for the parallel
  /// run owner-tag design.
  Set<String> pendingRemoteDeletesForUser(String? userId) {
    if (userId == null) return const <String>{};
    return {
      for (final d in _deletes.values)
        if (d.wanted && (d.owner == null || d.owner == userId)) d.id,
    };
  }

  /// The owner user_id stamped on a pending-delete entry, or null when
  /// the entry is untagged (legacy / queued-while-signed-out) or the id
  /// isn't in the queue. Exposed for tests that need to assert the tag.
  @visibleForTesting
  String? debugPendingRemoteDeleteOwner(String runId) =>
      _deletes[runId]?.owner;

  /// Test-only seed that populates the in-memory list directly,
  /// bypassing `init()` + `_loadAll()` and their parallel async file
  /// reads. The `Future.wait` over `readAsString` in `_loadAll`
  /// interacts poorly with `flutter_test`'s fake-async zone for
  /// non-empty directories (RunsScreen widget tests hang for >10
  /// minutes — same root cause as the listSync revert). Tests that
  /// need a populated store call this instead. Production code never
  /// touches it.
  @visibleForTesting
  void debugSeed(Iterable<Run> runs, {Directory? dir, bool synced = true}) {
    if (dir != null) _dirOrNull = dir;
    _runs = List<Run>.from(runs);
    _runs.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    if (synced) {
      _syncedIds.addAll(_runs.map((r) => r.id));
    }
    _summaries = [
      for (final r in _runs)
        RunSummary.fromRun(r, synced: _syncedIds.contains(r.id)),
    ];
    notifyListeners();
  }

  /// Call once at startup. Pass [overrideDirectory] in tests to avoid the
  /// `path_provider` plugin channel — the store will write runs to the
  /// supplied directory instead of the platform documents dir.
  Future<void> init({Directory? overrideDirectory}) async {
    if (overrideDirectory != null) {
      _dirOrNull = overrideDirectory;
    } else {
      final appDir = await getApplicationDocumentsDirectory();
      _dirOrNull = Directory('${appDir.path}/runs');
    }
    if (!_dir.existsSync()) {
      _dir.createSync(recursive: true);
    }
    await _serialised(_loadAll);
  }

  /// Save a freshly-recorded run locally and mark it unsynced.
  ///
  /// Returns the RESIDENT instance — the stamped/owner-tagged copy actually
  /// held in `_runs`, not the argument. [markManySynced] identifies rows by
  /// object identity, so a caller that saves and then pushes must hand back
  /// what was stored: passing its own instance can never match, and the run
  /// would stay unsynced forever while re-uploading its full track on every
  /// drain.
  Future<Run> save(Run run) => _serialised(() => _save(run));

  /// [save] for a recording, which stays [owner]'s: whoever was signed in when
  /// it started, not whoever is by the time it ends (decisions § 3476). With no
  /// [owner], started signed out, it is claimed as [save] claims any run.
  ///
  /// Null, with nothing saved, when [owner]'s account has been deleted: the run
  /// is nobody else's (decisions § 3501).
  ///
  /// [unlessHeld] for a checkpoint: a copy already saved with no less in it is
  /// left as it is. Asked in turn, so a Stop still saving comes first.
  Future<Run?> saveRecording(Run run,
      {required String? owner, bool unlessHeld = false}) {
    if (owner == null || owner.isEmpty) {
      if (!unlessHeld) return save(run);
      return _serialised(
          () async => holdsAllOf(run) ? run : await save(run));
    }
    return _serialised(() async {
      if (isErased(owner)) return null;
      if (unlessHeld && holdsAllOf(run)) return run;
      return _save(run, owner: owner);
    });
  }

  /// Whether a copy no shorter than [checkpoint] is already saved.
  bool holdsAllOf(Run checkpoint) => _summaries.any(
      (s) => s.id == checkpoint.id && s.duration >= checkpoint.duration);

  final Set<String> _erasedOwners = {};

  /// Whether [owner]'s account was deleted while this store was open.
  bool isErased(String? owner) => _erasedOwners.contains(owner);

  /// Whether a deleted account's recording was still going, or unfinished,
  /// when its checkpoint was last due. [clearInProgress] forgets it.
  bool get erasedRecordingLeft => _erasedRecordingFile.existsSync();

  void _noteErasedRecording() {
    try {
      _erasedRecordingFile.createSync();
    } catch (e) {
      debugPrint('Erased recording not noted: $e');
    }
  }

  /// [save] for a run an import read for the account [readFor], null for
  /// nobody. Throws [ImportAccountChanged], with nothing saved, once another
  /// account or none is signed in.
  Future<Run> saveImport(Run run, {required String? readFor}) =>
      _serialised(() {
        requireAccount(readFor);
        return _save(run);
      });

  void requireAccount(String? readFor) {
    final current = currentUserIdProvider;
    if (readFor == null || readFor.isEmpty || current == null) return;
    if (current() != readFor) throw const ImportAccountChanged();
  }

  Future<Run> _save(Run run, {String? owner}) async {
    _unbury([run.id]);
    if (run.metadata?[MetadataKeys.exportedRunId] case final String from
        when from == run.externalId && hasRun(run.id)) {
      // Written again with a map it did not have. It is no longer a copy as
      // read, which gives way to the account's, so what it gained is sent.
      run = _withMetadata(run, const {}, without: MetadataKeys.exportedRunId);
    }
    Run stamped = _withLastModified(
        _withClimb(_withCurrentRoute(run)), DateTime.now());
    // Owner-tag the run with the userId that was signed in at save
    // time. Prevents the cross-user contamination bug on a shared
    // device — when User A records a run, signs out, and User B
    // signs in, the run still carries A's tag and the SyncService
    // skips it during B's drain. See `docs/architecture/decisions.md § 67`.
    final ownerId = owner ?? currentUserIdProvider?.call();
    if (ownerId != null && ownerId.isNotEmpty) {
      stamped = _withCreatedByUserId(stamped, ownerId);
    }
    final file = _files.of(stamped.id);
    final data = {
      kLocalStoreVersionKey: kLocalStoreSchemaVersion,
      'run': stamped.toJson(),
      'synced': false,
    };
    // The terminal save serialises the ENTIRE track. For a multi-day ultra
    // (150k+ waypoints) a synchronous jsonEncode on the UI isolate froze the
    // app at the exact moment a runner finished — the one save guaranteed to
    // see the largest track in the app. Encode off-isolate (mirrors
    // saveInProgress / loadInProgress); the atomic tmp+rename write stays on
    // the calling isolate, so crash-safety + the save-before-clearInProgress
    // ordering are unchanged.
    final encoded = await compute(_encodeJson, data);
    await _writeRunFiles([stamped], () => writeStringAtomic(file, encoded));
    _runs.removeWhere((r) => r.id == stamped.id);
    _runs.insert(0, stamped);
    // Re-saving a known id (a backup restore, a re-import) is a local edit and
    // must become DURABLY unsynced — `synced_ids.json` outranks the index on
    // cold load, so leaving the id there re-marks the run synced next launch
    // and the rewritten file never drains. Skipped for a brand-new id, which
    // was never in the set: the terminal run save stays one write.
    final wasSynced = _syncedIds.remove(stamped.id);
    final wasQueued = _clearQueuedInMemory([stamped.id]);
    final wasBlocked = _clearBlockedInMemory([stamped.id]);
    _forgetHeartRateRefusals([stamped.id]);
    // The whole-row upsert this queues carries every field, so a pending
    // field edit to the same id has nothing left to say.
    final hadPendingEdit = _clearPendingEditsInMemory([stamped.id]);
    _upsertSummary(stamped, synced: false);
    if (wasSynced) await _persistSyncedIds();
    if (wasQueued) await _persistImportQueue();
    if (wasBlocked) await _persistBlockedRuns();
    if (hadPendingEdit) await _persistPendingEdits();
    await _persistIndex();
    notifyListeners();
    return stamped;
  }

  /// Give the runs a file brought in while signed out the ids [userId]'s
  /// account has for them, before any goes up. The id one was saved under is
  /// the same for every account, and the database takes it only once
  /// (decisions § 3378).
  ///
  /// The new files are written before the old ones go. A stop in between
  /// leaves both, and the next call finishes: the id is derived from the
  /// account and the file, so a run that has it already is the same import.
  ///
  /// [notOnAccount] are the members of [sharedImportIds] the account has no row
  /// for. The others keep their id: such a run went up before and its answer
  /// was lost, so its edit belongs on that row (decisions § 3398).
  Future<void> adoptImports(String userId,
          {Set<String> notOnAccount = const {}}) =>
      _serialised(() => _adopt(userId, unsyncedRuns, notOnAccount));

  /// [adoptImports] for runs a bulk import left in the queue, which are read a
  /// few at a time ([loadQueuedImports]).
  Future<void> adoptQueuedImports(String userId, List<Run> runs,
          {required Set<String> notOnAccount}) =>
      _serialised(() => _adopt(
          userId,
          [
            for (final r in runs)
              if (_importQueue.contains(r.id)) r,
          ],
          notOnAccount));

  /// The unsent runs of [userId], or of nobody yet, that an older build saved
  /// under the id every account would give the same activity, and may have
  /// sent. A newer one marks them with [MetadataKeys.exportedRunId] and gives
  /// them the account's id before they first go up.
  Set<String> sharedImportIds(String userId) => {
        for (final r in unsyncedRuns)
          if (_mayBe(r, userId) &&
              hasSharedImportId(r) &&
              r.metadata?[MetadataKeys.exportedRunId] == null)
            r.id,
      };

  /// The ids [_adopt] took from runs, each to the one it gave, newest last. A
  /// page may still be open on the old one, and the other isolate's store may
  /// still hold the run under it (decisions § 3415).
  Map<String, String> _moved = {};
  static const int kMovedIdsKept = 2000;

  /// In a folder of its own: every JSON file beside the runs is read as one.
  File get _movedFile => File('${_dir.path}/moved_ids/ids.json');

  /// The id the run [id] names is kept under now.
  String currentRunId(String id) {
    var now = id;
    for (var i = 0; i < 4; i++) {
      final next = _moved[now];
      if (next == null || hasRun(now)) break;
      now = next;
    }
    return now;
  }

  void _readMoved() {
    if (_dirOrNull == null) return;
    try {
      final file = _movedFile;
      if (!file.existsSync()) return;
      final data = jsonDecode(file.readAsStringSync());
      final raw = data is Map ? data['moved'] : null;
      if (raw is! Map) return;
      _moved = {
        for (final e in raw.entries)
          if (e.key is String && e.value is String)
            e.key as String: e.value as String,
      };
    } catch (e) {
      debugPrint('Failed to read moved run ids: $e');
    }
  }

  Future<void> _writeMoved(Map<String, String> added) async {
    _readMoved();
    final all = {..._moved}
      ..removeWhere((id, _) => added.containsKey(id))
      ..addAll(added);
    _moved = {
      for (final e in all.entries.skip(
          all.length > kMovedIdsKept ? all.length - kMovedIdsKept : 0))
        e.key: e.value,
    };
    try {
      await _movedFile.parent.create(recursive: true);
      await writeJsonAtomic(_movedFile, {
        kLocalStoreVersionKey: kLocalStoreSchemaVersion,
        'moved': _moved,
      });
    } catch (e) {
      debugPrint('Failed to write moved run ids: $e');
    }
  }

  /// Take up what the other isolate's [_adopt] did: a run held here under an
  /// id whose file is gone is read again under its new one, with its state.
  /// Left as it was, an edit would be written nowhere, and the copy in memory
  /// would go up again.
  Future<void> _catchUpMoved() async {
    if (_dirOrNull == null) return;
    _readMoved();
    if (_moved.isEmpty) return;
    final stale = [
      for (final s in _summaries)
        if (_moved.containsKey(s.id) && !_hasRunFile(s.id)) s.id,
    ];
    if (stale.isEmpty) return;
    final synced = await _readSyncedIdsSidecar() ?? const <String>{};
    final queued = await _readImportQueue();
    final blocked = await _readBlockedRuns() ?? const {};
    for (final old in stale) {
      final id = _moved[old]!;
      Run? moved;
      if (!hasRun(id) && _hasRunFile(id)) {
        moved = (await _readRunOf(id))?.run;
        if (moved == null) continue;
      }
      _runs.removeWhere((r) => r.id == old);
      _summaries.removeWhere((s) => s.id == old);
      _indexOwners.remove(old);
      _syncedIds.remove(old);
      _clearBlockedInMemory([old]);
      _clearQueuedInMemory([old]);
      if (moved == null) continue;
      if (synced.contains(id)) _syncedIds.add(id);
      if (queued.contains(id)) _importQueue.add(id);
      if (blocked[id] case final reason?) _blocked[id] = reason;
      if (!_importQueue.contains(id) && !_blocked.containsKey(id)) {
        _runs.add(moved);
      }
      _upsertSummary(moved, synced: _syncedIds.contains(id));
    }
    _runs.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    await _persistIndex();
    notifyListeners();
  }

  static bool _untaggedRun(Run run) {
    final owner = run.metadata?[MetadataKeys.createdByUserId];
    return owner is! String || owner.isEmpty;
  }

  static bool _mayBe(Run run, String userId) =>
      _untaggedRun(run) ||
      run.metadata?[MetadataKeys.createdByUserId] == userId;

  Future<void> _adopt(
      String userId, List<Run> from, Set<String> notOnAccount) async {
    // The other isolate may have been asked to delete one since.
    _readDeletes();
    final deleting = pendingRemoteDeletesForUser(userId);
    final known = knownIds;
    final now = DateTime.now();
    final taken = <String, Run>{};
    final gone = <String, String>{};
    final queued = <String>{};
    for (final run in from) {
      if (deleting.contains(run.id) || !_mayBe(run, userId)) continue;
      final exported = run.metadata?[MetadataKeys.exportedRunId];
      final shared = hasSharedImportId(run);
      final String original;
      if (exported is String && (shared || _untaggedRun(run))) {
        original = exported;
      } else if (shared && notOnAccount.contains(run.id)) {
        original = run.externalId!;
      } else {
        continue;
      }
      final id = restoredCopyId(userId, original);
      if (id == run.id || taken.containsKey(id)) continue;
      final beside = known.contains(id)
          ? await _oldCopyBeside(run, id)
          : _OldCopy.replace;
      if (beside == _OldCopy.keep) continue;
      if (!await _copyImportedHeartRate(run.id, id)) continue;
      gone[run.id] = id;
      if (beside == _OldCopy.drop) continue;
      if (_importQueue.contains(run.id)) queued.add(id);
      taken[id] = _withLastModified(
          _withCreatedByUserId(
              _withMetadata(
                  _withId(run, id), {MetadataKeys.exportedRunId: original}),
              userId),
          now);
    }
    if (gone.isEmpty) return;
    final adopted = taken.values.toList();
    try {
      _unbury(taken.keys);
      if (queued.isNotEmpty) {
        // First, as in [_saveImportedRuns].
        _importQueue.addAll(queued);
        _clearedQueued.removeAll(queued);
        await _persistImportQueue(unwritten: queued);
      }
      await _writeEncodedRuns(adopted);
    } catch (e) {
      debugPrint('Failed to take up ${adopted.length} imports: $e');
      return;
    }
    _runs = [
      for (final r in adopted)
        if (!queued.contains(r.id)) r,
      for (final r in _runs)
        if (!taken.containsKey(r.id)) r,
    ]..sort((a, b) => b.startedAt.compareTo(a.startedAt));
    for (final run in adopted) {
      _upsertSummary(run, synced: false);
    }
    // Before the old files go: whoever finds one gone has to find where to.
    await _writeMoved(gone);
    _readDeletes();
    for (final MapEntry(key: old, value: id) in gone.entries) {
      // Another account's delete is of its own copy, not of this one.
      if (_deletes[old] case final d?
          when d.wanted && (d.owner == null || d.owner == userId)) {
        _deleteLog.ask([id], d.owner, promise: d.promise);
      }
    }
    // Writes the index once, for the new runs and the old.
    await _deleteMany(gone.keys);
  }

  /// Put the heart rate waiting for [from] beside [to] too. [from]'s goes with
  /// the run. False when it could not be read or written.
  Future<bool> _copyImportedHeartRate(String from, String to) async {
    if (_dirOrNull == null) return true;
    final file = _importedHeartRateFile(from);
    if (!file.existsSync() || _importedHeartRateFile(to).existsSync()) {
      return true;
    }
    try {
      return await _writeImportedHeartRate(to, await file.readAsBytes());
    } catch (e) {
      debugPrint('Failed to read the heart rate of import $from: $e');
      return false;
    }
  }

  /// Writes in groups of [kRemoteWriteBatch]: a phone lets an app hold only so
  /// many files open, and an import can bring a thousand runs.
  Future<void> _writeEncodedRuns(List<Run> runs) async {
    final encoded = await compute(_encodeRunFiles, runs);
    await _writeRunFiles(runs, () async {
      for (var i = 0; i < runs.length; i += kRemoteWriteBatch) {
        await Future.wait([
          for (var j = i; j < i + kRemoteWriteBatch && j < runs.length; j++)
            writeStringAtomic(_files.of(runs[j].id), encoded[j]),
        ]);
      }
    });
  }

  static bool _isEdited(Run run) =>
      run.metadata?[MetadataKeys.editedHere] == true;

  /// What becomes of [old] when the same import is here already as [id]. It is
  /// kept when both were edited apart, or when the other has gone up without
  /// this one's edit: the upload then compares them and asks the runner.
  Future<_OldCopy> _oldCopyBeside(Run old, String id) async {
    final other = await _runByIdRaw(id);
    if (other == null) return _OldCopy.keep;
    if (!_isEdited(old) ||
        changedRunFields(other, old)
            .difference({RunEditField.metadata(MetadataKeys.createdByUserId)})
            .isEmpty) {
      return _OldCopy.drop;
    }
    return _isEdited(other) ||
            _syncedIds.contains(id) ||
            _blocked.containsKey(id)
        ? _OldCopy.keep
        : _OldCopy.replace;
  }

  static Run _withId(Run run, String id) => Run(
        id: id,
        startedAt: run.startedAt,
        duration: run.duration,
        distanceMetres: run.distanceMetres,
        track: run.track,
        routeId: run.routeId,
        source: run.source,
        externalId: run.externalId,
        metadata: run.metadata,
        createdAt: run.createdAt,
      );

  /// Whether a run with this id exists anywhere in the local history — the
  /// full-index test, unlike [contains], which only sees the resident window.
  /// Unfiltered by owner on purpose: the backup restore uses it to refuse to
  /// clobber a local copy, and another account's file is still a local copy.
  bool hasRun(String id) => _summaries.any((s) => s.id == id);

  /// Return a copy of [run] with `metadata.created_by_user_id`
  /// stamped. Public so the SyncService can adopt previously-
  /// untagged runs onto a freshly-signed-in user.
  static Run withCreatedByUserId(Run run, String userId) =>
      _withCreatedByUserId(run, userId);

  static Run _withCreatedByUserId(Run run, String userId) {
    final metadata = Map<String, dynamic>.from(run.metadata ?? {});
    metadata[MetadataKeys.createdByUserId] = userId;
    return Run(
      id: run.id,
      startedAt: run.startedAt,
      duration: run.duration,
      distanceMetres: run.distanceMetres,
      track: run.track,
      routeId: run.routeId,
      source: run.source,
      externalId: run.externalId,
      metadata: metadata,
      createdAt: run.createdAt,
    );
  }

  /// Save a run that came from the backend. Marks it as already synced.
  ///
  /// The merge is [_mergeRemote]'s; no device clock decides it.
  /// Tagged with whoever is signed in as it is called, not once the queue of
  /// writes gets to it.
  Future<void> saveFromRemote(Run run) =>
      _serialisedPull([run], () => _saveFromRemote(run));

  Future<void> _serialisedPull(
    Iterable<Run> runs,
    Future<void> Function() write,
  ) {
    final owner = currentUserIdProvider?.call();
    return _serialised(() {
      _tagInIndex(owner, runs.map((r) => r.id));
      return write();
    });
  }

  /// Have the summaries of [ids] written with [owner]'s tag, unless they
  /// already carry one.
  void _tagInIndex(String? owner, Iterable<String> ids) {
    if (owner == null || owner.isEmpty) return;
    for (final id in ids) {
      _indexOwners.putIfAbsent(id, () => owner);
    }
  }

  Future<void> _saveFromRemote(Run run) async {
    _forgetHeartRateRefusals([run.id], reason: heartRateRunMissing);
    final rebasedBefore = _pendingEdits[run.id];
    final result = await _mergeRemote(run);
    if (result == null) return;
    final merged = result.merged;
    _unbury([merged.id]);
    final file = _files.of(merged.id);
    final data = {
      kLocalStoreVersionKey: kLocalStoreSchemaVersion,
      'run': merged.toJson(),
      'synced': true,
      _ownerKey: ?_indexOwners[merged.id],
    };
    await _writeRunFiles([merged], () => writeJsonAtomic(file, data));
    _runs.removeWhere((r) => r.id == merged.id);
    _runs.insert(0, merged);
    _runs.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    _syncedIds.add(merged.id);
    _upsertSummary(merged, synced: true);
    if (!identical(rebasedBefore, _pendingEdits[run.id])) {
      await _persistPendingEdits();
    }
    await _persistIndex();
    notifyListeners();
    landed.fire();
    await _dropOtherCopies([merged]);
  }

  /// Drop local copies of an activity the server holds under another id.
  ///
  /// `(user_id, external_id)` is unique on the server, so when a pulled row
  /// names an external id a different local run also carries, that local run
  /// is a second copy of it: an archive imported here before the same
  /// activity arrived from web or the Strava link. One with a change of its
  /// own still to send is kept, and so is one not uploaded yet: its push
  /// compares the two and knows what this copy would take with it.
  Future<void> _dropOtherCopies(Iterable<Run> pulled) async {
    final serverIdOf = {
      for (final r in pulled)
        if (r.externalId case final ext? when ext.isNotEmpty) ext: r.id,
    };
    if (serverIdOf.isEmpty) return;
    final copies = [
      for (final s in _summaries)
        if (serverIdOf[s.externalId] case final id?
            when id != s.id &&
                _summaryVisible(s) &&
                !_pendingEdits.containsKey(s.id) &&
                _syncedIds.contains(s.id))
          s.id,
    ];
    if (copies.isNotEmpty) await _deleteMany(copies);
  }

  /// What a pulled server row becomes locally, or null to keep the local copy.
  ///
  /// No device clock takes part (decisions § 2147). A local copy the server
  /// has not confirmed — a run not pushed yet, a whole-row rewrite such as a
  /// re-import, a parked run — is kept, and its own upsert carries it. A
  /// synced copy with a pending edit takes the server row with the edit's
  /// fields laid on top, so the server's changes to every other field land,
  /// and the edit is re-based onto the row's `updated_at` and stays pending.
  /// A synced copy the pulled row differs from only in its server
  /// `updated_at` and a climb the copy already shows is kept as it is
  /// ([pulledChangesOnlyClimb]), so the server's climb backfill does not
  /// rewrite every run file of a long history (decisions § 3107, § 3124).
  /// Any other copy is replaced by the server row outright. Either way a
  /// local track survives a pulled row that carries none (tracks live in
  /// Storage and are lazy-loaded), unless the account has another
  /// ([_underPulled]); an out-of-window copy is hydrated for it and stays
  /// out of the window.
  Future<({Run merged, bool windowedOut})?> _mergeRemote(Run run) async {
    final existing = _runs.where((r) => r.id == run.id).firstOrNull;
    final known = existing != null || _summaries.any((s) => s.id == run.id);
    if (known && !_syncedIds.contains(run.id)) return null;
    final windowedOut = existing == null && known;
    final pending = _pendingEdits[run.id];
    var local = existing;
    if (local == null && known && (pending != null || run.track.isEmpty)) {
      local = await _runByIdRaw(run.id);
    }
    final moved = local != null &&
        _trackWasReplaced(local, run, pending?.fields ?? const {});
    if (local != null) local = _underPulled(local, run, moved: moved);
    final outdated = local != null && _trackMayBeOutdated(local, run);
    final now = DateTime.now();
    if (pending != null && local != null) {
      _pendingEdits[run.id] = PendingRunEdit(
        fields: pending.fields,
        baseUpdatedAt: serverUpdatedAtOf(run),
      );
      return (
        merged: _withLastModified(
            _outdatedIf(
                outdated,
                _heldBackAs(
                    local,
                    applyRunEditFields(
                        local: local, server: run, fields: pending.fields))),
            now),
        windowedOut: windowedOut,
      );
    }
    if (local != null &&
        !moved &&
        !outdated &&
        pulledChangesOnlyClimb(local: local, pulled: run)) {
      return null;
    }
    final merged = (run.track.isEmpty && local != null && local.track.isNotEmpty)
        ? _outdatedIf(
            outdated, _heldBackAs(local, _withTrack(run, local.track)))
        : run;
    return (merged: _withLastModified(merged, now), windowedOut: windowedOut);
  }

  /// Whether the track [local] holds may be the one from before a crop on
  /// Strava. The crop rewrites the stored track and the run's figures
  /// (decisions § 3412), and a pulled row brings only the figures, so the copy
  /// here would go on holding what the runner took off (decisions § 3657). A
  /// figure in [edited] was changed here and does not say. Neither does a track
  /// that starts before its run: some files do, crop or not.
  static bool _trackWasReplaced(Run local, Run pulled, Set<String> edited) {
    if (pulled.source != RunSource.strava ||
        pulled.track.isNotEmpty ||
        local.track.isEmpty) {
      return false;
    }
    final recorded = pulled.metadata?[MetadataKeys.distanceRecordedM];
    bool same(num metres) =>
        (metres - local.distanceMetres).abs() <= kRunFiguresToleranceMetres;
    return local.startedAt.difference(pulled.startedAt).abs() >=
            const Duration(seconds: 1) ||
        !edited.contains(RunEditField.durationS) &&
            (local.duration - pulled.duration).abs() >
                const Duration(seconds: 1) ||
        !edited.contains(RunEditField.distanceM) &&
            !same(pulled.distanceMetres) &&
            !(recorded is num && same(recorded));
  }

  /// [local] as it goes under the row [pulled]. When the figures [moved] and
  /// the account names a map, that one is the run's and the track here goes; it
  /// is read again when the run is opened. When the account names none, the
  /// track here may be the only one there is, so it stays, marked
  /// [MetadataKeys.trackHeldBack] so that no upload or backup takes it, until
  /// the account has a map.
  static Run _underPulled(Run local, Run pulled, {required bool moved}) {
    if (local.track.isEmpty || pulled.track.isNotEmpty) return local;
    if (!moved && !_isHeldBack(local)) return local;
    final map = pulled.metadata?[MetadataKeys.trackUrl];
    return map is String && map.isNotEmpty
        ? _withTrack(local, const [])
        : _withMetadata(local, {MetadataKeys.trackHeldBack: true});
  }

  /// Whether the account may hold a longer track of [local] than this phone
  /// does. Another client completes a short map at the same address, and the
  /// pulled row says so only by its `updated_at`, which the server stamps once
  /// the new file is stored (decisions § 3764). That moves for other reasons
  /// too, so only a run whose track falls short of its figures
  /// ([trackFallsShort]) is marked, [MetadataKeys.trackOutdated], and the mark
  /// stays until the account's track has been read ([takeAccountTrack]).
  static bool _trackMayBeOutdated(Run local, Run pulled) {
    if (pulled.track.isNotEmpty ||
        pulled.source != RunSource.strava ||
        _isHeldBack(local)) {
      return false;
    }
    final map = pulled.metadata?[MetadataKeys.trackUrl];
    if (map is! String || map.isEmpty) return false;
    return trackIsOutdated(local) ||
        serverUpdatedAtOf(local) != serverUpdatedAtOf(pulled) &&
            trackFallsShort(local);
  }

  static Run _outdatedIf(bool outdated, Run run) =>
      outdated && run.track.isNotEmpty
          ? _withMetadata(run, {MetadataKeys.trackOutdated: true})
          : run;

  /// Put [track], the account's, in place of the one held for [seen], a run
  /// marked as maybe outdated, and answer the run as it now is. Null, with
  /// nothing changed, when that run is gone, has a track of its own to send or
  /// is no longer marked. A row pulled since [seen] keeps the mark: the file
  /// may have been read before that change.
  Future<Run?> takeAccountTrack(Run seen, List<Waypoint> track) =>
      _serialised(() async {
        final local = await _runByIdRaw(seen.id);
        if (track.length < 2 ||
            local == null ||
            !_syncedIds.contains(seen.id) ||
            _isHeldBack(local) ||
            !trackIsOutdated(local)) {
          return null;
        }
        final read = serverUpdatedAtOf(local) == serverUpdatedAtOf(seen);
        final taken = _withLastModified(
            _withMetadata(_withTrack(local, track), const {},
                without: read ? MetadataKeys.trackOutdated : null),
            DateTime.now());
        await _writeRunFiles(
            [taken],
            () => writeJsonAtomic(_files.of(taken.id), {
                  kLocalStoreVersionKey: kLocalStoreSchemaVersion,
                  'run': taken.toJson(),
                  'synced': true,
                  _ownerKey: ?_indexOwners[taken.id],
                }));
        final idx = _runs.indexWhere((r) => r.id == taken.id);
        if (idx >= 0) _runs[idx] = taken;
        _upsertSummary(taken, synced: true);
        await _persistIndex();
        notifyListeners();
        return taken;
      });

  static bool _isHeldBack(Run run) =>
      run.metadata?[MetadataKeys.trackHeldBack] == true;

  /// [run], which takes its track from [local], with [local]'s mark.
  static Run _heldBackAs(Run local, Run run) =>
      local.track.isNotEmpty && run.track.isNotEmpty && _isHeldBack(local)
          ? _withMetadata(run, {MetadataKeys.trackHeldBack: true})
          : run;

  static Run _withTrack(Run run, List<Waypoint> track) => Run(
        id: run.id,
        startedAt: run.startedAt,
        duration: run.duration,
        distanceMetres: run.distanceMetres,
        track: track,
        routeId: run.routeId,
        source: run.source,
        externalId: run.externalId,
        metadata: run.metadata,
        createdAt: run.createdAt,
      );

  /// Bulk variant of [saveFromRemote] used by the runs-screen pull-to-refresh
  /// path. Calling [saveFromRemote] in a loop fired N file writes plus N
  /// `notifyListeners()` calls, each rebuilding the runs screen — a fresh user
  /// pulling for the first time rebuilt the screen 200 times. This variant
  /// writes in batches of [kRemoteWriteBatch] with `Future.wait`, then
  /// notifies listeners once at the end.
  ///
  /// The pull can hand over every owned row (the first walk after sign-in or
  /// upgrade, decisions § 2118), so two things are bounded here that a
  /// 200-row delta never stressed. A copy outside the resident window is
  /// hydrated from disk to keep its track, and stays out of the window
  /// afterwards — making it resident would load every track in the history
  /// into memory. And only one batch of hydrated runs is held at a time.
  Future<void> saveManyFromRemote(Iterable<Run> runs) =>
      _serialisedPull(runs, () => _saveManyFromRemote(runs));

  /// Runs hydrated and written per batch by [saveManyFromRemote].
  static const int kRemoteWriteBatch = 50;

  Future<void> _saveManyFromRemote(Iterable<Run> runs) async {
    if (runs.isEmpty) return;
    final all = runs.toList();
    _forgetHeartRateRefusals([for (final r in all) r.id],
        reason: heartRateRunMissing);
    var wrote = false;
    for (var i = 0; i < all.length; i += kRemoteWriteBatch) {
      final end = i + kRemoteWriteBatch < all.length
          ? i + kRemoteWriteBatch
          : all.length;
      if (await _writeRemoteBatch(all.sublist(i, end))) wrote = true;
    }
    if (!wrote) return;
    _runs.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    await _persistIndex();
    notifyListeners();
    landed.fire();
    await _dropOtherCopies(all);
  }

  Future<bool> _writeRemoteBatch(List<Run> runs) async {
    final toWrite = <Run>[];
    final windowedOut = <String>{};
    var rebased = false;
    for (final run in runs) {
      final before = _pendingEdits[run.id];
      final result = await _mergeRemote(run);
      if (result == null) continue;
      if (!identical(before, _pendingEdits[run.id])) rebased = true;
      if (result.windowedOut) windowedOut.add(run.id);
      toWrite.add(result.merged);
    }
    if (rebased) await _persistPendingEdits();
    if (toWrite.isEmpty) return false;
    _unbury(toWrite.map((r) => r.id));
    await _writeRunFiles(
        toWrite,
        () => Future.wait(toWrite.map((merged) {
              final file = _files.of(merged.id);
              final data = {
                kLocalStoreVersionKey: kLocalStoreSchemaVersion,
                'run': merged.toJson(),
                'synced': true,
                _ownerKey: ?_indexOwners[merged.id],
              };
              return writeJsonAtomic(file, data);
            })));
    for (final merged in toWrite) {
      if (!windowedOut.contains(merged.id)) {
        _runs.removeWhere((r) => r.id == merged.id);
        _runs.insert(0, merged);
      }
      _syncedIds.add(merged.id);
      _upsertSummary(merged, synced: true);
    }
    return true;
  }

  /// Whether a run with this id already exists locally.
  bool contains(String runId) => _runs.any((r) => r.id == runId);

  /// Replace an existing run with updated data (same id, new metadata).
  ///
  /// A run the server already holds stays synced and records a
  /// [PendingRunEdit] — the fields this edit changed, on top of any still
  /// pending, and the server `updated_at` of the copy it was made on — which
  /// `pushPendingRunEdits` sends as a compare-and-swap of those columns
  /// alone (decisions § 2147). A run the server has not confirmed is marked
  /// unsynced, and its next push upserts the whole row as before.
  ///
  /// An id [adoptImports] has since changed is followed. False when nothing was
  /// written, because the run is no longer on this phone.
  Future<bool> update(Run updated) => _serialised(() => _update(updated));

  /// Apply [change] to the run as the store has it when the write's turn comes,
  /// and answer with what was stored. A page holds the run from when it opened,
  /// so [update] with that copy puts back whatever a sync has changed since
  /// (decisions § 3697). [shown] is used only for a stored copy that cannot be
  /// read. Null, and nothing written, when the store no longer holds the run.
  Future<Run?> edit(Run shown, Run Function(Run stored) change) =>
      _serialised(() async {
        if (!_hasRunFile(shown.id)) await _catchUpMoved();
        final id = currentRunId(shown.id);
        if (!await _update(change(await _runByIdRaw(id) ?? shown))) return null;
        return _runByIdRaw(id);
      });

  /// Point [owner]'s runs, and those nobody has signed in for yet, at [to]
  /// where they name the route [from], which now has that id. One the server
  /// holds gets the link as a pending edit. Asking twice changes nothing.
  Future<void> followMovedRoute(String from, String to, String owner) =>
      _serialised(() async {
        final ids = [
          for (final s in _summaries)
            if (s.routeId == from &&
                (_untagged(s) || s.createdByUserId == owner))
              s.id,
        ];
        for (final id in ids) {
          final run = await _runByIdRaw(id);
          if (run == null || run.routeId != from) continue;
          await _update(_withRoute(run, to), byRunner: false);
        }
      });

  Future<bool> _update(Run updated, {bool byRunner = true}) async {
    updated = _withCurrentRoute(updated);
    if (!_hasRunFile(updated.id)) {
      await _catchUpMoved();
      final id = currentRunId(updated.id);
      if (id == updated.id || !_hasRunFile(id)) return false;
      final now = await _runByIdRaw(id);
      if (now == null) return false;
      updated = _withMetadata(_withId(updated, id), {
        for (final key in const [
          MetadataKeys.exportedRunId,
          MetadataKeys.createdByUserId,
        ])
          key: ?now.metadata?[key],
      });
    }
    final file = _files.of(updated.id);

    final previous = await _runByIdRaw(updated.id);
    if (previous != null) updated = _heldBackAs(previous, updated);
    // A copy that cannot be read cannot say what changed, so it takes the
    // whole-row path, which needs no diff.
    final asFieldEdit = previous != null && _syncedIds.contains(updated.id);
    final stamped = _withLastModified(updated, DateTime.now());
    final stored = asFieldEdit
        ? _withServerUpdatedAt(stamped, serverUpdatedAtOf(previous))
        : byRunner && runIsImport(stamped)
            ? _withEditedHere(stamped)
            : stamped;
    if (asFieldEdit) {
      final pending = _pendingEdits[updated.id];
      final fields = {
        ...?pending?.fields,
        ...changedRunFields(previous, stored),
      };
      if (fields.isNotEmpty) {
        _pendingEdits[updated.id] = PendingRunEdit(
          fields: fields,
          baseUpdatedAt: pending != null
              ? pending.baseUpdatedAt
              : serverUpdatedAtOf(previous),
        );
        _clearedPendingEdits.remove(updated.id);
      }
    }
    // Build the envelope fresh rather than decoding the existing file: every
    // field below is overwritten, so nothing from the old map survives. Reading
    // it back added no data and made a malformed on-disk file (partial write,
    // tampering, restore-from-backup) throw an uncaught decode error — unlike
    // every sibling read path here, which recovers. Mirrors save()/saveFromRemote.
    final data = {
      kLocalStoreVersionKey: kLocalStoreSchemaVersion,
      'run': stored.toJson(),
      'synced': asFieldEdit,
      _ownerKey: ?_indexOwners[stored.id],
    };
    await _writeRunFiles([stored], () => writeJsonAtomic(file, data));

    final idx = _runs.indexWhere((r) => r.id == stored.id);
    if (idx >= 0) {
      _runs[idx] = stored;
    } else {
      // Residency invariant (§135): every unsynced run must be resident,
      // because `unsyncedRuns` — and so the whole drain — reads `_runs`, never
      // the track-less summaries. An edit to a windowed-out run would
      // otherwise be invisible to sync for the rest of the session.
      _runs.add(stored);
      _runs.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    }
    // An edit cannot answer whether a run deleted elsewhere comes back; only
    // [keepDeletedElsewhere] can.
    final wasBlocked =
        _blocked[stored.id] != RunPushBlockReason.deletedElsewhere &&
            _clearBlockedInMemory([stored.id]);
    _forgetHeartRateRefusals([stored.id]);
    if (_clearQueuedInMemory([stored.id])) await _persistImportQueue();
    _upsertSummary(stored, synced: asFieldEdit);
    if (asFieldEdit) {
      await _persistPendingEdits();
    } else {
      _syncedIds.remove(stored.id);
      // `synced_ids.json` is authoritative on cold load and OVERRIDES the
      // index's flag, so the un-sync has to be durable here: otherwise the next
      // launch silently re-marks the run synced and the edit can never leave
      // the phone.
      await _persistSyncedIds();
    }
    // Same durability argument for the park: a run whose track the user just
    // dropped must not still be parked on the next launch.
    if (wasBlocked) await _persistBlockedRuns();
    await _persistIndex();
    notifyListeners();
    return true;
  }

  /// Stamp this device's write clock. It orders only the summary index
  /// between this device's own two isolates ([_persistIndex]); it decides no
  /// merge with the server and is never sent ([kRunClientOnlyMetadataKeys]).
  /// Marks an import the runner changed before it reached the account, so its
  /// copy never gives way unasked ([yieldToStored]). Never sent.
  static Run _withEditedHere(Run run) =>
      _withMetadata(run, {MetadataKeys.editedHere: true});

  static Run _withMetadata(Run run, Map<String, dynamic> more,
          {String? without}) =>
      Run(
        id: run.id,
        startedAt: run.startedAt,
        duration: run.duration,
        distanceMetres: run.distanceMetres,
        track: run.track,
        routeId: run.routeId,
        source: run.source,
        externalId: run.externalId,
        metadata: {...?run.metadata, ...more}..remove(without),
        createdAt: run.createdAt,
      );

  static Run _withLastModified(Run run, DateTime ts) {
    final metadata = Map<String, dynamic>.from(run.metadata ?? {});
    metadata[MetadataKeys.lastModifiedAt] = ts.toUtc().toIso8601String();
    return Run(
      id: run.id,
      startedAt: run.startedAt,
      duration: run.duration,
      distanceMetres: run.distanceMetres,
      track: run.track,
      routeId: run.routeId,
      source: run.source,
      externalId: run.externalId,
      metadata: metadata,
      createdAt: run.createdAt,
    );
  }

  /// [run] naming the route it followed by the id that route has now. A run
  /// recorded on a file import saved before `legacy_route_id.dart` names the
  /// import's clock time, which the server refuses. Every read maps it, so no
  /// run file is rewritten.
  static Run _withCanonicalRoute(Run run) {
    final routeId = run.routeId;
    if (routeId == null || !isLegacyRouteId(routeId)) return run;
    return _withRoute(run, canonicalRouteId(routeId));
  }

  Run _withCurrentRoute(Run given) {
    final run = _withCanonicalRoute(given);
    final routeId = run.routeId;
    if (routeId == null) return run;
    final now = currentRouteIdProvider?.call(routeId) ?? routeId;
    return now == routeId ? run : _withRoute(run, now);
  }

  static Run _withRoute(Run run, String routeId) => Run(
        id: run.id,
        startedAt: run.startedAt,
        duration: run.duration,
        distanceMetres: run.distanceMetres,
        track: run.track,
        routeId: routeId,
        source: run.source,
        externalId: run.externalId,
        metadata: run.metadata,
        createdAt: run.createdAt,
      );

  /// [run] carrying its climb under the key the list, the week and the recap
  /// read, the key a pulled run carries it on (`ApiClient._runFromRow`). A run
  /// that already states one, or whose track has no altitude, is unchanged.
  static Run _withClimb(Run run) {
    if (run.metadata?[MetadataKeys.elevationM] != null) return run;
    final climb = storableRunClimbMetres(run.track, run.source);
    if (climb == null) return run;
    return Run(
      id: run.id,
      startedAt: run.startedAt,
      duration: run.duration,
      distanceMetres: run.distanceMetres,
      track: run.track,
      routeId: run.routeId,
      source: run.source,
      externalId: run.externalId,
      metadata: {...?run.metadata, MetadataKeys.elevationM: climb},
      createdAt: run.createdAt,
    );
  }

  static DateTime _lastModifiedOf(Run run) {
    // The strict parser: `DateTime.tryParse` reads `2026-06-32` as the 2nd of
    // July, and a stamp in the future would win every index merge after it
    // (decisions § 1377). A stamp of the wrong type reads as absent.
    final parsed =
        parseIsoStrictValue(run.metadata?[MetadataKeys.lastModifiedAt]);
    if (parsed != null) return parsed;
    // A copy written before this device stamped one: its start instant is
    // stable and the same in both isolates, so neither side wins on it alone.
    return run.startedAt;
  }

  static Run _withServerUpdatedAt(Run run, String? serverUpdatedAt) {
    final metadata = Map<String, dynamic>.from(run.metadata ?? {});
    if (serverUpdatedAt == null) {
      metadata.remove(MetadataKeys.serverUpdatedAt);
    } else {
      metadata[MetadataKeys.serverUpdatedAt] = serverUpdatedAt;
    }
    return Run(
      id: run.id,
      startedAt: run.startedAt,
      duration: run.duration,
      distanceMetres: run.distanceMetres,
      track: run.track,
      routeId: run.routeId,
      source: run.source,
      externalId: run.externalId,
      metadata: metadata.isEmpty ? null : metadata,
      createdAt: run.createdAt,
    );
  }

  /// The edit to [runId] still waiting to reach the server, if any.
  PendingRunEdit? pendingEdit(String runId) => _pendingEdits[runId];

  /// Ids of every run with a pending field edit.
  List<String> get pendingEditIds => List.unmodifiable(_pendingEdits.keys);

  /// Adopt the row a compare-and-swap push of [sent] returned. When [sent] is
  /// still the pending edit, the edit has landed: it is cleared and the
  /// server row replaces the local copy. When the runner edited again while it
  /// was in flight, the newer edit stays pending on top of the returned row,
  /// re-based onto its `updated_at`.
  ///
  /// [held] are fields of [sent] the push left out. They stay pending.
  Future<void> adoptPushedEdit(Run landed, PendingRunEdit sent,
          {Set<String> held = const {}}) =>
      _serialised(() => _adoptServerRow(landed, landed: sent, held: held));

  /// Queue [runId]'s route link to be sent on its own, for a run that landed
  /// without it because its route had not been pushed yet. The row is already
  /// on the server, so the edit carries no base and reads the row first.
  Future<void> queueRouteLink(String runId) =>
      _serialised(() => _queueRouteLink(runId));

  Future<void> _queueRouteLink(String runId) async {
    final run = await _runByIdRaw(runId);
    if (run == null || run.routeId == null) return;
    final pending = _pendingEdits[runId];
    _pendingEdits[runId] = PendingRunEdit(
      fields: {...?pending?.fields, RunEditField.routeId},
      baseUpdatedAt: pending?.baseUpdatedAt,
    );
    _clearedPendingEdits.remove(runId);
    await _persistPendingEdits();
    notifyListeners();
  }

  /// Take the route link out of [runId]'s pending edit: the route it names is
  /// gone for good, and the rest of the edit must not wait on it.
  Future<void> dropPendingRouteLink(String runId) =>
      _serialised(() => _dropPendingRouteLink(runId));

  Future<void> _dropPendingRouteLink(String runId) async {
    final pending = _pendingEdits[runId];
    if (pending == null) return;
    final fields = {...pending.fields}..remove(RunEditField.routeId);
    if (fields.isEmpty) {
      _pendingEdits.remove(runId);
    } else {
      _pendingEdits[runId] =
          PendingRunEdit(fields: fields, baseUpdatedAt: pending.baseUpdatedAt);
    }
    // Marked cleared either way: the write merges fields with the sidecar's,
    // which still names the link.
    _clearedPendingEdits.add(runId);
    await _persistPendingEdits();
    notifyListeners();
  }

  /// Re-base the pending edit to [server]'s run onto [server], a fresh read
  /// of the row after a compare-and-swap found it moved.
  Future<void> rebasePendingEdit(Run server) =>
      _serialised(() => _adoptServerRow(server));

  Future<void> _adoptServerRow(Run server,
      {PendingRunEdit? landed, Set<String> held = const {}}) async {
    final id = server.id;
    _forgetHeartRateRefusals([id], reason: heartRateRunMissing);
    final current = _pendingEdits[id];
    if (landed != null && identical(current, landed)) {
      if (held.isEmpty) {
        _pendingEdits.remove(id);
      } else {
        _pendingEdits[id] = PendingRunEdit(
            fields: held, baseUpdatedAt: serverUpdatedAtOf(server));
      }
      _clearedPendingEdits.add(id);
    }
    var local = await _runByIdRaw(id);
    if (local == null) {
      if (_clearPendingEditsInMemory([id])) await _persistPendingEdits();
      return;
    }
    local = _underPulled(local, server,
        moved: _trackWasReplaced(
            local, server, {...?current?.fields, ...?landed?.fields}));
    final outdated = _trackMayBeOutdated(local, server);
    final pending = _pendingEdits[id];
    final Run adopted;
    if (pending != null) {
      _pendingEdits[id] = PendingRunEdit(
        fields: pending.fields,
        baseUpdatedAt: serverUpdatedAtOf(server),
      );
      adopted = _heldBackAs(
          local,
          applyRunEditFields(
              local: local, server: server, fields: pending.fields));
    } else {
      adopted = server.track.isEmpty && local.track.isNotEmpty
          ? _heldBackAs(local, _withTrack(server, local.track))
          : server;
    }
    final merged =
        _withLastModified(_outdatedIf(outdated, adopted), DateTime.now());
    await _writeRunFiles(
        [merged],
        () => writeJsonAtomic(_files.of(id), {
              kLocalStoreVersionKey: kLocalStoreSchemaVersion,
              'run': merged.toJson(),
              'synced': true,
              _ownerKey: ?_indexOwners[id],
            }));
    final idx = _runs.indexWhere((r) => r.id == id);
    if (idx >= 0) _runs[idx] = merged;
    _syncedIds.add(id);
    _upsertSummary(merged, synced: true);
    await _persistPendingEdits();
    await _persistIndex();
    notifyListeners();
  }

  /// Ids this process has cleared since its last successful sidecar write,
  /// for the same cross-process reason as [_clearedBlocked].
  final Set<String> _clearedPendingEdits = <String>{};

  bool _clearPendingEditsInMemory(Iterable<String> runIds) {
    var changed = false;
    for (final id in runIds) {
      if (_pendingEdits.remove(id) == null) continue;
      _clearedPendingEdits.add(id);
      changed = true;
    }
    return changed;
  }

  Future<void> _persistPendingEdits() async {
    final liveIds = _summaries.map((s) => s.id).toSet();
    _pendingEdits.removeWhere((id, _) => !liveIds.contains(id));
    await _serialised(() async {
      // Merge, never replace, as [_persistBlockedRuns] does: the WorkManager
      // isolate keeps its own store over this directory and loaded its copy of
      // this file before any edit made since, so a whole-file write from it
      // would drop that edit. Fields are unioned for the same reason. An edit
      // pushed twice because one process had not heard the other clear it is
      // harmless: the second compare-and-swap loses, re-reads the row and
      // lands the same values.
      final disk = await _readPendingEdits() ?? const <String, PendingRunEdit>{};
      final merged = <String, PendingRunEdit>{
        for (final e in disk.entries)
          if (!_clearedPendingEdits.contains(e.key) &&
              _hasRunFile(e.key))
            e.key: e.value,
      };
      _pendingEdits.forEach((id, edit) {
        final other = merged[id];
        merged[id] = other == null
            ? edit
            : PendingRunEdit(
                fields: {...other.fields, ...edit.fields},
                baseUpdatedAt: edit.baseUpdatedAt,
              );
      });
      try {
        if (merged.isEmpty) {
          if (_pendingEditsFile.existsSync()) await _pendingEditsFile.delete();
          _clearedPendingEdits.clear();
          return;
        }
        await writeJsonAtomic(_pendingEditsFile, {
          kLocalStoreVersionKey: kLocalStoreSchemaVersion,
          'edits': {for (final e in merged.entries) e.key: e.value.toJson()},
        });
        _clearedPendingEdits.clear();
      } catch (e) {
        debugPrint('Failed to persist pending_edits sidecar: $e');
      }
    });
  }

  Future<Map<String, PendingRunEdit>?> _readPendingEdits() async {
    final file = _pendingEditsFile;
    if (!file.existsSync()) return null;
    try {
      final data = jsonDecode(await file.readAsString());
      final raw = data is Map ? data['edits'] : null;
      if (raw is! Map) {
        debugPrint('pending_edits sidecar has an unexpected shape');
        return null;
      }
      return {
        for (final entry in raw.entries)
          if (entry.key is String && PendingRunEdit.fromJson(entry.value) != null)
            entry.key as String: PendingRunEdit.fromJson(entry.value)!,
      };
    } catch (e) {
      debugPrint('Failed to read pending_edits sidecar: $e');
      return null;
    }
  }

  /// Delete a run from local storage.
  Future<void> delete(String runId) => _serialised(() => _delete(runId));

  Future<void> _delete(String runId) async {
    await _files.existing(runId)?.delete();
    _deleteImportedHeartRate([runId]);
    _runs.removeWhere((r) => r.id == runId);
    _summaries.removeWhere((s) => s.id == runId);
    _indexOwners.remove(runId);
    _syncedIds.remove(runId);
    if (_clearBlockedInMemory([runId])) await _persistBlockedRuns();
    if (_clearQueuedInMemory([runId])) await _persistImportQueue();
    if (_clearPendingEditsInMemory([runId])) await _persistPendingEdits();
    await _persistIndex();
    notifyListeners();
  }

  /// Delete a batch of runs in one shot. Removes each run's file from disk,
  /// updates the in-memory list, and notifies listeners exactly **once** at
  /// the end — so a bulk delete of N runs doesn't trigger N UI rebuilds.
  ///
  /// A run whose file could not be removed is put down as deleted
  /// ([RunDeleteLog.bury]) before it is forgotten. The next cold start would
  /// otherwise read the file back as a run never sent, and upload it.
  Future<void> deleteMany(Iterable<String> runIds) =>
      _serialised(() => _deleteMany(runIds));

  /// How a bulk delete removes one run file.
  @visibleForTesting
  Future<void> Function(File file) removeRunFile = (file) => file.delete();

  Future<void> _deleteMany(Iterable<String> runIds) async {
    final ids = runIds.toSet();
    if (ids.isEmpty) return;
    for (final id in [...ids]) {
      final file = _files.existing(id);
      if (file == null) continue;
      try {
        await removeRunFile(file);
      } catch (e) {
        debugPrint('Failed to delete run $id: $e');
        _deleteLog.bury(id);
      }
    }
    _deleteImportedHeartRate(ids);
    _runs.removeWhere((r) => ids.contains(r.id));
    _summaries.removeWhere((s) => ids.contains(s.id));
    ids.forEach(_indexOwners.remove);
    _syncedIds.removeAll(ids);
    if (_clearBlockedInMemory(ids)) await _persistBlockedRuns();
    if (_clearQueuedInMemory(ids)) await _persistImportQueue();
    if (_clearPendingEditsInMemory(ids)) await _persistPendingEdits();
    await _persistIndex();
    _deletes = _deleteLog.read();
    notifyListeners();
  }

  /// Put [userId]'s owner tag on the untagged runs among [ids], which the
  /// server has just said the account owns: runs pulled by a build that did not
  /// tag them, or whose index was rebuilt from files that carry no tag. Once
  /// the account is deleted nothing is left to say whose they were.
  ///
  /// In the index only: the run files are not rewritten.
  Future<void> claimOwned(String userId, Set<String> ids) =>
      _serialised(() async {
        var changed = false;
        for (var i = 0; i < _summaries.length; i++) {
          final s = _summaries[i];
          if (!ids.contains(s.id) || !_untagged(s)) continue;
          _summaries[i] = s.withOwner(userId);
          _indexOwners[s.id] = userId;
          changed = true;
        }
        if (changed) await _persistIndex();
      });

  static bool _untagged(RunSummary s) => (s.createdByUserId ?? '').isEmpty;

  /// Remove everything here that belongs to [userId], whose account the server
  /// has confirmed deleted: tagged runs, untagged ones in [alsoOwned] or that
  /// the account asked to delete, their sidecar entries, waiting heart rate
  /// and queued deletes. Any other untagged run stays: it was recorded signed
  /// out and never reached the account.
  ///
  /// Each run is put down as deleted first, so a kill part way is finished by
  /// the next [init], and the background task's own store, which may still
  /// hold the run, does not upload it. False when a file could not be removed.
  Future<bool> eraseOwner(String userId, {Set<String> alsoOwned = const {}}) =>
      _serialised(() async {
        if (userId.isEmpty) return true;
        _erasedOwners.add(userId);
        final log = _deleteLog;
        final asked = {
          for (final d in log.read().values)
            if (d.owner == userId) d.id,
        };
        final ids = {
          for (final s in _summaries)
            if (s.createdByUserId == userId ||
                (_untagged(s) &&
                    (alsoOwned.contains(s.id) || asked.contains(s.id))))
              s.id,
        };
        try {
          log.buryAll(ids);
        } catch (e) {
          debugPrint('Account erasure: runs not put down as deleted: $e');
        }
        await _deleteMany(ids);
        _readMoved();
        if (_moved.values.any(ids.contains)) {
          _moved.removeWhere((_, id) => ids.contains(id));
          final left = _moved;
          _moved = {};
          if (_movedFile.existsSync()) _movedFile.deleteSync();
          if (left.isNotEmpty) await _writeMoved(left);
        }
        for (final d in log.read().values) {
          if (d.owner == userId) log.forget(d.id);
        }
        _readDeletes();
        notifyListeners();
        var noticesGone = true;
        try {
          _notices.removeOwner(userId);
        } catch (e) {
          debugPrint('Account erasure: run notices not removed: $e');
          noticesGone = false;
        }
        final heartRateGone = await _eraseHeartRateOf(userId);
        final checkpointGone = await eraseCheckpointOf(userId);
        return heartRateGone &&
            checkpointGone &&
            noticesGone &&
            !_deletes.values.any(
                (d) => d.state == RunDeleteState.done && _hasRunFile(d.id));
      });

  /// Drop the checkpoint of a recording started under [userId], whose account
  /// has been deleted, and leave word of it ([erasedRecordingLeft]). Another
  /// account's stays, and so does one that names nobody unless [orNobodys].
  /// False when it could not be read or removed.
  Future<bool> eraseCheckpointOf(String userId,
      {bool orNobodys = false}) async {
    var complete = true;
    try {
      for (final aside in setAsideRecordings) {
        try {
          final startedBy = checkpointOwner(aside);
          if (startedBy == null ? orNobodys : startedBy == userId) {
            aside.deleteSync();
          }
        } catch (e) {
          debugPrint('Account erasure: run set aside not removed: $e');
          complete = false;
        }
      }
    } catch (e) {
      debugPrint('Account erasure: runs set aside not listed: $e');
      complete = false;
    }
    try {
      // An append past its guard still writes the owner.
      await _inFlightSave;
      final file = _inProgressFile;
      if (!file.existsSync()) return complete;
      // Not [loadInProgress]: it moves the cursor a live recording appends by.
      final data = await compute(_readInProgress, file.path);
      final header = data?['header'];
      final metadata = header is Map ? header['metadata'] : null;
      final owner =
          metadata is Map ? metadata[MetadataKeys.createdByUserId] : null;
      final nobodys = owner == null || owner == '';
      if (nobodys ? !orNobodys : owner != userId) return complete;
      await clearInProgress();
      if (!nobodys) _noteErasedRecording();
      return complete && !file.existsSync();
    } catch (e) {
      debugPrint('Account erasure: checkpoint not removed: $e');
      return false;
    }
  }

  /// Drop [userId]'s folder of handed-over series, and any series whose run
  /// is no longer on the phone. False when something could not be removed.
  Future<bool> _eraseHeartRateOf(String userId) async {
    try {
      final handedOver = Directory('${_importedHeartRateDir.path}/$userId');
      if (handedOver.existsSync()) handedOver.deleteSync(recursive: true);
      final queued = await _readImportQueue();
      final orphans = {
        for (final id in _importedHeartRateIds())
          if (!queued.contains(id) && !_hasRunFile(id)) id,
      };
      for (final id in orphans) {
        _importedHeartRateFile(id).deleteSync();
      }
      _forgetHeartRateRefusals(const []);
      return true;
    } catch (e) {
      debugPrint('Account erasure: heart rate not removed: $e');
      return false;
    }
  }

  /// Those of [ids] this phone holds a copy of that a delete made elsewhere
  /// may touch: known, this account's, confirmed uploaded, and not being
  /// recorded. A run the server has never confirmed is not among them.
  Set<String> deletableElsewhere(Iterable<String> ids) {
    final wanted = ids.toSet();
    return {
      for (final s in _summaries)
        if (wanted.contains(s.id) &&
            _summaryVisible(s) &&
            _syncedIds.contains(s.id) &&
            !_importQueue.contains(s.id) &&
            !_blocked.containsKey(s.id) &&
            s.id != _inProgressRunId)
          s.id,
    };
  }

  /// Apply [ids], runs the server says were deleted from the account: remove
  /// the phone's copies, and park the ones with an edit not sent yet
  /// ([parkDeletedElsewhere]), unless the runner asked this phone to delete the
  /// run too, which answers the question already. [deletableElsewhere] is asked
  /// again here, on the store's own chain, so an edit or a new recording made
  /// while the ids were being read still counts.
  Future<({Set<String> dropped, Set<String> parked})> applyDeletedElsewhere(
          Iterable<String> ids) =>
      _serialised(() => _applyDeletedElsewhere(ids));

  Future<({Set<String> dropped, Set<String> parked})> _applyDeletedElsewhere(
      Iterable<String> ids) async {
    final deletable = deletableElsewhere(ids);
    if (deletable.isEmpty) return (dropped: <String>{}, parked: <String>{});
    // The WorkManager isolate keeps its own store over this directory, so an
    // edit it queued is in the sidecar and not in this memory.
    final onDisk = await _readPendingEdits() ?? const <String, PendingRunEdit>{};
    _deletes = _deleteLog.read();
    final queued = {
      for (final id in deletable)
        if (_deletes[id] case final d?
            when d.wanted && _ownerTagVisible(d.owner))
          id,
    };
    final parked = {
      for (final id in deletable)
        if (!queued.contains(id) &&
            (_pendingEdits.containsKey(id) ||
                (onDisk.containsKey(id) && !_clearedPendingEdits.contains(id))))
          id,
    };
    for (final id in parked) {
      await _parkDeletedElsewhere(id);
    }
    final settled =
        _deleteLog.settle(queued, currentUserIdProvider?.call());
    // Already gone from the server, so a delete queued here is done. One that
    // cannot be settled is being kept, at this moment.
    final dropped = {
      for (final id in deletable.difference(parked))
        if (!queued.contains(id) || settled.contains(id)) id,
    };
    await _deleteMany(dropped);
    // The delete took any plan tick the run had, so the plan's readers (Today,
    // the widget, both watches) read again as they do for a run that landed.
    if (dropped.isNotEmpty) landed.fire();
    return (dropped: dropped, parked: parked);
  }

  /// Hold [runId], deleted from the account while it had an edit here that was
  /// never sent. It becomes a run only this phone has, with the edit in it,
  /// and is not pushed: that would bring a deleted run back unasked. The
  /// runner answers with [keepDeletedElsewhere] or a delete.
  Future<void> parkDeletedElsewhere(String runId) =>
      _serialised(() => _parkDeletedElsewhere(runId));

  Future<void> _parkDeletedElsewhere(String runId) async {
    final run = await _runByIdRaw(runId);
    if (run == null) {
      // The index names it but its file cannot be read: leave everything.
      return;
    }
    // Parked before it is unsynced: a crash between the two leaves a parked
    // run, never an unsynced one the next cycle would push.
    await _markBlocked({runId: RunPushBlockReason.deletedElsewhere});
    await _writeRunFiles(
        [run],
        () => writeJsonAtomic(_files.of(runId), {
              kLocalStoreVersionKey: kLocalStoreSchemaVersion,
              'run': run.toJson(),
              'synced': false,
              _ownerKey: ?_indexOwners[runId],
            }));
    _syncedIds.remove(runId);
    _upsertSummary(run, synced: false);
    await _persistSyncedIds();
    _pendingEdits.remove(runId);
    _clearedPendingEdits.add(runId);
    await _persistPendingEdits();
    await _persistIndex();
    notifyListeners();
  }

  /// The runner's answer to a run parked by [parkDeletedElsewhere]: put it
  /// back in the queue, so the next push saves it to the account again. A
  /// delete queued on this phone before is withdrawn; it would otherwise take
  /// the only copy. [withTrack] is the trace when the phone did not hold it.
  /// [filesGone] are the metadata keys naming files the server deleted too,
  /// which the run must not go back up with. Returns the run as stored, or null
  /// when it is not one of these.
  Future<Run?> keepDeletedElsewhere(String runId,
          {List<Waypoint>? withTrack, Set<String> filesGone = const {}}) =>
      _serialised(() => _keepDeletedElsewhere(runId, withTrack, filesGone));

  /// The runner tapped Keep on a parked run. Written down at the tap, so a
  /// delete already on its way, from here or from the background task, does not
  /// take the run while its files are read for [keepDeletedElsewhere]. False
  /// when the run is deleted already.
  bool chooseKeep(String runId) {
    if (_blocked[runId] != RunPushBlockReason.deletedElsewhere) return false;
    final kept = _deleteLog.keep(runId);
    _readDeletes();
    notifyListeners();
    return kept;
  }

  Future<Run?> _keepDeletedElsewhere(
      String runId, List<Waypoint>? withTrack, Set<String> filesGone) async {
    if (_blocked[runId] != RunPushBlockReason.deletedElsewhere) return null;
    final existing = await _runByIdRaw(runId);
    if (existing == null) return null;
    final metadata = Map<String, dynamic>.from(existing.metadata ?? const {})
      ..remove(MetadataKeys.serverUpdatedAt)
      ..removeWhere((key, _) => filesGone.contains(key));
    final kept = Run(
      id: existing.id,
      startedAt: existing.startedAt,
      duration: existing.duration,
      distanceMetres: existing.distanceMetres,
      track: existing.track.isEmpty
          ? withTrack ?? const []
          : existing.track,
      routeId: existing.routeId,
      source: existing.source,
      externalId: existing.externalId,
      metadata: metadata.isEmpty ? null : metadata,
      createdAt: existing.createdAt,
    );
    // While the run is still parked: stopped here, nothing pushes or deletes it.
    if (!chooseKeep(runId)) return null;
    await _update(kept);
    await _clearBlocked([runId]);
    return kept;
  }

  /// Persist the current state of an in-progress recording. Called
  /// periodically during a run so a crash or force-kill doesn't lose
  /// everything.
  ///
  /// Append-only NDJSON format (one record per line). First record
  /// after a clear writes a snapshot of the full run; subsequent
  /// records write only NEW waypoints since the last save plus an
  /// updated header. The loader concatenates waypoints in order and
  /// uses the LAST valid header. A corrupt trailing line (mid-write
  /// crash) is skipped — earlier lines still reconstruct a valid
  /// partial run. Persona-hunt Round 3 finding Ultra #2.
  ///
  /// Writes nothing of a recording whose account has been deleted, only that
  /// there was one ([erasedRecordingLeft]).
  Future<void> saveInProgress(Run run) async {
    // The driver is a fire-and-forget Timer.periodic, so a tick whose isolate
    // spawn outlasts the interval would otherwise overlap the next one: both
    // read the same cursor, both append the same waypoints, and a recovered
    // run's polyline doubles back on itself. Skip rather than queue — the
    // cursor has not advanced, so the skipped waypoints go out with the next
    // tick and nothing is lost.
    if (_inFlightSave != null) return;
    final completer = Completer<void>();
    _inFlightSave = completer.future;
    try {
      if (isErased(recordingOwner(run))) {
        _noteErasedRecording();
        return;
      }
      _checkpointDropped = false;
      final path = _inProgressFile.path;
      // Reset the cursor if the active run id changed OR the file is
      // gone (post-clearInProgress). A fresh write starts with the
      // full track + header.
      final isFreshRun = _inProgressRunId != run.id || !File(path).existsSync();
      if (isFreshRun) {
        _inProgressRunId = run.id;
        _inProgressWaypointsWritten = 0;
      }
      final newSlice = run.track.length > _inProgressWaypointsWritten
          ? run.track.sublist(_inProgressWaypointsWritten)
          : const <Waypoint>[];

      // Build the header from Run.toJson() with track stripped — the
      // loader passes this back to Run.fromJson verbatim plus the
      // reconstructed track, so it must use the exact same wire shape.
      final header = Map<String, dynamic>.from(run.toJson())..remove('track');
      final record = {
        'h': header,
        // The cursor still advances by the caller's full slice length, so
        // dropping an unencodable point here cannot desync the next append —
        // the file simply holds fewer points than the live track does.
        'w': [for (final wp in finiteWaypoints(newSlice)) wp.toJson()],
        't': DateTime.now().toIso8601String(),
        if (isFreshRun) 'snap': true,
      };
      await compute(_appendInProgressLine, {'path': path, 'data': record});
      // Only advance past what this write actually appended. `run.track` is
      // the caller's snapshot, so a longer live track is picked up next tick.
      _inProgressWaypointsWritten = run.track.length;
    } finally {
      _inFlightSave = null;
      completer.complete();
    }
  }

  /// Store the line [runId] is following beside the run in progress, so a
  /// run picked up after the process died still has it. The route library
  /// holds only the runner's own and saved routes; a shared route or a park
  /// course is in neither, and without this the resumed run had no route and
  /// then lost its link to it (issue #1636 § 8). Written once per run, apart
  /// from the checkpoint that is rewritten every few seconds. Atomic: a
  /// half-written file must never stand in for a route.
  Future<void> saveInProgressRoute(String runId, Route route) async {
    await writeJsonAtomic(
      _inProgressRouteFile,
      {'run_id': runId, 'route': route.toJson()},
    );
  }

  /// The line [runId] was following when it was last checkpointed, or null
  /// when none was stored for it or the file cannot be read.
  Future<Route?> loadInProgressRoute(String runId) async {
    final file = _inProgressRouteFile;
    if (!file.existsSync()) return null;
    try {
      final data = jsonDecode(await file.readAsString());
      if (data is! Map<String, dynamic> || data['run_id'] != runId) return null;
      final route = data['route'];
      if (route is! Map<String, dynamic>) return null;
      return Route.fromJson(route);
    } catch (e) {
      debugPrint('Failed to load the in-progress route: $e');
      return null;
    }
  }

  /// Load an in-progress run left over from a previous session, if any.
  /// Returns null when there's nothing to recover.
  ///
  /// The read + JSON decode runs in a background isolate via [compute].
  /// For an ultra-length session (a 6 h+ run accumulates 20 k+ waypoints,
  /// which serialises to ~1.5+ MB of JSON) the decode alone was a 300-
  /// 500 ms UI stall on startup — long enough to push first-frame past
  /// the typical app-launch budget. Moving it off-isolate keeps the
  /// recovery transparent to the user. The final `Run.fromJson` call
  /// stays on the calling isolate because the Run object needs to
  /// cross back over anyway.
  Future<Run?> loadInProgress() async {
    final file = _inProgressFile;
    if (!file.existsSync()) return null;
    var read = false;
    try {
      final data = await compute(_readInProgress, file.path);
      read = true;
      if (data == null) {
        // File existed but had no parseable record (truly corrupt
        // or empty). Delete so the next session doesn't keep
        // tripping over it — same contract the legacy single-blob
        // shape carried.
        try {
          await file.delete();
        } catch (_) {/* swallow */}
        return null;
      }
      // Restore the cursor so a save AFTER recovery writes
      // incrementally onto the existing file.
      _inProgressRunId = data['id'] as String?;
      final wps = data['waypoints'] as List<dynamic>? ?? const [];
      _inProgressWaypointsWritten = wps.length;
      return _withCanonicalRoute(Run.fromJson({
        ...?(data['header'] as Map<String, dynamic>?),
        'track': wps,
      }));
    } catch (e) {
      debugPrint('Failed to load in-progress run: $e');
      // A read that failed may work next time; the run is still in the file.
      if (!read) return null;
      try {
        await file.delete();
      } catch (e2) {
        debugPrint('local_run_store: corrupt in-progress delete failed: $e2');
      }
      return null;
    }
  }

  /// Remove the in-progress save file. Called on successful [stop] and on
  /// successful recovery (after promoting the partial run into the list).
  Future<void> clearInProgress() {
    _checkpointDropped = true;
    final done = _clearInProgress();
    _inFlightClear = done;
    return done.whenComplete(() {
      if (identical(_inFlightClear, done)) _inFlightClear = null;
    });
  }

  Future<void> _clearInProgress() async {
    // Drain an append already past its guard before deleting — see
    // [_inFlightSave]. The bare catch is right: the save path logs its own
    // failures, and a failed append is exactly the case where the delete
    // still has to happen.
    try {
      await _inFlightSave;
    } catch (_) {/* the save reports its own error to its own caller */}
    // Drop the per-run cursor so a subsequent saveInProgress starts
    // a fresh file with a full snapshot. (Ultra #2 cursor reset.)
    _inProgressRunId = null;
    _inProgressWaypointsWritten = 0;
    final file = _inProgressFile;
    if (file.existsSync()) {
      try {
        await file.delete();
      } catch (e) {
        debugPrint('Failed to delete in-progress run: $e');
        // Left whole, a run the runner discarded would be offered or saved
        // again. An empty file holds no run.
        try {
          await file.writeAsBytes(const []);
        } catch (e) {
          debugPrint('Failed to empty in-progress run: $e');
        }
      }
    }
    final route = _inProgressRouteFile;
    if (route.existsSync()) {
      try {
        await route.delete();
      } catch (e) {
        debugPrint('Failed to delete the in-progress route: $e');
      }
    }
    final erased = _erasedRecordingFile;
    if (erased.existsSync()) {
      try {
        await erased.delete();
      } catch (e) {
        debugPrint('Failed to delete the erased recording note: $e');
      }
    }
  }

  /// Move the checkpoint of an earlier recording out of the way of one about
  /// to start, which would otherwise write over it or clear it. A rename, so it
  /// is done before the new recording's first write and needs no free space.
  /// `keepSetAsideRecordings` then saves it as a finished run.
  ///
  /// Waits for a clear still under way first: what the runner has discarded
  /// must not be moved out of its reach and come back as a run.
  Future<void> setInProgressAside() async {
    while (_inFlightClear != null) {
      await _inFlightClear;
    }
    if (_dirOrNull == null || !_inProgressFile.existsSync()) return;
    if (_checkpointDropped) return clearInProgress();
    try {
      _inProgressFile.renameSync('${_dir.path}/'
          '${DateTime.now().microsecondsSinceEpoch}$kSetAsideSuffix');
      _inProgressRunId = null;
      _inProgressWaypointsWritten = 0;
    } catch (e) {
      debugPrint('Unfinished run not set aside: $e');
    }
  }

  /// What [setInProgressAside] moved and nothing has saved yet, oldest first.
  List<File> get setAsideRecordings =>
      _dirOrNull == null ? const [] : setAsideIn(_dir);

  /// The run in one of [setAsideRecordings], or null when no line of it is
  /// readable. Throws when the file could not be read.
  Future<Run?> readSetAside(File file) async {
    final data = await compute(_readInProgress, file.path);
    if (data == null) return null;
    return _withCanonicalRoute(Run.fromJson({
      ...?(data['header'] as Map<String, dynamic>?),
      'track': data['waypoints'],
    }));
  }

  /// Save runs a bulk import read, without holding them in memory: each goes
  /// to its file and the summary index, and waits in the import queue for
  /// `drainImportQueue`. Writes the sidecars once for the batch.
  ///
  /// [heartRate] is the series of a run with no positions to carry it, by run
  /// id, gzipped for upload. It waits here for `drainImportQueue` too.
  ///
  /// Never writes over a run already here. Returns the ids it saved.
  /// [readFor] as in [saveImport].
  Future<Set<String>> saveImportedRuns(List<Run> runs,
          {Map<String, Uint8List> heartRate = const {}, String? readFor}) =>
      _serialised(() {
        requireAccount(readFor);
        return _saveImportedRuns(runs, heartRate);
      });

  Future<Set<String>> _saveImportedRuns(
      List<Run> runs, Map<String, Uint8List> heartRate) async {
    final known = knownIds;
    final now = DateTime.now();
    final ownerId = currentUserIdProvider?.call();
    final stamped = <Run>[];
    for (final run in runs) {
      if (!known.add(run.id)) continue;
      final dated = _withLastModified(run, now);
      stamped.add(ownerId == null || ownerId.isEmpty
          ? dated
          : _withCreatedByUserId(dated, ownerId));
    }
    if (stamped.isEmpty) return const {};
    final ids = {for (final r in stamped) r.id};
    _unbury(ids);
    // The queue goes first. A run file with no queue entry would be read back
    // as an ordinary unsynced run and held in memory; an entry with no file
    // is dropped by the next write.
    _importQueue.addAll(ids);
    _clearedQueued.removeAll(ids);
    await _persistImportQueue(unwritten: ids);
    // Before the runs: a kill in between reads the rows again, where a run
    // already here would be skipped with its series lost.
    for (final id in ids) {
      if (heartRate[id] case final series?) {
        await _writeImportedHeartRate(id, series);
      }
    }
    await _writeEncodedRuns(stamped);
    for (final run in stamped) {
      _upsertSummary(run, synced: false);
    }
    await _persistIndex();
    notifyListeners();
    return ids;
  }

  Directory get _importedHeartRateDir =>
      Directory('${_dir.path}/$_importedHeartRateDirname');

  File _importedHeartRateFile(String runId) => isRowId(runId)
      ? File('${_importedHeartRateDir.path}/$runId$_importedHeartRateSuffix')
      : throw const UnusableRowId();

  Iterable<String> _importedHeartRateIds() {
    if (_dirOrNull == null || !_importedHeartRateDir.existsSync()) {
      return const [];
    }
    return _heartRateIdsIn(_importedHeartRateDir);
  }

  /// The series moved to a run the server already had ([yieldToStored]), by
  /// that run's id. They sit in a folder named for their account: the run may
  /// never be on this phone, so nothing else here says whose they are.
  Map<String, ({String owner, File file})> _handedOverHeartRate() {
    if (_dirOrNull == null || !_importedHeartRateDir.existsSync()) {
      return const {};
    }
    return {
      for (final d in _importedHeartRateDir.listSync().whereType<Directory>())
        for (final id in _heartRateIdsIn(d))
          id: (
            owner: d.path.split(Platform.pathSeparator).last,
            file: File('${d.path}/$id$_importedHeartRateSuffix'),
          ),
    };
  }

  Iterable<String> _heartRateIdsIn(Directory dir) {
    return dir
        .listSync()
        .whereType<File>()
        .map((f) => f.uri.pathSegments.last)
        .where((name) => name.endsWith(_importedHeartRateSuffix))
        .map((name) =>
            name.substring(0, name.length - _importedHeartRateSuffix.length));
  }

  /// Clear what a write cut short left behind.
  void _sweepImportedHeartRate() {
    if (_dirOrNull == null || !_importedHeartRateDir.existsSync()) return;
    sweepStoreScratchFiles(_importedHeartRateDir,
        onError: (m) => debugPrint('local_run_store: $m'));
  }

  /// A series that cannot be kept never costs its run: false, not a throw.
  Future<bool> _writeImportedHeartRate(String runId, Uint8List series) async {
    try {
      await _importedHeartRateDir.create(recursive: true);
      final file = _importedHeartRateFile(runId);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsBytes(series, flush: true);
      await tmp.rename(file.path);
      _forgetHeartRateRefusals([runId]);
      return true;
    } catch (e) {
      debugPrint('Failed to keep the heart rate of import $runId: $e');
      return false;
    }
  }

  void _deleteImportedHeartRate(Iterable<String> runIds) {
    var handedOver = const <String, ({String owner, File file})>{};
    try {
      handedOver = _handedOverHeartRate();
    } catch (e) {
      debugPrint('Failed to list handed-over heart rate: $e');
    }
    for (final id in runIds) {
      try {
        final file = _importedHeartRateFile(id);
        for (final f in [
          file,
          File('${file.path}.tmp'),
          ?handedOver[id]?.file,
        ]) {
          if (f.existsSync()) f.deleteSync();
        }
      } catch (e) {
        debugPrint('Failed to drop the heart rate of import $id: $e');
      }
    }
    _forgetHeartRateRefusals(runIds);
  }

  File get _heartRateRefusalsFile =>
      File('${_importedHeartRateDir.path}/$_heartRateRefusalsFilename');

  /// Read from the disk each time: the background task drains through a store
  /// of its own.
  Map<String, RunRefusal> _heartRateRefusals() {
    if (_dirOrNull == null || !_heartRateRefusalsFile.existsSync()) return {};
    try {
      final data = jsonDecode(_heartRateRefusalsFile.readAsStringSync());
      final raw = data is Map ? data['refused'] : null;
      return {
        if (raw is Map)
          for (final e in raw.entries)
            if (e.key is String)
              e.key as String: ?RunRefusal.fromJson(e.value),
      };
    } catch (e) {
      debugPrint('Failed to read heart rate refusals: $e');
      return {};
    }
  }

  /// Keeps only the refusals of a series still waiting here.
  void _writeHeartRateRefusals(Map<String, RunRefusal> refusals) {
    try {
      final waiting = {
        ..._importedHeartRateIds(),
        ..._handedOverHeartRate().keys,
      };
      refusals.removeWhere((id, _) => !waiting.contains(id));
      final file = _heartRateRefusalsFile;
      if (refusals.isEmpty) {
        if (file.existsSync()) file.deleteSync();
        return;
      }
      File('${file.path}.tmp')
        ..writeAsStringSync(
            jsonEncode({
              kLocalStoreVersionKey: kLocalStoreSchemaVersion,
              'refused': {
                for (final e in refusals.entries) e.key: e.value.toJson(),
              },
            }),
            flush: true)
        ..renameSync(file.path);
    } catch (e) {
      debugPrint('Failed to persist heart rate refusals: $e');
    }
  }

  /// Have the series of [runIds] tried again: something that could change the
  /// answer did. With [reason], only those refused for it.
  void _forgetHeartRateRefusals(Iterable<String> runIds, {String? reason}) {
    if (_dirOrNull == null || !_heartRateRefusalsFile.existsSync()) return;
    final ids = runIds.toSet();
    _writeHeartRateRefusals(_heartRateRefusals()
      ..removeWhere((id, r) =>
          ids.contains(id) && (reason == null || r.reason == reason)));
  }

  /// Record that the server refused the waiting series of [runId]. It is left
  /// alone for an hour, then two, and after [heartRateRefusalsToPark] for the
  /// same reason until its run or its file changes, [heartRateParkedRetry] has
  /// passed, once, or the runner asks ([retryParkedHeartRate]). The file is
  /// never deleted for it and stays in a backup (decisions § 3185).
  Future<void> noteHeartRateRefused(String runId, String reason) =>
      _serialised(() async {
        final refusals = _heartRateRefusals();
        refusals[runId] = RunRefusal.after(refusals[runId], reason, clock());
        _writeHeartRateRefusals(refusals);
        if (refusals[runId]?.times == heartRateRefusalsToPark) {
          notifyListeners();
        }
      });

  Set<String> _parkedHeartRate(Map<String, RunRefusal> refusals) {
    final parked = {
      for (final e in refusals.entries)
        if (e.value.times >= heartRateRefusalsToPark) e.key,
    };
    return parked.isEmpty ? parked : parked.intersection(waitingHeartRateIds);
  }

  /// How many of this account's waiting series the server has refused too often
  /// to be sent again unasked.
  int get parkedHeartRateCount {
    try {
      return _parkedHeartRate(_heartRateRefusals()).length;
    } catch (e) {
      debugPrint('Failed to count parked heart rate: $e');
      return 0;
    }
  }

  /// Have this account's parked series sent once more, by the next drain. One
  /// more refusal parks a series again. Returns how many there were.
  Future<int> retryParkedHeartRate() => _serialised(() async {
        final refusals = _heartRateRefusals();
        final parked = _parkedHeartRate(refusals);
        if (parked.isEmpty) return 0;
        final now = clock().toUtc();
        for (final id in parked) {
          refusals[id] = RunRefusal(
              reason: refusals[id]!.reason,
              times: heartRateRefusalsToPark - 1,
              until: now);
        }
        _writeHeartRateRefusals(refusals);
        notifyListeners();
        return parked.length;
      });

  /// Whether any imported run's heart-rate series is still on this phone only.
  bool get hasImportedHeartRate {
    try {
      return _importedHeartRateIds().isNotEmpty ||
          _handedOverHeartRate().isNotEmpty;
    } catch (e) {
      debugPrint('Failed to list imported heart rate: $e');
      return false;
    }
  }

  /// This account's runs that are on the server and whose heart-rate series
  /// is not, without those refused too recently or too often to ask about
  /// ([noteHeartRateRefused]). Drops the series of a run that is no longer on
  /// the phone.
  Future<List<String>> importedHeartRateToSend() => _serialised(() async {
        _sweepImportedHeartRate();
        final ids = _importedHeartRateIds().toSet();
        final handedOver = _handedOverHeartRate();
        if (ids.isEmpty && handedOver.isEmpty) return const <String>[];
        // Asked of the disk: another isolate's store may have saved the run.
        final queued = await _readImportQueue();
        final gone = {
          for (final id in ids)
            if (!queued.contains(id) &&
                !_hasRunFile(id) &&
                !handedOver.containsKey(id))
              id,
        };
        _deleteImportedHeartRate(gone);
        final refusals = _heartRateRefusals();
        final now = clock();
        bool held(String id) {
          final r = refusals[id];
          if (r == null) return false;
          if (r.times < heartRateRefusalsToPark) return r.holdsAt(now);
          return r.times > heartRateRefusalsToPark ||
              now.isBefore(r.until.add(heartRateParkedRetry));
        }

        return [
          for (final s in _summaries)
            if (ids.contains(s.id) &&
                !gone.contains(s.id) &&
                !handedOver.containsKey(s.id) &&
                _syncedIds.contains(s.id) &&
                !_importQueue.contains(s.id) &&
                !held(s.id) &&
                _summaryVisible(s))
              s.id,
          for (final e in handedOver.entries)
            if (!held(e.key) && _ownerTagVisible(e.value.owner)) e.key,
        ];
      });

  Future<Uint8List?> readImportedHeartRate(String runId) async {
    if (!isRowId(runId)) return null;
    final own = _importedHeartRateFile(runId);
    final file =
        own.existsSync() ? own : _handedOverHeartRate()[runId]?.file;
    return file == null ? null : await file.readAsBytes();
  }

  Future<void> dropImportedHeartRate(String runId) =>
      _serialised(() async => _deleteImportedHeartRate([runId]));

  /// Drop the phone's copies of imported runs the server already holds under
  /// another id: [storedAs] is this phone's id to the server's, for the
  /// account [owner]. A waiting heart-rate series goes to the server's run
  /// instead of with the copy, which may have none, and so do the readings
  /// along the trace of one in [addsHeartRate]. The next drain sends them,
  /// unless that run has a series by then.
  ///
  /// A copy gives way only when nothing on it would be lost. One in
  /// [holdsMore], one edited here or one that cannot be read is parked as
  /// [RunPushBlockReason.alreadyInAccount] for the runner to decide, or as
  /// [RunPushBlockReason.otherCopyInTrash] when the other is one of [inTrash].
  ///
  /// One the account holds under its own id is this very run: it landed and the
  /// answer was lost. It stays, as [readStored] gives it back from the account,
  /// which may have been changed there since. Unread, or changed here
  /// meanwhile, it waits for the next push (decisions § 3415).
  ///
  /// Returns the ids to try again, because their series could not be moved or
  /// their row could not be read.
  Future<Set<String>> yieldToStored(
    Map<String, String> storedAs, {
    required String owner,
    Set<String> holdsMore = const {},
    Set<String> addsHeartRate = const {},
    Set<String> inTrash = const {},
    Future<List<Run>> Function(Iterable<String> ids)? readStored,
  }) async {
    final landed = {
      for (final e in storedAs.entries)
        if (e.key == e.value && !inTrash.contains(e.key)) e.key,
    };
    final rows = <String, Run>{};
    if (landed.isNotEmpty && readStored != null) {
      try {
        for (final r in await readStored(landed)) {
          rows[r.id] = r;
        }
      } catch (e) {
        debugPrint('Landed imports not read back: $e');
      }
    }
    return _serialised(() async {
      if (storedAs.isEmpty) return const {};
      final kept = <String>{};
      final settled = <Run>[];
      final parked = <String, RunPushBlockReason>{};
      final deleting = pendingRemoteDeletesForUser(owner);
      for (final MapEntry(key: id, value: storedId) in storedAs.entries) {
        if (!hasRun(id)) continue;
        final copy = await _runByIdRaw(id);
        if (landed.contains(id)) {
          final asSent = copy != null &&
              !_isEdited(copy) &&
              copy.metadata?[MetadataKeys.exportedRunId] != null &&
              !deleting.contains(id);
          if (rows[id] case final row? when asSent) {
            settled.add(row);
          } else {
            kept.add(id);
          }
          continue;
        }
        if (holdsMore.contains(id) ||
            copy == null ||
            copy.metadata?[MetadataKeys.editedHere] == true) {
          parked[id] = inTrash.contains(id)
              ? RunPushBlockReason.otherCopyInTrash
              : RunPushBlockReason.alreadyInAccount;
          continue;
        }
        try {
          final file = _importedHeartRateFile(id);
          final series = file.existsSync()
              ? await file.readAsBytes()
              : addsHeartRate.contains(id)
                  ? encodeHeartRateSeries([
                      for (final p in copy.track)
                        if (p.bpm case final bpm?)
                          (bpm: bpm, timestamp: p.timestamp),
                    ])
                  : null;
          if (series == null) continue;
          if (!await _handOverHeartRate(owner, storedId, series)) {
            parked[id] = RunPushBlockReason.alreadyInAccount;
            continue;
          }
          _forgetHeartRateRefusals([storedId]);
        } catch (e) {
          debugPrint('Failed to hand over the heart rate of $id: $e');
          kept.add(id);
        }
      }
      await _markBlocked(parked);
      await _deleteMany(storedAs.keys.where((id) =>
          !landed.contains(id) &&
          !kept.contains(id) &&
          !parked.containsKey(id)));
      if (settled.isNotEmpty && !await _settleLanded(settled, owner)) {
        kept.addAll(settled.map((r) => r.id));
      }
      return kept;
    });
  }

  /// Leave [series] waiting for the account's run [storedId]. False when another
  /// one already is: only one can go up, and neither is written over.
  Future<bool> _handOverHeartRate(
      String owner, String storedId, Uint8List series) async {
    final dir = Directory('${_importedHeartRateDir.path}/$owner');
    final to = File('${dir.path}/$storedId$_importedHeartRateSuffix');
    if (to.existsSync()) return listEquals(await to.readAsBytes(), series);
    await dir.create(recursive: true);
    final tmp = File('${to.path}.tmp');
    await tmp.writeAsBytes(series, flush: true);
    await tmp.rename(to.path);
    return true;
  }

  /// Take [rows], the account's own copies of runs waiting here, in place of
  /// those. False when they could not be written, with the runs still waiting.
  Future<bool> _settleLanded(List<Run> rows, String owner) async {
    final ids = {for (final r in rows) r.id};
    _tagInIndex(owner, ids);
    _syncedIds.addAll(ids);
    try {
      // Synced first: stopped in between, the older copy here is never sent
      // over the account's row.
      await _persistSyncedIds();
      await _saveManyFromRemote(rows);
      _markSummariesSynced(ids);
      await _forgetRefused(ids);
      return true;
    } catch (e) {
      debugPrint('Landed imports not settled: $e');
      _syncedIds.removeAll(ids);
      await _persistSyncedIds();
      return false;
    }
  }

  /// Have a run parked as [RunPushBlockReason.alreadyInAccount] or
  /// [RunPushBlockReason.otherCopyInTrash] compared with the account again: the
  /// runner has deleted the other one. It is parked again if the account still
  /// has it, or skips this one because the other is in Recently deleted.
  Future<void> retryAlreadyInAccount(String id) => _serialised(() async {
        final runId = currentRunId(id);
        final reason = _blocked[runId];
        if (reason != RunPushBlockReason.alreadyInAccount &&
            reason != RunPushBlockReason.otherCopyInTrash) {
          return;
        }
        final run = await _runByIdRaw(runId);
        if (run == null) return;
        await _update(_withMetadata(run, {MetadataKeys.uploadAsked: true}));
      });

  /// Keep the heart-rate series of a run a backup is bringing back, to go up
  /// after the run does. False when it could not be written.
  Future<bool> keepImportedHeartRate(String runId, Uint8List series) =>
      _serialised(() => _writeImportedHeartRate(runId, series));

  /// This account's runs whose heart-rate series is waiting on this phone,
  /// whether or not the run itself has gone up.
  Set<String> get waitingHeartRateIds {
    final ids = _importedHeartRateIds().toSet();
    return {
      for (final s in _summaries)
        if (ids.contains(s.id) && _summaryVisible(s)) s.id,
      for (final e in _handedOverHeartRate().entries)
        if (_ownerTagVisible(e.value.owner)) e.key,
    };
  }

  /// Delete this account's waiting heart-rate series: health-data consent was
  /// withdrawn. Another account's are left alone.
  Future<void> dropWaitingHeartRate() {
    final user = currentUserIdProvider?.call();
    return _serialised(() async {
      // The account can change while this waits for the store.
      if (currentUserIdProvider?.call() != user) return;
      try {
        _deleteImportedHeartRate(waitingHeartRateIds);
      } catch (e) {
        debugPrint('Failed to drop waiting heart rate: $e');
      }
    });
  }

  /// How many imported runs this account still has to upload.
  int get queuedImportCount => _importQueue.isEmpty
      ? 0
      : _summaries
          .where((s) =>
              _importQueue.contains(s.id) &&
              !_blocked.containsKey(s.id) &&
              _summaryVisible(s))
          .length;

  /// The ids [queuedImportCount] counts: on this phone only, until the queue
  /// drains, so a backup or a CSV has to read them from here.
  List<String> get queuedImportIds => [
        for (final s in _summaries)
          if (_importQueue.contains(s.id) &&
              !_blocked.containsKey(s.id) &&
              _summaryVisible(s))
            s.id,
      ];

  bool isQueuedImport(String runId) => _importQueue.contains(runId);

  /// Up to [limit] queued imports with their tracks, oldest first, skipping
  /// [except]. Read from disk and not kept. The server announces a record by
  /// what it holds when the run lands, so last week's run sent ahead of the
  /// faster ones of other years was announced as one.
  Future<List<Run>> loadQueuedImports(int limit,
      {Set<String> except = const {}}) async {
    final out = <Run>[];
    for (final s in _summaries.reversed.toList()) {
      if (out.length >= limit) break;
      if (!_importQueue.contains(s.id) ||
          _blocked.containsKey(s.id) ||
          except.contains(s.id) ||
          !_summaryVisible(s)) {
        continue;
      }
      final loaded = await _readRunOf(s.id);
      if (loaded != null) out.add(loaded.run);
    }
    return out;
  }

  /// Record that queued imports reached the server. A run edited or deleted
  /// while it was going up has left the queue and is not marked: its edit is
  /// still to be sent.
  Future<void> settleImports(Iterable<String> runIds) =>
      _serialised(() => _settleImports(runIds));

  Future<void> _settleImports(Iterable<String> runIds) async {
    _forgetHeartRateRefusals(runIds, reason: heartRateRunMissing);
    _askAgain(runIds);
    final ids = runIds.where(_importQueue.contains).toSet();
    if (ids.isEmpty) return;
    _syncedIds.addAll(ids);
    _markSummariesSynced(ids);
    // Synced first: a kill between the two uploads nothing twice.
    await _persistSyncedIds();
    _clearQueuedInMemory(ids);
    await _persistImportQueue();
    notifyListeners();
    landed.fire();
  }

  /// Ids this process has taken out of [_importQueue] since its last
  /// successful write, for the same cross-process reason as [_clearedBlocked].
  final Set<String> _clearedQueued = <String>{};

  bool _clearQueuedInMemory(Iterable<String> runIds) {
    var changed = false;
    for (final id in runIds) {
      if (!_importQueue.remove(id)) continue;
      _clearedQueued.add(id);
      changed = true;
    }
    return changed;
  }

  /// [unwritten] are ids whose run file is about to be written.
  Future<void> _persistImportQueue({Set<String> unwritten = const {}}) async {
    // Merge, never replace, as [_persistBlockedRuns] does: the WorkManager
    // isolate drains this queue through a store of its own.
    final merged = {
      ...(await _readImportQueue()).difference(_clearedQueued),
      ..._importQueue,
    }..removeWhere((id) =>
        !unwritten.contains(id) && !_hasRunFile(id));
    try {
      if (merged.isEmpty) {
        if (_importQueueFile.existsSync()) await _importQueueFile.delete();
      } else {
        await writeJsonAtomic(_importQueueFile, {
          kLocalStoreVersionKey: kLocalStoreSchemaVersion,
          'ids': merged.toList(),
        });
      }
      _clearedQueued.clear();
    } catch (e) {
      debugPrint('Failed to persist import_queue sidecar: $e');
    }
  }

  Future<Set<String>> _readImportQueue() async {
    final file = _importQueueFile;
    if (!file.existsSync()) return {};
    try {
      final data = jsonDecode(await file.readAsString());
      final ids = data is Map ? data['ids'] : null;
      return {if (ids is List) ...ids.whereType<String>()};
    } catch (e) {
      debugPrint('Failed to read import_queue sidecar: $e');
      return {};
    }
  }

  /// Mark a run as synced. Writes only the small sidecar file; the run's
  /// own JSON is untouched. For sync loops that mark many runs at once,
  /// prefer [markManySynced] which writes the sidecar once per batch.
  Future<void> markSynced(String runId) =>
      _serialised(() => _markSynced(runId));

  Future<void> _markSynced(String runId) async {
    _askAgain([runId]);
    _syncedIds.add(runId);
    _forgetHeartRateRefusals([runId], reason: heartRateRunMissing);
    _markSummariesSynced({runId});
    await _persistSyncedIds();
    await _forgetRefused({runId});
    notifyListeners();
    landed.fire();
  }

  /// Mark several runs as synced and persist once — used by [SyncService]
  /// after a `saveRunsBatch` call so N successful runs produce a single
  /// sidecar write instead of N.
  ///
  /// Takes the RUNS that were pushed, not their ids, and flips only the ones
  /// still resident unchanged. `saveRunsBatch` uploads N gzipped tracks and can
  /// run for minutes; marking by id alone flipped whatever was resident at that
  /// later moment, so a title edited DURING the push was recorded as synced and
  /// never sent — and the clock-based remote merge of the time kept the local
  /// copy, leaving a divergence that is permanent and invisible on both sides.
  ///
  /// [update] installs a NEW Run instance for every mutation, so identity is an
  /// exact "did this row change under us" test. A false negative only costs one
  /// more drain. Mirrors [OfflineSyncStore.markSynced].
  Future<void> markManySynced(Iterable<Run> pushed) =>
      _serialised(() => _markManySynced(pushed));

  Future<void> _markManySynced(Iterable<Run> pushed) async {
    _askAgain(pushed.map((r) => r.id));
    final byId = {for (final r in _runs) r.id: r};
    final ids = <String>{};
    for (final r in pushed) {
      final resident = byId[r.id];
      if (resident == null) continue;
      if (!identical(resident, r)) {
        debugPrint(
            'LocalRunStore: ${r.id} changed during its push — left pending');
        continue;
      }
      ids.add(r.id);
    }
    if (ids.isEmpty) return;
    _syncedIds.addAll(ids);
    _forgetHeartRateRefusals(ids, reason: heartRateRunMissing);
    _markSummariesSynced(ids);
    await _persistSyncedIds();
    await _forgetRefused(ids);
    notifyListeners();
    landed.fire();
  }

  Future<void> _forgetRefused(Set<String> ids) async {
    final held = _refused.keys.where(ids.contains).toSet();
    if (held.isEmpty) return;
    held.forEach(_refused.remove);
    _clearedBlocked.addAll(held);
    await _persistBlockedRuns();
  }

  Future<void> _persistSyncedIds() async {
    // Drop ids for runs that no longer exist locally — a run deleted
    // server-side (on another device / web) is never given a local
    // delete() call; it just stops arriving in the delta fetch, so its
    // id would otherwise linger in the sidecar forever and the on-disk
    // set would grow without bound.
    //
    // Prune against `_summaries` (the full track-less projection of EVERY
    // local row), NOT `_runs` (the resident window of newest-N ∪ unsynced).
    // delete()/deleteMany() drop the summary together with the file, so a
    // missing summary is exactly "no local file". Using `_runs` would drop
    // the sidecar id of any SYNCED run outside the resident window, so the
    // next cold load re-classifies it as unsynced (residency invariant) and
    // re-uploads its full track on the next drain.
    final liveIds = _summaries.map((s) => s.id).toSet();
    _syncedIds.retainWhere(liveIds.contains);
    await _serialised(() async {
      // Merge, never replace. `background_sync.dart` builds its OWN
      // LocalRunStore over this same directory in the WorkManager isolate, so
      // a whole-file write from one process's snapshot silently discards the
      // other's. An id this process has never heard of belongs to the other's
      // newer view — carry it through instead of pruning it, or the run it
      // describes re-uploads its entire track on the next cold start. Ids this
      // process DOES know are authoritative from `_syncedIds`, so a run it
      // deliberately holds unsynced can't be resurrected from a stale file.
      final disk = await _readSyncedIdsSidecar() ?? const <String>{};
      final merged = <String>{..._syncedIds};
      for (final id in disk) {
        // Ids this process knows about are already decided by `_syncedIds`.
        if (liveIds.contains(id)) continue;
        // An unknown id is either the other process's newer row or a ghost
        // whose run was deleted server-side. The run FILE is the
        // process-independent test — `_summaries` is only this process's view,
        // so pruning against it would delete the other's work.
        if (_hasRunFile(id)) merged.add(id);
      }
      try {
        await writeJsonAtomic(_syncedIdsFile, {
          kLocalStoreVersionKey: kLocalStoreSchemaVersion,
          'ids': merged.toList(),
        });
      } catch (e) {
        // Not fatal — the in-memory set is still correct for the rest of
        // the session; we'll retry on the next sync event.
        debugPrint('Failed to persist synced ids sidecar: $e');
      }
    });
  }

  /// Park the runs a push classified as permanently refused, and persist once.
  ///
  /// Parking is what separates this from leaving a run unsynced: the drain
  /// stops sending it, and the residency invariant stops holding its track. The
  /// runner is told and offered [dropTrack]; nothing here decides for them.
  Future<void> markBlocked(Map<String, RunPushBlockReason> reasons) =>
      _serialised(() => _markBlocked(reasons));

  Future<void> _markBlocked(Map<String, RunPushBlockReason> reasons) async {
    var changed = false;
    for (final entry in reasons.entries) {
      if (_blocked[entry.key] == entry.value) continue;
      _blocked[entry.key] = entry.value;
      _clearedBlocked.remove(entry.key);
      changed = true;
    }
    if (!changed) return;
    await _persistBlockedRuns();
    notifyListeners();
  }

  /// Un-park runs so the next drain tries them again. Called by every path that
  /// changes a run's bytes — the verdict is about the payload, not the row.
  Future<void> clearBlocked(Iterable<String> runIds) =>
      _serialised(() => _clearBlocked(runIds));

  Future<void> _clearBlocked(Iterable<String> runIds) async {
    if (!_clearBlockedInMemory(runIds)) return;
    await _persistBlockedRuns();
    notifyListeners();
  }

  /// The in-memory half, for the mutation paths that persist and notify on
  /// their own. Returns whether anything was parked or refused.
  bool _clearBlockedInMemory(Iterable<String> runIds) {
    var changed = false;
    for (final id in runIds) {
      final wasBlocked = _blocked.remove(id) != null;
      final wasRefused = _refused.remove(id) != null;
      if (!wasBlocked && !wasRefused) continue;
      _clearedBlocked.add(id);
      changed = true;
    }
    return changed;
  }

  /// Drop a run's GPS trace locally so the rest of the run can reach the cloud.
  ///
  /// The runner's explicit answer to a track the bucket will not hold: every
  /// number on the run — distance, duration, elevation, pace — is a column and
  /// survives; only the trace is lost, and only from this device, after the
  /// screen has offered to export it. Deliberately not automatic: writing a
  /// `track_url = null` row on the drain's own initiative is exactly what
  /// `saveRunsBatch` refuses to do, because a transient failure would then
  /// discard a trace nobody agreed to lose.
  ///
  /// Returns the stored run, or null if the id is unknown locally.
  Future<Run?> dropTrack(String runId) => _serialised(() => _dropTrack(runId));

  Future<Run?> _dropTrack(String id) async {
    final runId = currentRunId(id);
    final existing = await _runByIdRaw(runId);
    if (existing == null) return null;
    if (existing.track.isEmpty) {
      await _clearBlocked([runId]);
      return existing;
    }
    final stripped = Run(
      id: existing.id,
      startedAt: existing.startedAt,
      duration: existing.duration,
      distanceMetres: existing.distanceMetres,
      track: const [],
      routeId: existing.routeId,
      source: existing.source,
      externalId: existing.externalId,
      metadata: existing.metadata,
      createdAt: existing.createdAt,
    );
    await _update(stripped);
    return stripped;
  }

  /// Ids this process has un-parked since its last successful sidecar write.
  /// Absence cannot carry a removal across two processes — see
  /// [_persistPendingRemoteDeletes], which has the same shape for the same
  /// reason.
  final Set<String> _clearedBlocked = <String>{};

  Future<void> _persistBlockedRuns() async {
    // Prune against `_summaries` (every local row) exactly as
    // `_persistSyncedIds` does: a run deleted server-side never gets a local
    // delete() call, so its id would linger in the sidecar forever.
    final liveIds = _summaries.map((s) => s.id).toSet();
    _blocked.removeWhere((id, _) => !liveIds.contains(id));
    _refused.removeWhere((id, _) => !liveIds.contains(id));
    await _serialised(() async {
      // Merge, never replace — `background_sync.dart` builds its own store over
      // this directory in the WorkManager isolate and is one of the five push
      // sites, so a whole-file write from either snapshot would drop the
      // other's parking and hand the drain back a run it cannot send.
      final disk = await _readBlockedRuns() ?? const <String, RunPushBlockReason>{};
      final merged = <String, RunPushBlockReason>{
        for (final e in disk.entries)
          if (!_clearedBlocked.contains(e.key) && _hasRunFile(e.key))
            e.key: e.value,
      }..addAll(_blocked);
      final refused = <String, RunRefusal>{
        for (final e in (await _readRefusedRuns()).entries)
          if (!_clearedBlocked.contains(e.key) &&
              _hasRunFile(e.key))
            e.key: e.value,
      }..addAll(_refused);
      try {
        if (merged.isEmpty && refused.isEmpty) {
          if (_blockedRunsFile.existsSync()) await _blockedRunsFile.delete();
          _clearedBlocked.clear();
          return;
        }
        await writeJsonAtomic(_blockedRunsFile, {
          kLocalStoreVersionKey: kLocalStoreSchemaVersion,
          'blocked': {for (final e in merged.entries) e.key: e.value.name},
          if (refused.isNotEmpty)
            'refused': {
              for (final e in refused.entries) e.key: e.value.toJson(),
            },
        });
        _clearedBlocked.clear();
      } catch (e) {
        debugPrint('Failed to persist blocked_runs sidecar: $e');
      }
    });
  }

  Future<Map<String, RunRefusal>> _readRefusedRuns() async {
    final file = _blockedRunsFile;
    if (!file.existsSync()) return const {};
    try {
      final data = jsonDecode(await file.readAsString());
      final raw = data is Map ? data['refused'] : null;
      if (raw is! Map) return const {};
      return {
        for (final e in raw.entries)
          if (e.key is String)
            e.key as String: ?RunRefusal.fromJson(e.value),
      };
    } catch (e) {
      debugPrint('Failed to read refused runs: $e');
      return const {};
    }
  }

  Future<Map<String, RunPushBlockReason>?> _readBlockedRuns() async {
    final file = _blockedRunsFile;
    if (!file.existsSync()) return null;
    try {
      final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final raw = data['blocked'];
      if (raw is! Map) {
        debugPrint('blocked_runs sidecar has an unexpected shape');
        return null;
      }
      final out = <String, RunPushBlockReason>{};
      for (final entry in raw.entries) {
        final name = entry.value;
        // A reason this build cannot name is a reason it cannot explain or
        // resolve, so parking under it would strand the run with no exit. Drop
        // it and let this build's own uploader re-derive its own verdict.
        RunPushBlockReason? reason;
        for (final r in RunPushBlockReason.values) {
          if (r.name == name) {
            reason = r;
            break;
          }
        }
        if (reason == null) {
          debugPrint('blocked_runs: dropping unknown reason "$name"');
          continue;
        }
        out[entry.key as String] = reason;
      }
      return out;
    } catch (e) {
      debugPrint('Failed to read blocked_runs sidecar: $e');
      return null;
    }
  }

  /// Test-only: called once a run file is on disk and before anything else
  /// of that write is stored, so a test can stop there as a kill would.
  @visibleForTesting
  void Function()? debugAfterRunFileWrite;

  /// Moves whenever a run is written without a track: once before its file
  /// and once after. [tracklessRuns] reads files outside the write chain, and
  /// drops a "has a track" it learned from a read this moved under.
  int _tracklessWrites = 0;

  /// The one way a run file is written.
  ///
  /// The index may say a run's track is unknown, or absent, when the file has
  /// one: that costs a file read. It must never say a run has a track when
  /// its file has none, because [tracklessRuns] then skips the run for good
  /// and the cold load compares ids only, so nothing would put it right. So a
  /// "has a track" the stored index holds for a run about to be written
  /// without one is taken back first, and when that fails the file is not
  /// written. A kill after it, or a failed [_persistIndex], leaves "unknown".
  Future<void> _writeRunFiles(
      Iterable<Run> runs, Future<void> Function() write) async {
    final trackless = {
      for (final r in runs)
        if (finiteWaypoints(r.track).isEmpty) r.id,
    };
    if (trackless.isEmpty) {
      await write();
    } else {
      _tracklessWrites++;
      try {
        await _forgetTracks(trackless);
        await write();
      } finally {
        _tracklessWrites++;
      }
    }
    debugAfterRunFileWrite?.call();
  }

  /// Have neither the summaries nor the stored index say the runs [ids] have
  /// a track. Throws when the index cannot be written.
  Future<void> _forgetTracks(Set<String> ids) async {
    bool claims(RunSummary s) => s.hasTrack == true && ids.contains(s.id);
    for (var i = 0; i < _summaries.length; i++) {
      if (claims(_summaries[i])) {
        _summaries[i] = _summaries[i].withHasTrack(null);
      }
    }
    final stored = await _readIndex();
    if (stored == null || !stored.any(claims)) return;
    await writeJsonAtomic(_indexFile, {
      kLocalStoreVersionKey: kLocalStoreSchemaVersion,
      'summaries': [
        for (final s in stored)
          (claims(s) ? s.withHasTrack(null) : s).toIndexJson(),
      ],
    });
  }

  /// Insert or replace [run]'s summary, keeping `_summaries` in lockstep with
  /// the per-run files AND newest-first.
  ///
  /// Newest-first is an invariant of `_summaries`, not a caller obligation.
  /// runs_screen reads `.last` as "the oldest local run" to drive the cloud
  /// load-more cursor and the show-more gate, and the old contract ("the caller
  /// re-sorts") was silently unmet by `update()` — so editing the newest run's
  /// title moved it to the tail and the cursor then re-fetched the newest page
  /// forever, making older cloud history unreachable. A back-dated `save()`
  /// (a CSV / Strava import of runs older than the local history) broke the
  /// same reader by pushing an old run to the front.
  void _upsertSummary(Run run, {required bool synced}) {
    _summaries.removeWhere((s) => s.id == run.id);
    var summary = RunSummary.fromRun(run, synced: synced);
    final owner = _indexOwners[run.id];
    if (_untagged(summary) && owner != null) summary = summary.withOwner(owner);
    if (!_untagged(summary)) _indexOwners[run.id] = summary.createdByUserId!;
    var lo = 0;
    var hi = _summaries.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_summaries[mid].startedAt.isAfter(summary.startedAt)) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    _summaries.insert(lo, summary);
  }

  void _sortSummaries() =>
      _summaries.sort((a, b) => b.startedAt.compareTo(a.startedAt));

  /// Flip the in-memory `synced` flag on the matching summaries. Does NOT
  /// persist the index — `markSynced` already writes the authoritative
  /// `synced_ids` sidecar, and cold-load reconciles the index's flag against
  /// it, so writing the index here would be a redundant second disk write on
  /// the hot sync-drain path (the index's `synced` is a cache of a cache).
  void _markSummariesSynced(Set<String> ids) {
    for (var i = 0; i < _summaries.length; i++) {
      final s = _summaries[i];
      if (ids.contains(s.id) && !s.synced) _summaries[i] = s.withSynced(true);
    }
  }

  /// Serialise `_summaries` (with `synced` refreshed from the authoritative
  /// sidecar) to `index.json` atomically. Batched — every mutation method calls
  /// this once at its end, never per-row. Non-fatal on failure: the in-memory
  /// set stays correct and cold-load self-heals the disk copy from the per-run
  /// files next launch.
  Future<void> _persistIndex() async {
    await _serialised(() async {
      // Merge, never replace — `background_sync.dart` runs a second store over
      // this directory (§303). The cold-load gate compares the id SET only, so
      // a whole-file replace from a stale snapshot leaves per-id content drift
      // that passes the gate and is then re-persisted from memory forever:
      // every all-history consumer reads the wrong distance while run-detail
      // (which reads the file) reads the right one.
      final merged = <String, RunSummary>{
        for (final s in await _readIndex() ?? const <RunSummary>[]) s.id: s,
      };
      for (final s in _summaries) {
        final disk = merged[s.id];
        // Per-id newest-wins on this device's write clock: both processes are
        // on one device, so it orders their two snapshots of a file one of
        // them wrote. A tie goes to this process, which just wrote the file.
        if (disk == null ||
            !_lastModifiedOf(disk.toRun()).isAfter(_lastModifiedOf(s.toRun()))) {
          var next = s.withSynced(_syncedIds.contains(s.id));
          // The other process may have learned whose run it is since.
          final owner = disk?.createdByUserId;
          if (_untagged(next) && owner != null) next = next.withOwner(owner);
          merged[s.id] = next;
        }
      }
      // The run FILE is the process-independent liveness test — pruning
      // against `_summaries` would delete the other process's rows.
      merged.removeWhere((id, _) => !_hasRunFile(id));
      final out = merged.values.toList()
        ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
      try {
        await writeJsonAtomic(_indexFile, {
          kLocalStoreVersionKey: kLocalStoreSchemaVersion,
          'summaries': [for (final s in out) s.toIndexJson()],
        });
      } catch (e) {
        debugPrint('local_run_store: failed to persist index: $e');
      }
    });
  }

  /// Read `index.json` into `RunSummary`s, or null when the file is absent,
  /// unparseable, or structurally invalid (missing / non-list `summaries`).
  /// Never throws — a bad index is a cache miss that triggers a full-walk
  /// rebuild, never a cold-load crash.
  Future<List<RunSummary>?> _readIndex() async {
    final file = _indexFile;
    if (!file.existsSync()) return null;
    try {
      final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final version = localStoreRecordVersion(data);
      if (version > kLocalStoreSchemaVersion) {
        debugPrint(
            'local_run_store: index _v=$version (> $kLocalStoreSchemaVersion); reading known fields only');
      }
      final list = data['summaries'];
      if (list is! List) return null;
      return [
        for (final e in list)
          if (e is Map<String, dynamic>)
            RunSummary.fromIndexJson({
              ...e,
              if (e['route_id'] case final String routeId)
                'route_id': canonicalRouteId(routeId),
            }),
      ];
    } catch (e) {
      debugPrint('local_run_store: failed to read index: $e');
      return null;
    }
  }

  /// Test-only: read the on-disk index back so a test can assert it was
  /// maintained without depending on the cold-load fast path.
  @visibleForTesting
  Future<List<RunSummary>?> debugReadIndex() => _readIndex();

  /// Record that a run's remote-side delete failed and should be retried
  /// by the SyncService on the next sync trigger. Idempotent — repeated
  /// calls don't grow the queue. Notifies listeners so any visible
  /// "pending delete" badge can update without a separate channel.
  ///
  /// [ownerUserId] is stamped onto the queued entry so the drain path
  /// can skip foreign-owned deletes on a shared device. Pass the
  /// currently-signed-in user id at the time of failure; pass null
  /// when no user is signed in (legacy adoption — first signed-in
  /// user picks it up).
  Future<void> markPendingRemoteDelete(
    String runId, {
    String? ownerUserId,
  }) =>
      _serialised(() => _markPendingRemoteDelete(runId, ownerUserId));

  Future<void> _markPendingRemoteDelete(String runId, String? ownerUserId) =>
      _markManyPendingRemoteDelete([runId], ownerUserId);

  /// Ask for many deletes at once, with a single notify.
  Future<void> markManyPendingRemoteDelete(
    Iterable<String> runIds, {
    String? ownerUserId,
    DeletePromise promise = DeletePromise.none,
  }) =>
      _serialised(() =>
          _markManyPendingRemoteDelete(runIds, ownerUserId, promise: promise));

  /// What the runner was told about the queued delete of [runId], which
  /// sending it has to keep to.
  DeletePromise deletePromiseOf(String runId) =>
      _deletes[runId]?.promise ?? DeletePromise.none;

  Future<void> _markManyPendingRemoteDelete(
      Iterable<String> runIds, String? ownerUserId,
      {DeletePromise promise = DeletePromise.none}) async {
    final ids = runIds.toSet();
    bool recorded(String id) =>
        _deletes[id] != null &&
        _deletes[id]!.wanted &&
        _deletes[id]!.owner == ownerUserId &&
        _deletes[id]!.promise == promise;
    if (ids.every(recorded)) return;
    _deleteLog.ask(ids, ownerUserId, promise: promise);
    _readDeletes();
    notifyListeners();
  }

  /// Take [runId] out of the delete queue, whatever its record says.
  Future<void> clearPendingRemoteDelete(String runId) =>
      _serialised(() async {
        _deleteLog.forget(runId);
        _readDeletes();
        notifyListeners();
      });

  /// Fired when deletes are waiting that nothing else would start: the server
  /// is there, but was too slow for the screen that asked.
  final RunUploadSignal deletesWaiting = RunUploadSignal();

  /// Send the queued delete of [runId] with [request] and settle it. [request]
  /// asks the function it is given before each step, and stops with an error on
  /// false: the runner has kept the run. [answered] tells an error the server
  /// gave from one that leaves open whether the request arrived.
  ///
  /// The outcome is written by whoever sent the request, whenever it ends, so a
  /// caller that stops waiting loses nothing. True when the run is deleted;
  /// false when it was not this store's to send, or was kept. The copy here
  /// goes too when [dropNow] says so, else with the next [syncDeletes].
  Future<bool> sendDelete(
    String runId,
    Future<void> Function(bool Function() stillWanted) request, {
    required String? user,
    required bool Function(Object error) answered,
    bool Function()? dropNow,
  }) async {
    final log = _deleteLog;
    final token = log.send(runId, user);
    _readDeletes();
    if (token == null) return false;
    var withdrawn = false;
    try {
      await request(() {
        final wanted = log.renew(runId, token);
        withdrawn = !wanted;
        return wanted;
      });
    } catch (e) {
      log.fail(runId, token, answered: withdrawn || answered(e));
      _readDeletes();
      notifyListeners();
      if (withdrawn) return false;
      rethrow;
    }
    final deleted = log.finish(runId, token);
    _readDeletes();
    if (dropNow == null || dropNow()) {
      await syncDeletes();
    } else {
      notifyListeners();
    }
    return deleted;
  }

  /// Put down as done the queued deletes of [runIds], which the server does not
  /// hold. The copies go with the next [syncDeletes].
  void settleDeletes(Iterable<String> runIds, String? ownerUserId) {
    _deleteLog.settle(runIds, ownerUserId);
    _readDeletes();
  }

  /// Where each of [runIds] stands in the delete log now.
  Map<String, RunDeleteState?> deleteStates(Iterable<String> runIds) {
    _readDeletes();
    return {for (final id in runIds) id: _deletes[id]?.state};
  }

  /// Catch up with the delete log: drop every copy of a run that is deleted,
  /// by this store or by the other isolate's. Every push asks this first, or
  /// it could upload a run the background task has deleted meanwhile.
  Future<void> syncDeletes() => _serialised(() async {
        if (_dirOrNull == null) return;
        await _catchUpMoved();
        final before = {
          for (final d in _deletes.values) (d.id, d.state),
        };
        final log = _deleteLog;
        log.sweep(_hasRunFile);
        _readDeletes();
        final gone = {
          for (final d in _deletes.values)
            if (d.state == RunDeleteState.done &&
                (hasRun(d.id) || _hasRunFile(d.id)))
              d.id,
        };
        if (gone.isNotEmpty) {
          await _deleteMany(gone);
          landed.fire();
        } else if (!setEquals(before, {
          for (final d in _deletes.values) (d.id, d.state),
        })) {
          notifyListeners();
        }
      });

  /// The folder's own files, which no run's id may name.
  static const _notRuns = {
    _inProgressFilename,
    _inProgressRouteFilename,
    _syncedIdsFilename,
    _pendingRemoteDeletesFilename,
    _blockedRunsFilename,
    _importQueueFilename,
    _pendingEditsFilename,
    _indexFilename,
  };

  RowFiles get _files => RowFiles(_dir, taken: _notRuns);

  bool _hasRunFile(String id) => _files.existing(id) != null;

  Timer? _keptRunsDue;

  void _readDeletes() {
    if (_dirOrNull == null) return;
    final log = _deleteLog;
    _deletes = log.read();
    _keptRunsDue?.cancel();
    _keptRunsDue = null;
    // A run kept while a request was out is uploaded once that is over. If the
    // request ends without a word, this is what looks again.
    final kept = [
      for (final d in _deletes.values)
        if (d.state == RunDeleteState.kept) d.until!.difference(clock()),
    ];
    if (kept.isEmpty) return;
    final wait = kept.reduce((a, b) => a < b ? a : b);
    _keptRunsDue = Timer(
        wait < Duration.zero || wait > RunDeleteLog.lease
            ? Duration.zero
            : wait + const Duration(milliseconds: 1),
        () => unawaited(syncDeletes()));
  }

  /// [ids] are being written again (restored, imported, or back in the
  /// account), so a finished delete of them is over.
  void _unbury(Iterable<String> ids) {
    final log = _deleteLog;
    final all = log.read();
    var changed = false;
    for (final id in ids) {
      if (all[id]?.state != RunDeleteState.done) continue;
      log.forget(id);
      changed = true;
    }
    if (changed) _readDeletes();
  }

  /// [ids] have just been uploaded. One deleted while its upload was out is on
  /// the server again, so it is asked for again.
  void _askAgain(Iterable<String> ids) {
    if (!_deleteLog.askAgain(ids, currentUserIdProvider?.call())) return;
    _readDeletes();
    deletesWaiting.fire();
  }

  /// The queue as builds before the log kept it: `{"deletes": {id: owner}}`,
  /// or `{"ids": [...]}` before owners. Renamed first, so of two isolates
  /// starting at once one moves it; a rename left by a kill is picked up.
  Future<void> _adoptOldDeleteQueue() async {
    final moving = File('${_dir.path}/$_pendingRemoteDeletesFilename.moving');
    try {
      if (_pendingRemoteDeletesFile.existsSync()) {
        _pendingRemoteDeletesFile.renameSync(moving.path);
      } else if (!moving.existsSync()) {
        return;
      }
      final old = await _readPendingRemoteDeletes(moving);
      final known = _deleteLog.read();
      final byOwner = <String?, List<String>>{};
      for (final e in (old ?? const <String, String?>{}).entries) {
        if (!known.containsKey(e.key)) (byOwner[e.value] ??= []).add(e.key);
      }
      byOwner.forEach((owner, ids) => _deleteLog.ask(ids, owner));
      moving.deleteSync();
    } on FileSystemException catch (e) {
      debugPrint('old delete queue not moved: $e');
    }
  }

  Future<Map<String, String?>?> _readPendingRemoteDeletes(File file) async {
    if (!file.existsSync()) return null;
    try {
      final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      // Prefer the new tagged shape when present.
      if (data['deletes'] is Map) {
        final raw = data['deletes'] as Map;
        final out = <String, String?>{};
        for (final entry in raw.entries) {
          final key = entry.key as String;
          final value = entry.value;
          out[key] = value is String ? value : null;
        }
        return out;
      }
      // Legacy untagged shape: {"ids": [...]} — every entry adopts to
      // whichever user signs in next. The next write upgrades the file
      // to the tagged shape.
      if (data['ids'] is List) {
        final ids = (data['ids'] as List).cast<String>();
        return <String, String?>{for (final id in ids) id: null};
      }
      return null;
    } catch (e) {
      debugPrint('Failed to read pending_remote_deletes sidecar: $e');
      return null;
    }
  }

  Future<void> _loadAll() async {
    _runs = [];
    _summaries = [];
    _syncedIds.clear();
    _blocked.clear();
    _clearedBlocked.clear();
    _importQueue.clear();
    _clearedQueued.clear();
    _pendingEdits.clear();
    _clearedPendingEdits.clear();

    final pendingEdits = await _readPendingEdits();
    if (pendingEdits != null) _pendingEdits.addAll(pendingEdits);
    _readMoved();
    await _adoptOldDeleteQueue();
    _deleteLog.sweep(_hasRunFile);
    _readDeletes();
    // Read BEFORE the residency decision below — a parked run is excluded from
    // the resident set, and a sidecar read after that decision would hydrate
    // the very track the parking exists to stop holding.
    final blocked = await _readBlockedRuns();
    if (blocked != null) _blocked.addAll(blocked);
    _importQueue.addAll(await _readImportQueue());
    _refused
      ..clear()
      ..addAll(await _readRefusedRuns());

    sweepStoreScratchFiles(_dir,
        onError: (m) => debugPrint('local_run_store: $m'));
    _sweepImportedHeartRate();

    // listSync is intentional: the async stream form (`_dir.list()`)
    // deadlocks inside `testWidgets` because the I/O isolate's reply
    // ports interact poorly with the test binding's fake-async zone
    // (RunsScreen widget tests hang for >10 min). The directory listing
    // is small (one file per run) and runs once at cold-start, before
    // first frame, so the sync call is bounded; the per-file reads that
    // follow are still async + parallel.
    final files = _dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .where((f) => !f.path.endsWith(_inProgressFilename))
        .where((f) => !f.path.endsWith(_syncedIdsFilename))
        .where((f) => !f.path.endsWith(_pendingRemoteDeletesFilename))
        .where((f) => !f.path.endsWith(_blockedRunsFilename))
        .where((f) => !f.path.endsWith(_importQueueFilename))
        .where((f) => !f.path.endsWith(_pendingEditsFilename))
        .where((f) => !f.path.endsWith(_indexFilename))
        .toList();
    // Deleted, but stopped before the file went.
    for (final f in [...files]) {
      final id = _runIdFromPath(f.path);
      if (_deletes[id]?.state != RunDeleteState.done) continue;
      files.remove(f);
      try {
        await removeRunFile(f);
      } catch (e) {
        debugPrint('Failed to delete run $id: $e');
      }
    }
    final fileById = {for (final f in files) _runIdFromPath(f.path): f};

    // Read the sidecar first. If present, it's the authoritative source
    // of sync state — the per-run `synced` field is legacy and may be
    // stale (markSynced no longer rewrites the run file).
    final Set<String>? sidecarIds = await _readSyncedIdsSidecar();
    final index = await _readIndex();

    // Fast path: a valid index whose id-set matches the on-disk run files
    // (membership only — names, no reads). Load `_summaries` from the index
    // (ONE file) and hydrate only the resident window — the whole point of the
    // windowed store. A missing / corrupt / drifted index (crash between a run
    // write and the index flush, a hand-planted / removed file) falls through
    // to the full-walk rebuild below: the post-crash self-heal + first-launch
    // migration.
    final indexMatches = index != null &&
        index.length == fileById.length &&
        index.every((s) => fileById.containsKey(s.id));
    if (indexMatches) {
      // Determine the authoritative synced set FIRST: the sidecar when present
      // (markSynced writes the sidecar, not the index, so the index's per-row
      // `synced` flag can lag), else fall back to the index's own flag.
      if (sidecarIds != null) {
        _syncedIds.addAll(sidecarIds.where(fileById.containsKey));
      } else {
        for (final s in index) {
          if (s.synced) _syncedIds.add(s.id);
        }
      }
      // Reconcile each summary's `synced` against that authoritative set so the
      // in-memory index never serves a stale flag (the on-disk flag is repaired
      // on the next mutation's index write).
      _summaries = [
        for (final s in index) s.withSynced(_syncedIds.contains(s.id)),
      ];
      _noteIndexOwners();
      _sortSummaries();
      // Residency invariant: newest [kResidentWindow] by date ∪ ALL unsynced
      // (unsynced runs carry their track + must always be drainable by sync).
      final residentIds = <String>{};
      for (final s in _summaries.take(residentWindow)) {
        residentIds.add(s.id);
      }
      for (final s in _summaries) {
        if (!_syncedIds.contains(s.id) &&
            !_blocked.containsKey(s.id) &&
            !_importQueue.contains(s.id)) {
          residentIds.add(s.id);
        }
      }
      final loaded = await Future.wait(
        residentIds.map((id) => _readRunFile(fileById[id]!)),
        eagerError: false,
      );
      for (final entry in loaded) {
        if (entry != null) _runs.add(entry.run);
      }
      _runs.sort((a, b) => b.startedAt.compareTo(a.startedAt));
      if (sidecarIds == null && _syncedIds.isNotEmpty) {
        await _persistSyncedIds();
      }
      _noteColdLoad(rebuilt: false, files: fileById.length);
      notifyListeners();
      return;
    }

    // Slow path (self-heal / migration): read every run file, rebuild
    // `_summaries`, and persist the index so the next cold-start takes the fast
    // path. Read [_kColdLoadBatch] files at a time and keep only the resident
    // set the fast path would (newest [residentWindow] ∪ unsynced), so the
    // rebuild's peak is one batch over the window instead of every track in
    // the library. Holding the whole set "because the read was paid" kept it
    // for the session: about 2 MB per two-hour run measured, so a 1,000-run
    // import was ~2 GB on a phone, which iOS ends as a watchdog termination
    // (Sentry THREKIR-CLIENT-B is the kind of kill that leaves).
    // Authority order once the sidecar is unusable: the index's `synced` flag
    // (a cache of the same set, rewritten from `_syncedIds` on every mutation,
    // so it can only lag toward "unsynced"), then the legacy per-run flag.
    // `markSynced` stopped writing that per-run flag, so for a DAMAGED sidecar
    // it records nothing and reading it reports the whole library as unsynced —
    // a full re-upload of every track. Unlike `LocalRouteStore`, a damaged
    // sidecar here does not presume-synced: the two directions aren't
    // symmetric for runs. A redundant upload costs bandwidth; wrongly
    // presuming a run synced means it never drains, and a recorded run is the
    // only copy of something that happened.
    final indexSynced =
        index == null ? null : {for (final s in index) if (s.synced) s.id};
    final indexOwners = {
      for (final s in index ?? const <RunSummary>[])
        if (!_untagged(s)) s.id: s.createdByUserId!,
    };

    final summaries = <RunSummary>[];
    final resident = <Run>[];
    for (var i = 0; i < files.length; i += _kColdLoadBatch) {
      final batch = files.sublist(
          i, i + _kColdLoadBatch > files.length ? files.length : i + _kColdLoadBatch);
      final loaded =
          await Future.wait(batch.map(_readRunFile), eagerError: false);
      for (final entry in loaded) {
        if (entry == null) continue;
        final id = entry.run.id;
        if (sidecarIds != null) {
          if (sidecarIds.contains(id)) _syncedIds.add(id);
        } else if (indexSynced != null) {
          if (indexSynced.contains(id)) _syncedIds.add(id);
        } else if (!_syncedIdsSidecarDamaged && entry.synced) {
          // Migration path: no sidecar was ever written, so the legacy
          // per-file flag is the only record of sync state — and a real one.
          _syncedIds.add(id);
        }
        var summary =
            RunSummary.fromRun(entry.run, synced: _syncedIds.contains(id));
        final owner = entry.owner ?? indexOwners[id];
        if (_untagged(summary) && owner != null) {
          summary = summary.withOwner(owner);
        }
        summaries.add(summary);
        resident.add(entry.run);
      }
      _keepResident(resident);
    }

    _runs = resident;
    _summaries = summaries;
    _noteIndexOwners();
    _sortSummaries();
    // Repair the sidecar from whatever record we recovered — AFTER `_summaries`
    // exists. `_persistSyncedIds` prunes the set against `_summaries`, so
    // writing here while it was still empty cleared every recovered id and
    // durably persisted an empty sidecar: the whole library then read as
    // unsynced and re-uploaded its tracks on the next drain.
    if (sidecarIds == null && _syncedIds.isNotEmpty) {
      await _persistSyncedIds();
    }
    // Skip the write for a brand-new empty store (no runs AND no prior index).
    if (_runs.isNotEmpty || _indexFile.existsSync()) {
      await _persistIndex();
    }
    _noteColdLoad(rebuilt: true, files: files.length);
    notifyListeners();
  }

  /// What the last cold load did: whether it rebuilt the index from every run
  /// file, how many run files there were, and how many runs and track points
  /// it left in memory. Read by the launch trace (`launch_trace.dart`) so an
  /// iOS watchdog termination arrives with the size of the library it held.
  ({bool rebuilt, int files, int resident, int residentPoints})? coldLoad;

  void _noteColdLoad({required bool rebuilt, required int files}) {
    var points = 0;
    for (final r in _runs) {
      points += r.track.length;
    }
    coldLoad = (
      rebuilt: rebuilt,
      files: files,
      resident: _runs.length,
      residentPoints: points,
    );
  }

  /// Run files decoded at once by the cold-load rebuild. Bounds its peak
  /// memory to this many tracks over the resident set.
  static const int _kColdLoadBatch = 32;

  /// Prunes [runs] to the resident set, newest-first: the newest
  /// [residentWindow] by start ∪ every unsynced run not parked in [_blocked]
  /// — the fast path's rule, so both paths hold the same runs.
  void _keepResident(List<Run> runs) {
    runs.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    var newest = 0;
    runs.retainWhere((r) {
      if (newest < residentWindow) {
        newest++;
        return true;
      }
      return !_syncedIds.contains(r.id) &&
          !_blocked.containsKey(r.id) &&
          !_importQueue.contains(r.id);
    });
  }

  /// Extract a run id from its `<id>.json` file path. Run files are named for
  /// their (UUID) id, which never contains a path separator or `.json`.
  static String _runIdFromPath(String path) {
    final name = path.split('/').last;
    return name.endsWith('.json')
        ? name.substring(0, name.length - '.json'.length)
        : name;
  }

  /// Read the authoritative `synced_ids` sidecar. Null means "no usable set" —
  /// [_syncedIdsSidecarDamaged] separates a sidecar that was never written (a
  /// pre-sidecar install, where the legacy per-run flag IS the record) from one
  /// that exists but can't be read (where the per-run flag records nothing,
  /// because `markSynced` stopped writing it).
  bool _syncedIdsSidecarDamaged = false;

  Future<Set<String>?> _readSyncedIdsSidecar() async {
    _syncedIdsSidecarDamaged = false;
    final file = _syncedIdsFile;
    if (!file.existsSync()) return null;
    try {
      final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final ids = data['ids'];
      if (ids is List) return ids.whereType<String>().toSet();
      debugPrint('synced_ids sidecar has an unexpected shape');
    } catch (e) {
      debugPrint('Failed to read synced_ids sidecar: $e');
    }
    _syncedIdsSidecarDamaged = true;
    return null;
  }

  Future<_LoadedRun?> _readRunOf(String id) async {
    final file = _files.existing(id);
    return file == null ? null : _readRunFile(file);
  }

  Future<_LoadedRun?> _readRunFile(File file) async {
    try {
      final raw = await file.readAsString();
      final data = jsonDecode(raw) as Map<String, dynamic>;
      // Forward-migration hook: the `{run, synced}` envelope is v1 and
      // forward-compatible with the legacy unstamped (v0) shape, so the
      // read is a pass-through today. A future incompatible change bumps
      // kLocalStoreSchemaVersion and branches on this version.
      final version = localStoreRecordVersion(data);
      if (version > kLocalStoreSchemaVersion) {
        debugPrint(
            'local_run_store: ${file.path} has _v=$version (> $kLocalStoreSchemaVersion); reading known fields only');
      }
      final run =
          _withCanonicalRoute(Run.fromJson(data['run'] as Map<String, dynamic>));
      final owner = data[_ownerKey];
      return _LoadedRun(run, data['synced'] == true,
          owner is String && owner.isNotEmpty ? owner : null);
    } catch (e) {
      debugPrint('Failed to load run file ${file.path}: $e');
      return null;
    }
  }
}

/// The server's last refusal of a run's row, and when to ask again.
@immutable
class RunRefusal {
  const RunRefusal({
    required this.reason,
    required this.times,
    required this.until,
  });

  static const Duration firstWait = Duration(hours: 1);
  static const Duration longestWait = Duration(days: 1);

  factory RunRefusal.after(RunRefusal? last, String reason, DateTime now) {
    final times = last?.reason == reason ? last!.times + 1 : 1;
    final wait = firstWait * (1 << (times - 1).clamp(0, 5));
    return RunRefusal(
      reason: reason,
      times: times,
      until: now.add(wait > longestWait ? longestWait : wait).toUtc(),
    );
  }

  final String reason;
  final int times;
  final DateTime until;

  /// A wait further off than the longest one is a clock that was moved back,
  /// and holds nothing.
  bool holdsAt(DateTime now) =>
      now.isBefore(until) && until.difference(now) <= longestWait;

  Map<String, Object> toJson() => {
        'reason': reason,
        'times': times,
        'until': until.toIso8601String(),
      };

  static RunRefusal? fromJson(Object? json) {
    if (json is! Map) return null;
    final reason = json['reason'];
    final times = json['times'];
    final until = parseIsoStrictValue(json['until']);
    if (reason is! String || times is! int || times < 1 || until == null) {
      return null;
    }
    return RunRefusal(reason: reason, times: times, until: until);
  }
}

class _LoadedRun {
  final Run run;
  final bool synced;
  final String? owner;
  const _LoadedRun(this.run, this.synced, this.owner);
}

/// The run files of [runs], encoded in a `compute()` isolate like
/// [_encodeJson]. `Run.toJson` runs there too.
enum _OldCopy { keep, drop, replace }

List<String> _encodeRunFiles(List<Run> runs) => [
      for (final r in runs)
        jsonEncode({
          kLocalStoreVersionKey: kLocalStoreSchemaVersion,
          'run': r.toJson(),
          'synced': false,
        }),
    ];

/// jsonEncode hoisted to a top-level function so it can run in a `compute()`
/// isolate — the terminal `save` offloads the full-track encode off the UI
/// thread through this.
String _encodeJson(Object? json) => jsonEncode(json);

/// Append a single NDJSON record to the in-progress file. Open-
/// append-flush-close per call — durable across a crash mid-tick
/// because earlier lines have already been fsync'd. Persona-hunt
/// Round 3 finding Ultra #2.
Future<void> _appendInProgressLine(Map<String, dynamic> args) async {
  final path = args['path'] as String;
  final data = args['data'] as Map<String, dynamic>;
  final f = File(path);
  final cutShort = await _endsMidLine(f);
  // FileMode.writeOnlyAppend creates the file if missing.
  final sink = f.openWrite(mode: FileMode.writeOnlyAppend);
  try {
    // Joined to half a line, this record would be as unreadable as that one.
    if (cutShort) sink.writeln();
    sink.writeln(jsonEncode(data));
    await sink.flush();
  } finally {
    await sink.close();
  }
}

Future<bool> _endsMidLine(File file) async {
  if (!file.existsSync()) return false;
  final reader = await file.open();
  try {
    final length = await reader.length();
    if (length == 0) return false;
    await reader.setPosition(length - 1);
    return await reader.readByte() != 0x0A;
  } finally {
    await reader.close();
  }
}

/// Ends like the checkpoint's own name, which the walk over the run files
/// leaves out.
const String kSetAsideSuffix = '_in_progress.json';

List<File> setAsideIn(Directory runs) => !runs.existsSync()
    ? const []
    : (runs
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith(kSetAsideSuffix))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path)));

/// Who the checkpoint in [file] was started under, or null when it names
/// nobody. Reads the file alone, for the sweep that runs before any store has
/// loaded; the last header that is whole counts, as in [_readInProgress].
String? checkpointOwner(File file) {
  final lines = const LineSplitter()
      .convert(utf8.decode(file.readAsBytesSync(), allowMalformed: true));
  for (final line in lines.reversed) {
    final Object? record;
    try {
      record = jsonDecode(line);
    } on FormatException {
      continue;
    }
    final header = record is Map ? record['h'] ?? record['run'] : null;
    if (header is! Map) continue;
    final metadata = header['metadata'];
    final owner =
        metadata is Map ? metadata[MetadataKeys.createdByUserId] : null;
    return owner is String && owner.isNotEmpty ? owner : null;
  }
  return null;
}

/// Read the NDJSON in-progress file + reconstruct (header, waypoints).
/// Tolerates a trailing partial / corrupt line (mid-write crash).
/// Also handles the legacy single-blob shape (`{run: {...}, saved_at:
/// ...}`) for a user upgrading mid-run — first line parses as the
/// legacy envelope, the helper unwraps it.
Future<Map<String, dynamic>?> _readInProgress(String path) async {
  final file = File(path);
  if (!file.existsSync()) return null;
  final raw = utf8.decode(await file.readAsBytes(), allowMalformed: true);
  if (raw.isEmpty) return null;
  Map<String, dynamic>? header;
  final waypoints = <dynamic>[];
  String? lastRunId;
  for (final line in raw.split('\n')) {
    if (line.isEmpty) continue;
    try {
      final rec = jsonDecode(line) as Map<String, dynamic>;
      // Legacy single-blob envelope (user mid-upgrade)? The old
      // shape was {run: <Run.toJson>, saved_at: ...}. Unwrap to the
      // same (header, waypoints) split the NDJSON path produces.
      if (rec['run'] is Map<String, dynamic>) {
        final runMap = Map<String, dynamic>.from(
            rec['run'] as Map<String, dynamic>);
        final legacyTrack = runMap['track'] as List<dynamic>? ?? const [];
        runMap.remove('track');
        header = runMap;
        waypoints
          ..clear()
          ..addAll(legacyTrack);
        lastRunId = runMap['id'] as String?;
        continue;
      }
      // NDJSON chunk shape: {h: header, w: [waypoints]}.
      final h = rec['h'] as Map<String, dynamic>?;
      if (h != null) {
        header = h;
        lastRunId = h['id'] as String?;
      }
      final w = rec['w'] as List<dynamic>? ?? const [];
      if (rec['snap'] == true) {
        // A snap line resets the buffer — handles the "fresh file
        // after clear" case + any future explicit re-snap.
        waypoints.clear();
      }
      waypoints.addAll(w);
    } catch (_) {
      // Trailing partial line from a mid-write crash, or a corrupt
      // record. Skip and keep the prior reconstruction.
      continue;
    }
  }
  if (header == null) return null;
  return {
    'id': lastRunId,
    'header': header,
    'waypoints': waypoints,
  };
}

/// Whether the phone should read [run]'s track from the account again.
bool trackIsOutdated(Run run) =>
    run.metadata?[MetadataKeys.trackOutdated] == true;

/// Whether [run]'s track covers less than the run did: it ends before the
/// moving time alone would, or is over 3% shorter than the distance.
bool trackFallsShort(Run run) {
  final track = run.track;
  if (track.length < 2) return false;
  final end = track.last.timestamp;
  if (end != null &&
      end.isBefore(run.startedAt
          .add(run.duration)
          .subtract(const Duration(seconds: 5)))) {
    return true;
  }
  var metres = 0.0;
  for (var i = 1; i < track.length; i++) {
    metres += haversineMetres(track[i - 1].lat, track[i - 1].lng,
        track[i].lat, track[i].lng);
  }
  return metres < run.distanceMetres * 0.97;
}

/// Whether [pulled] differs from the synced [local] copy only in what the
/// server's climb backfill changes: `updated_at`, and a climb [local] already
/// shows. Then rewriting the file would change nothing the phone reads. The
/// copy keeps its older `server_updated_at`, so the next edit's swap misses
/// once and re-reads the row, as for any change made elsewhere.
bool pulledChangesOnlyClimb({required Run local, required Run pulled}) {
  if (local.id != pulled.id ||
      local.startedAt != pulled.startedAt ||
      local.source != pulled.source ||
      local.externalId != pulled.externalId) {
    return false;
  }
  if (pulled.track.isNotEmpty) return false;
  final lm = local.metadata ?? const <String, dynamic>{};
  final pm = pulled.metadata ?? const <String, dynamic>{};
  for (final key in const [MetadataKeys.trackUrl, MetadataKeys.hrSeriesUrl]) {
    if (lm[key] != pm[key]) return false;
  }
  final changed = changedRunFields(local, pulled)
    ..remove(RunEditField.metadata(MetadataKeys.elevationM));
  if (changed.isNotEmpty) return false;
  final shown = RunSummary.fromRun(local, synced: true).elevationM;
  final stated = pm[MetadataKeys.elevationM];
  return shown != null && stated is num && stated.toDouble() == shown;
}
