import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';

import 'local_run_store.dart';
import 'preferences.dart';

/// The owned server runs this device has never stored.
///
/// The Runs tab's delta pull keys on `metadata.last_modified_at`, a clock only
/// this app's [LocalRunStore] stamps. A row written by anything else — a web
/// manual entry, a Garmin or Strava import, a backup restore that carries the
/// archive's metadata — has no such stamp or an old one, so no delta pull ever
/// returns it; and the first-load pull is a single page. Membership is the
/// clock-free signal: an id the server says the caller owns that the device
/// does not hold is missing, whatever its timestamps say.
///
/// A queued remote delete is excluded: the device dropped that row on purpose
/// and the server copy is waiting to be deleted, not missing.
Set<String> planMissingRunIds({
  required Set<String> ownedIds,
  required Set<String> localIds,
  Set<String> pendingDeleteIds = const <String>{},
}) => ownedIds.difference(localIds).difference(pendingDeleteIds);

/// The synced local runs that may be activities the server's Strava repair
/// holds (decisions § 3018): Strava runs the server no longer lists as owned.
/// [isHeldKind] then decides on the full row; see [heldStravaCopy].
Set<String> planHeldCandidateIds({
  required Set<String> ownedIds,
  required Iterable<RunSummary> summaries,
  Set<String> pendingDeleteIds = const <String>{},
}) => {
      for (final s in summaries)
        if (s.synced &&
            s.source == RunSource.strava &&
            !ownedIds.contains(s.id) &&
            !pendingDeleteIds.contains(s.id))
          s.id,
    };

/// Whether [run] is the kind of row the repair moves out of `runs`: an
/// archive import whose Strava sport is not a run, walk or hike. Read off the
/// row the phone stored, so a run deleted elsewhere for any other reason is
/// left alone.
bool heldStravaCopy(Run run) {
  final meta = run.metadata;
  if (meta?[MetadataKeys.importedFrom] != 'strava') return false;
  final sport = meta?[MetadataKeys.stravaActivityType];
  if (sport is! String || sport.trim().isEmpty) return false;
  return classifyStravaActivity(sport).leftOut != null;
}

/// Remove the phone's own copies of activities the Strava repair holds.
///
/// The repair moved them out of `runs` on the server, and the server skips a
/// push of one, so a copy left here would show a ride as a run for good and
/// count it in every local total. Only a synced copy is removed, and nothing
/// is queued for the server: the row is already gone there. Returns how many.
Future<int> dropHeldStravaCopies(
  LocalRunStore store,
  Set<String> ownedIds,
) async {
  final candidates = planHeldCandidateIds(
    ownedIds: ownedIds,
    summaries: store.summaries,
    pendingDeleteIds: store.pendingRemoteDeleteIds,
  );
  if (candidates.isEmpty) return 0;
  final held = <String>[];
  for (final id in candidates) {
    final run = await store.runById(id);
    if (run != null && heldStravaCopy(run)) held.add(id);
  }
  if (held.isNotEmpty) await store.deleteMany(held);
  return held.length;
}

final Expando<Future<bool>> _changedPull = Expando('changed runs pull');

/// Bring every owned run changed on the server since the saved cursor into
/// [store], and move the cursor on. Returns whether it walked every owned row,
/// which it does with no cursor yet (first sign-in, or the upgrade off the old
/// device-clock watermark; decisions § 2118). Throws on a failed read.
///
/// Keyed on the server's own modification clock, so a run logged or edited on
/// web, by an import, a job or a connected assistant reaches the phone. One
/// pull at a time per store: Home's resume refresh and the Runs tab share it.
///
/// [mayApply] is asked once the rows are in: false (a run has started since)
/// saves nothing and leaves the cursor, so the next pull reads them again.
Future<bool> pullChangedRuns(
  ApiClient api,
  LocalRunStore store,
  Preferences preferences, {
  bool Function()? mayApply,
}) {
  final running = _changedPull[store];
  if (running != null) return running;
  late final Future<bool> pull;
  pull = _pullChangedRuns(api, store, preferences, mayApply).whenComplete(() {
    if (identical(_changedPull[store], pull)) _changedPull[store] = null;
  });
  return _changedPull[store] = pull;
}

Future<bool> _pullChangedRuns(
  ApiClient api,
  LocalRunStore store,
  Preferences preferences,
  bool Function()? mayApply,
) async {
  final userId = api.userId;
  final since = preferences.runsSyncCursor;
  final delta = await api.getRunsModifiedSince(since);
  // A sign-out or account switch during the read would otherwise write the
  // previous account's rows into the next one's store.
  if (api.userId != userId) return false;
  if (mayApply != null && !mayApply()) return false;
  // A delete queued while the rows were in flight must win, as in the
  // reconcile below.
  final pending = store.pendingRemoteDeleteIds;
  await store.saveManyFromRemote([
    for (final r in delta.runs)
      if (!pending.contains(r.id)) r,
  ]);
  final cursor = delta.cursor;
  if (cursor != null) await preferences.setRunsSyncCursor(cursor);
  return since == null;
}

/// Fetch every owned run [store] lacks and fold it in through
/// [LocalRunStore.saveManyFromRemote], after dropping the copies of held
/// Strava activities ([dropHeldStravaCopies]). Returns how many rows landed.
///
/// One ids-only walk of the owned set, then full rows only for the gap, so a
/// device already in step pays one light read. Throws on a failed read; the
/// caller decides how loudly to report it.
Future<int> pullMissingRuns(ApiClient api, LocalRunStore store) async {
  final userId = api.userId;
  if (userId == null || userId.isEmpty) return 0;
  final owned = await api.fetchOwnedRunIds();
  // A sign-out or account switch during the read would otherwise judge the
  // previous account's runs against the next one's ids.
  if (api.userId != userId) return 0;
  await dropHeldStravaCopies(store, owned);
  final missing = planMissingRunIds(
    ownedIds: owned,
    localIds: store.knownIds,
    pendingDeleteIds: store.pendingRemoteDeleteIds,
  );
  if (missing.isEmpty) return 0;
  final runs = await api.getRunsByIds(missing);
  // A sign-out or account switch during the reads would otherwise write the
  // previous account's rows into the next one's store.
  if (api.userId != userId) return 0;
  // Re-read: a delete queued while the rows were in flight must win.
  final pending = store.pendingRemoteDeleteIds;
  final fresh = [
    for (final r in runs)
      if (!pending.contains(r.id)) r,
  ];
  await store.saveManyFromRemote(fresh);
  return fresh.length;
}
