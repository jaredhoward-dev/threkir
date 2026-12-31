import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:api_client/api_client.dart';
import 'package:archive/archive.dart';
import 'package:archive/archive_io.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'cross_source_dedup.dart' show KnownEfforts;
import 'import_refusal.dart';
import 'imported_run_id.dart';
import 'legacy_route_id.dart' show canonicalRouteId;
import 'local_food_store.dart';
import 'loggable_message.dart';
import 'local_gym_store.dart';
import 'local_route_store.dart';
import 'local_run_store.dart';
import 'offline_sync_store.dart'
    show
        AccountMark,
        SyncState,
        SyncStateWire,
        parseServerTimestamp,
        storedClockOrEpoch;
import 'restore_columns.dart';
import 'restore_warning.dart';
import 'row_file.dart';
import 'zip_member.dart';

export 'restore_warning.dart' show RestoreWarning, RestoreWarningKind;

/// Profile columns a restore never writes (mirrors web's
/// `SERVER_MANAGED_PROFILE_FIELDS`).
///
/// `subscription_tier` / `subscription_at` are managed by the RevenueCat
/// webhook and `parkrun_number` is bound to the live integration row; the
/// 20260718_001 INSERT WITH CHECK + 20260624_001 UPDATE trigger reject them for
/// a client, so stripping them lets the rest of the profile restore.
///
/// `handle` is a public identity claimed through `set_my_handle`
/// (20270424000002), which is SECURITY DEFINER precisely so the format and the
/// case-insensitive uniqueness are enforced and the caller is told which of the
/// two it failed. Upserting the column directly answers neither: into a
/// DIFFERENT account it always collides with `user_profiles_handle_lower_key`,
/// into a FRESH one it silently re-claims a name the deleted account released,
/// and either way it arrives as a 23505 that fails the whole profile row.
///
/// Every consent and its stamp: consent is
/// given in the app, never restored from a file. `lock_consent_columns`
/// refuses a changed coach / AI stamp and any non-null health stamp (42501),
/// which failed the whole row, and an archive whose health stamp was null went
/// through as a withdrawal, erasing the account's health data (decisions §
/// 2514, § 2542); a null age or terms stamp would close the Art 8 write gate on
/// every run the same restore then inserts. And the other server-owned
/// columns, read-only to a client, which failed the row the same way.
const Set<String> kNeverRestoredProfileColumns = {
  'subscription_tier',
  'subscription_at',
  'parkrun_number',
  'handle',
  'health_data_consent_at',
  'coach_consent_at',
  'ai_disclosure_version',
  'age_confirmed_at',
  'terms_accepted_at',
  'billing_issue_at',
  'tier_updated_event_ts',
  'shadow_hidden',
};

/// Profile columns that are Art 9 health data, restored only into an account
/// with health-data consent (decisions § 2542). `date_of_birth` is not among
/// them: the column is the child-safety age record (§ 718).
const Set<String> kHealthConsentProfileColumns = {'height_cm', 'gender'};

/// The archived profile row as it may be restored: without
/// [kNeverRestoredProfileColumns], and without [kHealthConsentProfileColumns]
/// unless the account has health-data consent.
@visibleForTesting
Map<String, dynamic> restorableProfile(
  Map<String, dynamic> row, {
  required bool consented,
}) {
  final out = Map<String, dynamic>.from(row);
  for (final key in kNeverRestoredProfileColumns) {
    out.remove(key);
  }
  if (!consented) {
    for (final key in kHealthConsentProfileColumns) {
      out.remove(key);
    }
  }
  return out;
}

/// The archived settings bag as it may be restored: without its
/// consent-gated values unless the account has health-data consent (decisions
/// § 2542). The database refuses a weight without consent, and that one key
/// used to fail the whole bag. Mirrors web's `restoreOrchestrate`.
@visibleForTesting
Map<String, dynamic> restorablePrefs(
  Map<String, dynamic> prefs, {
  required bool consented,
}) =>
    consented ? prefs : (withoutHealthConsentPrefs(prefs) ?? prefs);

/// A member name with `/` as its only separator. The zip format asks for `/`,
/// but some Windows tools write `\\` when a backup is unpacked and zipped
/// again, which turns `tracks/<id>.json.gz` into one flat name no lookup finds.
String _slashed(String name) => name.replaceAll('\\', '/');

/// The folder a backup sits in: `''` at the root, `name/` one level down, or
/// null when [names] hold no manifest. Unpacking a backup and zipping the
/// folder again puts every member one folder down; `__MACOSX` is where a Mac
/// keeps its own copies of file attributes. Web's `backupRoot` in
/// `backup_reader.ts` applies the same rule.
@visibleForTesting
String? backupRoot(Iterable<String> names) {
  if (names.contains('manifest.json')) return '';
  final nested = names
      .where((n) =>
          !n.startsWith('__MACOSX/') &&
          RegExp(r'^[^/]+/manifest\.json$').hasMatch(n))
      .toList();
  return nested.length == 1
      ? nested.single
          .substring(0, nested.single.length - 'manifest.json'.length)
      : null;
}

/// The `creator` the GPX-only download's writers have put on each file: the
/// first until the download gained its manifest, the second since.
const _gpxDownloadCreators = {'Runonward', 'Threkir'};

final _gpxDownloadMember = RegExp(
  r'^(?:[^/]+/)?runs/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\.gpx$',
  caseSensitive: false,
);

/// The largest `runs/<id>.gpx` the probe will open, by the size the zip
/// declares, and how much of it the probe reads: the root element opens the
/// file. The zip library inflates a member whole, so the declared size is
/// what bounds the memory. Web's `GPX_PROBE_MAX_MEMBER_BYTES` and
/// `GPX_PROBE_HEAD_BYTES` in `backup_reader.ts` are the same figures.
@visibleForTesting
const kGpxProbeMaxMemberBytes = 16 * 1024 * 1024;
@visibleForTesting
const kGpxProbeHeadBytes = 4096;

final _gpxRootOpen = RegExp(r'<gpx\b');
final _gpxCreator = RegExp(r'\screator="([^"]*)"');

/// The `creator` on the root element of the GPX that [head] opens, or null.
/// Reads the first `<gpx` only and stops at its `>`, so a file of many
/// unclosed `<gpx ` costs one pass. Web's `gpxCreatorIn` applies the same
/// rule.
@visibleForTesting
String? gpxCreatorIn(String head) {
  final open = _gpxRootOpen.firstMatch(head);
  if (open == null) return null;
  final close = head.indexOf('>', open.start);
  if (close < 0) return null;
  return _gpxCreator
      .firstMatch(head.substring(open.start, close + 1))
      ?.group(1);
}

/// Whether [archive] is a GPX-only download written before it carried a
/// `manifest.json`: a `runs/<run id>.gpx` member whose own `creator` is this
/// app's. A member too large to open is not recognised, never an error: the
/// zip is then whatever it was before this probe existed. Web's
/// `isManifestlessGpxDownload` in `backup_reader.ts` applies the same rule.
@visibleForTesting
bool isManifestlessGpxDownload(Archive archive) {
  for (final file in archive.files) {
    if (!file.isFile || !_gpxDownloadMember.hasMatch(_slashed(file.name))) {
      continue;
    }
    final Uint8List? bytes;
    try {
      bytes = readZipMember(file, maxBytes: kGpxProbeMaxMemberBytes);
    } on ZipMemberTooLarge {
      return false;
    }
    if (bytes == null) return false;
    final head = bytes.length > kGpxProbeHeadBytes
        ? Uint8List.sublistView(bytes, 0, kGpxProbeHeadBytes)
        : bytes;
    final creator = gpxCreatorIn(utf8.decode(head, allowMalformed: true));
    return creator != null && _gpxDownloadCreators.contains(creator);
  }
  return false;
}

/// A member's bytes, none when the archive holds nothing for it.
Uint8List _bytesOf(ArchiveFile file) =>
    readZipMember(file, maxBytes: kMaxBackupMemberBytes) ?? Uint8List(0);

final _membersByBackupPath = Expando<Map<String, ArchiveFile>>();

/// The file members of [archive] by their path inside the backup: `/` as the
/// only separator, read from the folder the manifest sits in ([backupRoot]).
/// The first of two members that fold to one name wins and folder entries are
/// left out. Nothing else is folded: case and `..` segments match only as
/// written.
Map<String, ArchiveFile> _members(Archive archive) {
  var members = _membersByBackupPath[archive];
  if (members == null) {
    final slashed = <String, ArchiveFile>{};
    for (final f in archive.files) {
      if (f.isFile) slashed.putIfAbsent(_slashed(f.name), () => f);
    }
    final root = backupRoot(slashed.keys) ?? '';
    members = root.isEmpty
        ? slashed
        : {
            for (final e in slashed.entries)
              if (e.key.startsWith(root)) e.key.substring(root.length): e.value,
          };
    _membersByBackupPath[archive] = members;
  }
  return members;
}

/// The file member of [archive] at [path], whichever separator either is
/// written with.
ArchiveFile? _member(Archive archive, String path) =>
    _members(archive)[_slashed(path)];

/// Whether an archive carries anything a restore leaves out without
/// health-data consent.
@visibleForTesting
bool holdsHealthData(
    Archive archive, Object? profile, List<Object?> food) {
  final row = profile is Map ? profile['profile'] : null;
  final prefs = profile is Map ? profile['settings_prefs'] : null;
  return food.isNotEmpty ||
      _members(archive).keys.any((n) => n.startsWith('hr/')) ||
      (row is Map &&
          kHealthConsentProfileColumns.any((c) => row[c] != null)) ||
      (prefs is Map &&
          withoutHealthConsentPrefs(Map<String, dynamic>.from(prefs)) != null);
}

/// Whether the account a restore writes into has health-data consent. Null
/// when it could not be read: the gated values are left out as for a no,
/// rather than failing the bag, and the runner is told which it was.
Future<bool?> _restoreTargetConsented(ApiClient api) async {
  try {
    return await api.fetchHealthDataConsented();
  } catch (e) {
    debugPrint('restore: health consent read failed: ${loggableMessage('$e')}');
    return null;
  }
}

/// Full round-trip backup and restore for the signed-in user's data.
/// See [docs/ops/backup_restore.md](../../../docs/ops/backup_restore.md) for the
/// archive layout. Format is identical to the web side — a backup made
/// on either surface restores cleanly on the other.
///
/// `createBackup` and the online `restore` path require an authenticated
/// `ApiClient`. The offline `_restoreOffline` path reads the archive
/// into a `LocalRunStore` only — no Supabase, no network — so the
/// constructor accepts `api: null` to support that "I just installed
/// the app and want my old runs back" workflow on a release build that
/// hasn't configured Supabase credentials yet. The screen layer
/// (`settings_screen._restoreBackup`) only requires `runStore` for the
/// offline branch; it picks `api`-less mode when `api` is null.
class BackupService {
  BackupService({this.api})
      : _client = api == null ? null : _maybeClient();

  /// Try to grab `Supabase.instance.client` without throwing when
  /// Supabase wasn't initialized. Release builds without
  /// `--dart-define=SUPABASE_URL=...` skip the `Supabase.initialize`
  /// call entirely; constructing this service must still succeed so
  /// the offline-restore path can run.
  static SupabaseClient? _maybeClient() {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  final ApiClient? api;
  final SupabaseClient? _client;

  static const _format = 'run-app-backup';

  /// Set in the manifest of a backup that holds every gym workout there was
  /// on the day it was made. No restore acts on it (decisions § 3454).
  static const _gymCompleteKey = 'gym_history_complete';

  /// The manifest `format` of the GPX-only download the export worker builds:
  /// a GPX file per run and no copy to restore.
  static const _gpxDownloadFormat = 'threkir-gpx';
  static const _version = 1;

  /// Bounded concurrency for parallel track downloads. Six is empirical:
  /// enough to amortize per-request latency on cellular, low enough that
  /// peak in-flight memory is small (6 × ~50 KB gzipped tracks ≈ 300 KB)
  /// and a typical phone's connection pool isn't saturated.
  static const _kTrackDownloadConcurrency = 6;

  /// Build the ON-DEVICE `.zip` archive and write it to [outputFile].
  ///
  /// This writer is NOT the Art 20 export. It carries runs, routes,
  /// profile, preferences, gym and food logs — everything a restore
  /// needs — but not the account-record set (messages, orders,
  /// integrations, safety contacts, moderation history) that the
  /// server export bundles. Since decisions.md § 724 the server export
  /// is a queued job the surface orchestrates directly, so this class
  /// no longer reaches for it and can no longer demote one to the other
  /// without the subject being told which archive they got.
  ///
  /// Tracks are archived in their raw gzipped form — the same bytes
  /// that live in the `runs` Storage bucket — so restore can upload
  /// them verbatim without re-encoding.
  ///
  /// **Streaming + parallel:** rather than buffering the whole archive
  /// in memory before encoding (which OOMs on phones at ~2 000 runs),
  /// this opens a `ZipFileEncoder` writing incrementally to disk and
  /// downloads tracks in bounded-concurrency batches. Each track is
  /// added to the encoder as soon as it lands and its in-memory copy
  /// is dropped. Peak heap is roughly
  /// `_kTrackDownloadConcurrency × average-track-size`, regardless of
  /// total run count. See [decisions.md § 66](../../../docs/architecture/decisions.md#66-backup-zip-writes-stream-to-disk-and-download-tracks-in-bounded-batches).
  ///
  /// Pass [runStore] so runs that have not drained yet — the drain is in
  /// backoff, a track upload failed, the user has been offline — are archived
  /// from the device. They exist ONLY in `<appDocs>/runs/<id>.json`; without
  /// this the archive is a backup of the cloud, not of the phone, and a
  /// wipe-and-restore silently loses whatever hadn't synced.
  Future<BackupOutcome> createBackup({
    required File outputFile,
    LocalRunStore? runStore,
    LocalGymStore? gymStore,
    LocalFoodStore? foodStore,
    void Function(BackupProgress)? onProgress,
  }) async {
    final api = this.api;
    final client = _client;
    if (api == null || client == null) {
      throw Exception('Backup unavailable — Supabase is not configured.');
    }
    final userId = api.userId;
    if (userId == null) throw Exception('Not authenticated');

    final localOnly = await runsOnlyHere(runStore);

    onProgress?.call(const BackupProgress.stage('runs'));
    final runs = await api.fetchRunRowsRaw();

    onProgress?.call(const BackupProgress.stage('routes'));
    final routes = await api.fetchRouteRowsRaw();

    onProgress?.call(const BackupProgress.stage('profile'));
    // Self-read via RPC — sensitive columns are column-level revoked from
    // direct SELECT (migration 20260707_001).
    final profile = ApiClient.profileRowFrom(
        await client.rpc('get_my_profile', params: const {}, get: true));
    final userSettings = await client
        .from('user_settings')
        .select('prefs')
        .eq('user_id', userId)
        .maybeSingle();

    // Strip user_id so the archive is re-homeable (restore stamps the
    // new owner's uid).
    final serverIds = {for (final r in runs) r['id'] as String};
    final runsOut = runs.map((r) {
      final copy = Map<String, dynamic>.from(r);
      copy.remove('user_id');
      return copy;
    }).toList();
    final localTracks = <String, Uint8List>{};
    for (final run in localOnly) {
      if (serverIds.contains(run.id)) continue;
      runsOut.add(rawRunRowForBackup(run));
      // A restore uploads what the archive holds.
      if (run.track.isEmpty ||
          run.metadata?[cm.MetadataKeys.trackHeldBack] == true) {
        continue;
      }
      localTracks[run.id] =
          Uint8List.fromList(ApiClient.encodeTrackBlob(run.track));
    }
    // Imported runs still waiting to upload exist only here, and may be a
    // whole history: each is read from disk again when its track is written,
    // rather than held for the length of the backup (decisions § 3019).
    final queuedTracks = <String, Future<Uint8List?> Function()>{};
    for (final id in runStore?.queuedImportIds ?? const <String>[]) {
      if (serverIds.contains(id) || localTracks.containsKey(id)) continue;
      final run = await runStore!.runById(id);
      if (run == null) continue;
      runsOut.add(rawRunRowForBackup(run));
      if (run.track.isEmpty) continue;
      queuedTracks[id] = () async {
        final again = await runStore.runById(id);
        if (again == null || again.track.isEmpty) return null;
        return Uint8List.fromList(ApiClient.encodeTrackBlob(again.track));
      };
    }
    final routesOut = routes.map((r) {
      final copy = Map<String, dynamic>.from(r);
      copy.remove('user_id');
      return copy;
    }).toList();

    final runsWithTracks = runs
        .where((r) =>
            r['track_url'] is String &&
            (r['track_url'] as String).isNotEmpty)
        .toList();

    final runsWithHrSeries = runs
        .where((r) =>
            r['hr_series_url'] is String &&
            (r['hr_series_url'] as String).isNotEmpty)
        .toList();

    final waitingHr = await waitingHeartRate(
      runStore,
      consented: mayArchiveHeartRate(
          profile: profile, userId: userId, signedInAs: api.userId),
      archived: {for (final r in runsOut) r['id'] as String},
      onServer: {for (final r in runsWithHrSeries) r['id'] as String},
    );

    final prefsRow = userSettings;
    final settingsPrefs =
        (prefsRow != null && prefsRow['prefs'] is Map)
            ? Map<String, dynamic>.from(prefsRow['prefs'] as Map)
            : const <String, dynamic>{};
    final incomplete = <String>[];
    Future<List<Map<String, dynamic>>> logRows(
        String section, Future<List<Map<String, dynamic>>> Function() read) async {
      try {
        return await read();
      } catch (e) {
        debugPrint('backup: $section unread: ${loggableMessage('$e')}');
        incomplete.add(section);
        return [];
      }
    }

    final gym = await logRows('gym_workouts', api.fetchGymWorkoutRowsRaw);
    final gymSets = await logRows('gym_sets', api.fetchGymSetRowsRaw);
    final food = await logRows('food_log', api.fetchFoodLogRowsRaw);
    _layPendingGym(gym, gymSets, gymStore);
    _layPendingFood(food, foodStore);

    final written = await writeBackupZipStreaming(
      outputFile: outputFile,
      runsOut: runsOut,
      routesOut: routesOut,
      profile: profile,
      settingsPrefs: settingsPrefs,
      userId: userId,
      exportedFrom: 'mobile_android',
      runsWithTracks: runsWithTracks,
      runsWithHrSeries: runsWithHrSeries,
      localTracks: localTracks,
      queuedTracks: queuedTracks,
      waitingHrSeries: waitingHr,
      gymWorkoutsOut: gym,
      gymSetsOut: gymSets,
      foodLogOut: food,
      incompleteSections: incomplete,
      gymHistoryComplete: gymStore != null &&
          !incomplete.contains('gym_workouts') &&
          !incomplete.contains('gym_sets'),
      fetchTrackBytes: (path) => api.downloadTrackBytes(path),
      concurrency: _kTrackDownloadConcurrency,
      onProgress: onProgress,
    );
    return BackupOutcome(written.file, local: written);
  }

  /// Whether [userId]'s backup may carry the heart rate waiting on this phone:
  /// [profile], the row read for it, records consent, and that account is
  /// still the one signed in.
  @visibleForTesting
  static bool mayArchiveHeartRate({
    required Map<String, dynamic>? profile,
    required String userId,
    required String? signedInAs,
  }) =>
      signedInAs == userId && profile?['health_data_consent_at'] != null;

  /// The heart-rate series still waiting on this phone (decisions § 3174) for
  /// the runs in the archive, each read when it is written. The server holds a
  /// series only with health-data consent, and so does the archive: on a
  /// recorded no these are left out, as the next upload deletes them.
  /// [onServer] are the runs whose series comes down from Storage.
  @visibleForTesting
  static Future<Map<String, Future<Uint8List?> Function()>> waitingHeartRate(
    LocalRunStore? store, {
    required bool consented,
    required Set<String> archived,
    required Set<String> onServer,
  }) async {
    if (store == null || !consented) return const {};
    return {
      for (final id in store.waitingHeartRateIds)
        if (archived.contains(id) && !onServer.contains(id))
          id: () => store.readImportedHeartRate(id),
    };
  }

  /// The runs that are on this phone and not on the server: waiting to sync,
  /// or refused by it (a trace too large to store, say). The refused ones are
  /// not in `unsyncedRuns`, and no other copy of them exists.
  @visibleForTesting
  static Future<List<cm.Run>> runsOnlyHere(LocalRunStore? store) async {
    if (store == null) return const [];
    final out = [...store.unsyncedRuns];
    final held = {for (final r in out) r.id};
    for (final r in store.runsHeldByDelete) {
      if (held.add(r.id)) out.add(r);
    }
    for (final id in store.blockedRuns.keys) {
      if (held.contains(id)) continue;
      final run = await store.runById(id);
      if (run != null) out.add(run);
    }
    return out;
  }

  /// Lay the gym workouts the phone has not sent yet over the server's rows.
  static void _layPendingGym(
    List<Map<String, dynamic>> workouts,
    List<Map<String, dynamic>> sets,
    LocalGymStore? store,
  ) {
    for (final w in store?.workouts ?? const <StoredGymWorkout>[]) {
      if (w.syncState == SyncState.synced) continue;
      workouts.removeWhere((r) => r['id'] == w.id);
      sets.removeWhere((r) => r['workout_id'] == w.id);
      workouts.add(Map<String, dynamic>.from(w.row)..remove('user_id'));
      for (final (i, set) in w.sets.indexed) {
        sets.add({...set, 'workout_id': w.id, 'set_index': i});
      }
    }
    for (final r in workouts) {
      r.remove('user_id');
    }
  }

  static void _layPendingFood(
      List<Map<String, dynamic>> rows, LocalFoodStore? store) {
    for (final f in store?.backupRecords ?? const <Map<String, dynamic>>[]) {
      if (f['sync_state'] == SyncState.synced.wire) continue;
      final row = Map<String, dynamic>.from(f['row'] as Map);
      rows.removeWhere((r) => r['id'] == row['id']);
      rows.add(row);
    }
    for (final r in rows) {
      r.remove('user_id');
    }
  }

  /// Pure(-ish) writer extracted from [createBackup] so the streaming
  /// + parallel-download contract is testable without booting an
  /// `ApiClient` / Supabase. The caller hands us already-fetched run
  /// + route + profile data and a `fetchTrackBytes` callback that
  /// returns the gzipped bytes for a given storage path. The writer
  /// owns the `ZipFileEncoder` lifecycle, the bounded-concurrency
  /// download loop, and the manifest.
  ///
  /// Returns what it managed to write. A blob whose download failed is
  /// skipped rather than aborting the archive, so the returned summary — and
  /// the manifest's `complete` / `incomplete` fields — are the only record
  /// that the file is short of what was asked for.
  @visibleForTesting
  static Future<LocalArchiveSummary> writeBackupZipStreaming({
    required File outputFile,
    required List<Map<String, dynamic>> runsOut,
    required List<Map<String, dynamic>> routesOut,
    required Map<String, dynamic>? profile,
    required Map<String, dynamic> settingsPrefs,
    required String userId,
    required String exportedFrom,
    required List<Map<String, dynamic>> runsWithTracks,
    required Future<Uint8List> Function(String path) fetchTrackBytes,
    List<Map<String, dynamic>> runsWithHrSeries = const [],
    /// Gzipped track blobs for runs that exist only on this device, keyed by
    /// run id. Server-backed tracks come down through [fetchTrackBytes]; these
    /// were never uploaded, so the caller hands the bytes over directly.
    Map<String, Uint8List> localTracks = const {},
    /// Tracks of runs only on this device that are read one at a time as they
    /// are written. Null means the run's track could not be read.
    Map<String, Future<Uint8List?> Function()> queuedTracks = const {},
    /// Heart-rate series that are only on this device, read as
    /// [queuedTracks] are.
    Map<String, Future<Uint8List?> Function()> waitingHrSeries = const {},
    List<Map<String, dynamic>> gymWorkoutsOut = const [],
    List<Map<String, dynamic>> gymSetsOut = const [],
    List<Map<String, dynamic>> foodLogOut = const [],
    /// Sections the caller already knows it could not read whole.
    List<String> incompleteSections = const [],
    bool gymHistoryComplete = false,
    int concurrency = _kTrackDownloadConcurrency,
    void Function(BackupProgress)? onProgress,
  }) async {
    if (concurrency < 1) {
      throw ArgumentError.value(
          concurrency, 'concurrency', 'must be >= 1');
    }
    if (outputFile.existsSync()) outputFile.deleteSync();

    final encoder = ZipFileEncoder();
    encoder.create(outputFile.path);
    var tracksAdded = 0;
    LocalArchiveSummary? summary;
    try {
      // JSON metadata first — small + cheap.
      _writeJsonEntry(encoder, 'runs.json', runsOut);
      _writeJsonEntry(encoder, 'routes.json', routesOut);
      if (gymWorkoutsOut.isNotEmpty) {
        _writeJsonEntry(encoder, 'gym_workouts.json', gymWorkoutsOut);
      }
      if (gymSetsOut.isNotEmpty) {
        _writeJsonEntry(encoder, 'gym_sets.json', gymSetsOut);
      }
      if (foodLogOut.isNotEmpty) {
        _writeJsonEntry(encoder, 'food_log.json', foodLogOut);
      }
      _writeJsonEntry(encoder, 'profile.json', {
        'profile': profile == null ? null : _withoutKeyMap(profile, 'id'),
        'settings_prefs': settingsPrefs,
      });

      onProgress?.call(BackupProgress.tracks(0, runsWithTracks.length));
      // Parallel download in bounded batches. Each batch's bytes are
      // written to the encoder + dropped before the next batch fires,
      // so peak heap is O(concurrency × avg-track-size) regardless of
      // total run count.
      for (var i = 0; i < runsWithTracks.length; i += concurrency) {
        final batch = runsWithTracks
            .skip(i)
            .take(concurrency)
            .toList(growable: false);
        final pulls = await Future.wait(
          batch.map((r) async {
            final url = r['track_url'] as String;
            final id = r['id'] as String;
            try {
              final bytes = await fetchTrackBytes(url);
              return (id, bytes);
            } catch (e) {
              debugPrint('track download failed $id: ${loggableMessage('$e')}');
              return null;
            }
          }),
          eagerError: false,
        );
        for (final result in pulls) {
          if (result == null) continue;
          final (id, bytes) = result;
          encoder.addArchiveFile(
            ArchiveFile.bytes('tracks/$id.json.gz', bytes),
          );
          tracksAdded++;
        }
        onProgress?.call(BackupProgress.tracks(
          (i + batch.length).clamp(0, runsWithTracks.length),
          runsWithTracks.length,
        ));
      }

      for (final entry in localTracks.entries) {
        encoder.addArchiveFile(
          ArchiveFile.bytes('tracks/${entry.key}.json.gz', entry.value),
        );
        tracksAdded++;
      }
      for (final entry in queuedTracks.entries) {
        final Uint8List? bytes;
        try {
          bytes = await entry.value();
        } catch (e) {
          debugPrint('queued track unread ${entry.key}: ${loggableMessage('$e')}');
          continue;
        }
        if (bytes == null) continue;
        encoder.addArchiveFile(
          ArchiveFile.bytes('tracks/${entry.key}.json.gz', bytes),
        );
        tracksAdded++;
      }

      // HR sidecars (indoor/treadmill runs, decisions §116). Same gzipped
      // bytes that live in Storage, archived verbatim under `hr/` so restore
      // can re-home them. Same bounded-concurrency shape as the track loop.
      var hrAdded = 0;
      for (var i = 0; i < runsWithHrSeries.length; i += concurrency) {
        final batch =
            runsWithHrSeries.skip(i).take(concurrency).toList(growable: false);
        final pulls = await Future.wait(
          batch.map((r) async {
            final url = r['hr_series_url'] as String;
            final id = r['id'] as String;
            try {
              return (id, await fetchTrackBytes(url));
            } catch (e) {
              debugPrint('hr-series download failed $id: ${loggableMessage('$e')}');
              return null;
            }
          }),
          eagerError: false,
        );
        for (final result in pulls) {
          if (result == null) continue;
          final (id, bytes) = result;
          encoder.addArchiveFile(ArchiveFile.bytes('hr/$id.hr.json.gz', bytes));
          hrAdded++;
        }
      }

      for (final entry in waitingHrSeries.entries) {
        final Uint8List? bytes;
        try {
          bytes = await entry.value();
        } catch (e) {
          debugPrint(
              'waiting hr-series unread ${entry.key}: ${loggableMessage('$e')}');
          continue;
        }
        if (bytes == null) continue;
        encoder.addArchiveFile(
            ArchiveFile.bytes('hr/${entry.key}.hr.json.gz', bytes));
        hrAdded++;
      }

      // Every blob the caller asked for versus what actually landed. The
      // per-blob catch above keeps one dead download from sinking the
      // archive, which is the right trade — but it is also the only way a
      // local archive can now come up short, so the shortfall has to leave
      // this function rather than stop at a `debugPrint`.
      final tracksWanted =
          runsWithTracks.length + localTracks.length + queuedTracks.length;
      final hrWanted = runsWithHrSeries.length + waitingHrSeries.length;
      final blobsWanted = tracksWanted + hrWanted;
      final blobsWritten = tracksAdded + hrAdded;
      // Section identifiers, sorted, matching the Go writer's manifest
      // vocabulary (`BuildBackupZip` in dataexport/server.go) so one reader
      // understands an archive from any writer.
      final incomplete = <String>[
        if (hrAdded < hrWanted) 'hr_series',
        if (tracksAdded < tracksWanted) 'tracks',
        ...incompleteSections,
      ]..sort();

      _writeJsonEntry(encoder, 'manifest.json', {
        'format': _format,
        'version': _version,
        'exported_at': DateTime.now().toUtc().toIso8601String(),
        'exported_by_user_id': userId,
        'exported_from': exportedFrom,
        'counts': {
          'runs': runsOut.length,
          'routes': routesOut.length,
          'goals': 0,
          'tracks': tracksAdded,
          'hr_series': hrAdded,
          'gym_workouts': gymWorkoutsOut.length,
          'food_log': foodLogOut.length,
        },
        'complete': incomplete.isEmpty,
        'incomplete': incomplete,
        // Said only when it is known; a reader takes its absence as unknown.
        if (gymHistoryComplete) _gymCompleteKey: true,
      });

      onProgress?.call(const BackupProgress.stage('writing'));
      summary = LocalArchiveSummary(
        outputFile,
        incomplete: incomplete,
        blobsWanted: blobsWanted,
        blobsWritten: blobsWritten,
      );
    } finally {
      await encoder.close();
    }
    onProgress?.call(const BackupProgress.done());
    return summary;
  }

  /// Read [zipFile] and restore its contents.
  ///
  /// Two modes:
  ///
  /// * **Online** — the user is signed in. Runs + routes + profile are
  ///   upserted directly to Supabase; track blobs are re-homed to the
  ///   signed-in user's Storage bucket. This is the normal path.
  /// * **Offline-first** — no session, but a [runStore] and/or
  ///   [routeStore] are supplied. Data is hydrated into the local
  ///   stores marked as not-yet-synced; `SyncService` takes over the
  ///   upload once the user signs in. Profile + settings are skipped
  ///   with a warning — those keys don't apply to an anonymous user.
  ///
  /// Additive either way — never deletes existing data. [generateNewIds]
  /// applies to the offline mode only; signed in, the manifest says whether
  /// the rows need new ids.
  Future<RestoreResult> restore({
    required File zipFile,
    bool generateNewIds = false,
    LocalRunStore? runStore,
    LocalRouteStore? routeStore,
    LocalGymStore? gymStore,
    LocalFoodStore? foodStore,
    void Function(RestoreProgress)? onProgress,
  }) async {
    // `api == null` happens on a release build that wasn't given
    // SUPABASE_URL/ANON_KEY at compile time — the offline restore
    // path is the only one we can drive in that case. `api != null`
    // but `userId == null` is the "have credentials, not signed in"
    // case, which also routes through offline.
    final api = this.api;
    final offline = api == null || api.userId == null;

    if (offline &&
        runStore == null &&
        routeStore == null &&
        gymStore == null &&
        foodStore == null) {
      throw Exception(
        'Sign in first, or pass a local store to restore offline.',
      );
    }

    onProgress?.call(const RestoreProgress.stage('reading'));
    // Stream-decode from disk rather than `zipFile.readAsBytes()`. For
    // a multi-hundred-megabyte backup, the old path held the entire
    // ZIP in RAM (and then again as `[name, bytes]` pairs in the
    // worker isolate during decode). `InputFileStream` reads chunks
    // on demand and lazy-loads per-file contents — peak heap is
    // bounded by the largest single track, not the whole archive.
    final fileStream = InputFileStream(zipFile.path);
    final Archive archive;
    try {
      archive = ZipDecoder().decodeStream(fileStream);
    } catch (e) {
      await fileStream.close();
      rethrow;
    }

    final manifest = _readJson(archive, 'manifest.json');
    if ((manifest is Map && manifest['format'] == _gpxDownloadFormat) ||
        (manifest == null && isManifestlessGpxDownload(archive))) {
      throw const ImportRefused(ImportRefusalKind.gpxDownload,
          'A GPX-only download cannot be restored');
    }
    if (manifest == null || manifest['format'] != _format) {
      throw const ImportRefused(ImportRefusalKind.notBackup,
          'Not a valid backup — missing or wrong manifest.json');
    }
    final version = (manifest['version'] as num?)?.toInt() ?? 0;
    if (version > _version) {
      throw ImportRefused(
        ImportRefusalKind.backupTooNew,
        'Backup is from a newer version ($version). Update the app before restoring.',
      );
    }

    try {
    if (offline) {
      final offlineResult = await _restoreOffline(
        archive: archive,
        runStore: runStore,
        routeStore: routeStore,
        gymStore: gymStore,
        foodStore: foodStore,
        generateNewIds: generateNewIds,
        onProgress: onProgress,
      );
      noteIncompleteArchive(manifest, offlineResult);
      return offlineResult;
    }

    // Online path — we're signed in. `offline` is false here, which
    // means `api != null && api.userId != null` — Dart's flow analysis
    // already promotes `api` to non-null off the early-return above.
    // The constructor's `_client = api == null ? null : _maybeClient()`
    // invariant means `_client != null` whenever `api != null`, but
    // the analyzer can't promote a class field across statements, so
    // `_client!` is needed. Capture into stable locals so later
    // branches survive promotion-loss across awaits.
    final apiNonNull = api;
    final client = _client!;
    final uid = apiNonNull.userId!;
    final result = RestoreResult();

    // Profile first.
    final profile = _readJson(archive, 'profile.json');
    // The consent-gated values are restored only into an account that has
    // consent (decisions § 2542); consent itself never comes from the archive.
    final consent = await _restoreTargetConsented(apiNonNull);
    final consented = consent ?? false;
    if (profile != null) {
      onProgress?.call(const RestoreProgress.stage('profile'));
      try {
        if (profile['profile'] is Map<String, dynamic>) {
          final row = restorableProfile(
            Map<String, dynamic>.from(profile['profile'] as Map),
            consented: consented,
          );
          row['id'] = uid;
          final known = keepKnownColumns(row, kProfileRestoreColumns);
          noteDroppedColumns('profile', known.dropped, result);
          await client.from('user_profiles').upsert(known.row);
          result.profileRestored = true;
        }
        final archived = profile['settings_prefs'];
        final prefs = archived is Map
            ? restorablePrefs(
                Map<String, dynamic>.from(archived),
                consented: consented,
              )
            : null;
        if (prefs != null && prefs.isNotEmpty) {
          await client.from('user_settings').upsert({
            'user_id': uid,
            'prefs': prefs,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          });
        }
      } catch (e) {
        result.warn(RestoreWarning(RestoreWarningKind.profile, error: e));
      }
    }

    final gym = archivedGymWorkouts(archive);
    final food = archivedFoodLog(archive);
    final routes = _readJson(archive, 'routes.json') as List?;
    final runs = _readJson(archive, 'runs.json') as List?;

    if (!consented && holdsHealthData(archive, profile, food)) {
      // First: the screen shows only the start of a long list.
      result.warn(
        RestoreWarning(consent == null
            ? RestoreWarningKind.healthDataUnchecked
            : RestoreWarningKind.healthDataNoConsent),
        first: true,
      );
    }

    // An id in the archive belongs to the account it was taken from. Into that
    // account it is the same row; into any other the database refuses it, so
    // the row goes in as a copy under its own new id, and every link between
    // rows follows. An id this account already holds stays as it is.
    final foreign = isFromAnotherAccount(manifest, uid);
    result.copied = foreign;
    final hasRows = (runs ?? const []).isNotEmpty ||
        (routes ?? const []).isNotEmpty ||
        gym.isNotEmpty ||
        food.isNotEmpty;
    final owned =
        hasRows ? await apiNonNull.fetchOwnedRows() : const OwnedRows();
    // Read before anything is written, and never guessed at: a copy deleted
    // here has another id than the run in the file, so without this list the
    // run would come back as a second one. Web stops here too.
    final trashed = (runs ?? const []).isEmpty
        ? const <String, cm.DeletedRun>{}
        : await apiNonNull.trashedRuns();
    String idFor(String original, Set<String> held) =>
        foreign && !held.contains(original)
            ? restoredCopyId(uid, original)
            : original;

    // Routes before runs: a run names the route it followed, and the database
    // refuses a run whose route is not there yet.
    final routeIds = <String, String>{};
    if (routes != null) {
      var i = 0;
      final droppedRouteColumns = <String>{};
      for (final entry in routes) {
        onProgress?.call(RestoreProgress.routes(i, routes.length));
        if (entry is! Map) { i++; continue; }
        final r = Map<String, dynamic>.from(entry);
        final origId = r['id'];
        if (origId is! String || origId.isEmpty) {
          result.warn(RestoreWarning(RestoreWarningKind.routeNoId, index: i));
          i++;
          continue;
        }
        final newId = idFor(origId, owned.routeIds);
        r['id'] = newId;
        r['user_id'] = uid;
        if (newId != origId) kRouteCopyLeftBehind.forEach(r.remove);
        if (owned.routeIds.contains(newId)) kAudienceColumns.forEach(r.remove);
        final known = keepKnownColumns(r, kRouteRestoreColumns);
        droppedRouteColumns.addAll(known.dropped);
        try {
          await apiNonNull.upsertRouteRowRaw(known.row);
          result.routesImported++;
          routeIds[origId] = newId;
        } catch (e) {
          result.warn(RestoreWarning(RestoreWarningKind.route,
              itemId: origId, index: i, error: e));
        }
        i++;
      }
      noteDroppedColumns('routes', droppedRouteColumns.toList(), result);
    }

    // Runs + tracks.
    if (runs != null) {
      // Resolve incoming event_ids against the DB so we don't FK-fail.
      final incomingEventIds = runs
          .whereType<Map>()
          .map((r) => r['event_id'])
          .whereType<String>()
          .where((s) => s.isNotEmpty)
          .toSet()
          .toList();
      final validEventIds = <String>{};
      if (incomingEventIds.isNotEmpty) {
        validEventIds
            .addAll(await apiNonNull.fetchExistingEventIds(incomingEventIds));
      }

      var i = 0;
      final droppedRunColumns = <String>{};
      final held = KnownEfforts(owned.runEfforts);
      // The CSV import saves a run of this very account under its copy's id
      // (decisions § 3378), so a copy that is here or in Recently deleted is
      // the run, whichever account the file is from.
      String runIdFor(String original) {
        if (owned.runIds.contains(original)) return original;
        final copy = restoredCopyId(uid, original);
        return foreign || owned.runIds.contains(copy) || trashed.containsKey(copy)
            ? copy
            : original;
      }

      final restoredAt = DateTime.now().toUtc().toIso8601String();
      final goneOnStrava = await _goneOnStrava(apiNonNull, [
        for (final r in runs.whereType<Map>())
          if (r['id'] case final String id
              when r['source'] == cm.RunSource.strava.name &&
                  isRowId(id) &&
                  !owned.runIds.contains(runIdFor(id)))
            runIdFor(id),
      ]);
      for (final entry in runs) {
        onProgress?.call(RestoreProgress.runs(i, runs.length));
        if (entry is! Map) { i++; continue; }
        final r = Map<String, dynamic>.from(entry);
        // Read the id like its sibling casts INSIDE the per-row guard: a
        // hand-edited or third-party archive with a missing/null id used to
        // throw straight out of the loop and out of the whole restore, after
        // earlier rows had already been committed — the user got a bare error
        // toast with no RestoreResult and no way to tell how far it got, and a
        // re-run died at the same row forever.
        final origId = r['id'];
        if (origId is! String || !isRowId(origId)) {
          result.warn(RestoreWarning.unusableId(origId, isRun: true, index: i));
          i++;
          continue;
        }
        final newId = runIdFor(origId);
        final holder = owned.runIdByExternalId[r['external_id']];
        final here = owned.runIds.contains(newId);
        // First: one still in Recently deleted is erased soon, restored or not.
        if (!here && goneOnStrava.contains(newId)) {
          result.runsGoneOnStrava++;
          i++;
          continue;
        }
        if (trashed.containsKey(newId)) {
          result.runsInTrash++;
          i++;
          continue;
        }
        if ((holder != null && holder != newId) ||
            (!here && _heldFromAnotherSource(r, held))) {
          result.runsAlreadyHere++;
          i++;
          continue;
        }
        if (!here && _isDeleted(r, trashed.values)) {
          result.runsInTrash++;
          i++;
          continue;
        }

        // The copy may have been edited since, so it only gains what it lacks.
        // A file it has is not sent either: it would replace the one in
        // Storage.
        final filling = here && newId != origId;
        final has = filling
            ? owned.filledByRunId[newId] ?? const <String>{}
            : const <String>{};

        String? trackUrl;
        String? hrSeriesUrl;
        Future<void> sendFiles() async {
          final trackFile = _member(archive, 'tracks/$origId.json.gz');
          if (trackFile != null && !has.contains(cm.RunRow.colTrackUrl)) {
            try {
              final trackBytes = _bytesOf(trackFile);
              await apiNonNull.uploadTrackBytes(
                userId: uid,
                runId: newId,
                gzippedBytes: trackBytes,
              );
              trackUrl = '$uid/$newId.json.gz';
              result.tracksUploaded++;
            } catch (e) {
              result.warn(
                  RestoreWarning(RestoreWarningKind.track, itemId: origId, error: e));
            }
          }

          // Re-home the HR sidecar (indoor/treadmill runs, decisions §116).
          // The archived value is the OLD owner/run path, which the
          // runs_hr_series_url_path_shape CHECK would reject for the new
          // uid/newId, so it never survives as-is.
          final hrFile = _member(archive, 'hr/$origId.hr.json.gz');
          if (hrFile != null &&
              consented &&
              !has.contains(cm.RunRow.colHrSeriesUrl)) {
            try {
              final hrBytes = _bytesOf(hrFile);
              await apiNonNull.uploadHrSeriesBytes(
                userId: uid,
                runId: newId,
                gzippedBytes: hrBytes,
              );
              hrSeriesUrl = '$uid/$newId.hr.json.gz';
            } catch (e) {
              result.warn(RestoreWarning(RestoreWarningKind.heartRate,
                  itemId: origId, error: e));
            }
          }
        }

        final ev = r['event_id'];
        final eventId = (ev is String && validEventIds.contains(ev)) ? ev : null;
        // Not the file's own id unless the route is this account's: another
        // account's exists too, so the database would take the link.
        final fileRoute = r['route_id'];
        final ownRoute = routeIds[fileRoute] ??
            (fileRoute is String
                ? [fileRoute, restoredCopyId(uid, fileRoute)]
                    .where(owned.routeIds.contains)
                    .firstOrNull
                : null);

        if (filling) {
          await sendFiles();
          final offered = <String, Object?>{
            cm.RunRow.colTrackUrl: trackUrl,
            cm.RunRow.colHrSeriesUrl: hrSeriesUrl,
            cm.RunRow.colRouteId: ownRoute,
            cm.RunRow.colEventId: eventId,
            cm.RunRow.colRaceListingId: r['race_listing_id'],
          };
          try {
            final filled = await apiNonNull.fillRunRow(newId, {
              for (final key in kRunFillColumns)
                if (offered[key] case final String value
                    when value.isNotEmpty && !has.contains(key))
                  key: value,
            });
            if (filled == null) {
              result.runsInTrash++;
              if (trackUrl != null) result.tracksUploaded--;
            } else if (filled.isEmpty) {
              result.runsAlreadyHere++;
            } else {
              result.runsImported++;
            }
          } catch (e) {
            result.warn(RestoreWarning(RestoreWarningKind.run,
                itemId: origId, error: e));
          }
          i++;
          continue;
        }

        r['id'] = newId;
        r['user_id'] = uid;
        r['event_id'] = eventId;
        // The row goes first and its files after it, so a run the account
        // skips or refuses, or a restore cut off, leaves no file that no run
        // names (decisions § 3403). A storage path is therefore left OUT here
        // rather than nulled: PostgREST's upsert only SETs the columns it is
        // handed, so a run already held keeps its own path.
        r.remove(cm.RunRow.colTrackUrl);
        r.remove(cm.RunRow.colHrSeriesUrl);
        if (ownRoute != null || foreign) {
          _setOrDrop(r, 'route_id', ownRoute);
        }

        if (here) {
          kAudienceColumns.forEach(r.remove);
          // The upsert replaces the whole bag, and an archive made before the
          // run was brought back does not say that it was.
          if (owned.restoredAtByRunId[newId] case final at?) {
            final archived = r['metadata'];
            r['metadata'] = {
              if (archived is Map) ...archived,
              cm.MetadataKeys.restoredAt: at,
            };
          }
        } else {
          // The database announces a run it has not seen before. Stamped, one
          // brought back is treated as an import instead (`run_is_import`).
          final archived = r['metadata'];
          r['metadata'] = {
            if (archived is Map) ...archived,
            cm.MetadataKeys.restoredAt: restoredAt,
          };
        }

        final known = keepKnownColumns(r, kRunRestoreColumns);
        droppedRunColumns.addAll(known.dropped);

        var saved = false;
        try {
          saved = await apiNonNull.upsertRunRowRaw(known.row);
          if (saved) {
            result.runsImported++;
          } else {
            result.runsInTrash++;
          }
        } catch (e) {
          result.warn(
              RestoreWarning(RestoreWarningKind.run, itemId: origId, error: e));
        }
        if (saved) {
          await sendFiles();
          final named = owned.filledByRunId[newId] ?? const <String>{};
          final links = {
            if (trackUrl case final url?
                when !named.contains(cm.RunRow.colTrackUrl))
              cm.RunRow.colTrackUrl: url,
            if (hrSeriesUrl case final url?
                when !named.contains(cm.RunRow.colHrSeriesUrl))
              cm.RunRow.colHrSeriesUrl: url,
          };
          try {
            if (links.isNotEmpty &&
                await apiNonNull.fillRunRow(newId, links) == null) {
              throw StateError('the run is gone');
            }
          } catch (e) {
            final track = links.containsKey(cm.RunRow.colTrackUrl);
            if (track) result.tracksUploaded--;
            result.warn(RestoreWarning(
                track ? RestoreWarningKind.track : RestoreWarningKind.heartRate,
                itemId: origId,
                error: e));
          }
        }
        i++;
      }
      noteDroppedColumns('runs', droppedRunColumns.toList(), result);
    }

    await _restoreLogsOnline(apiNonNull, uid, gym, food,
        consented: consented,
        owned: owned,
        idFor: idFor,
        gymStore: gymStore,
        result: result);

    onProgress?.call(const RestoreProgress.done());
    noteIncompleteArchive(manifest, result);
    return result;
    } finally {
      await fileStream.close();
    }
  }

  /// Which of [ids] the account lost because Strava deleted the activity. The
  /// database skips such a run whether or not this is known, so a failed read
  /// costs only the reason given.
  static Future<Set<String>> _goneOnStrava(
      ApiClient api, List<String> ids) async {
    if (ids.isEmpty) return const {};
    try {
      return await api.goneOnStravaRunIds(ids);
    } catch (e) {
      debugPrint('[restore] runs deleted on Strava not read: '
          '${loggableMessage('$e')}');
      return const {};
    }
  }

  static bool _isDeleted(
      Map<String, dynamic> archived, Iterable<cm.DeletedRun> deleted) {
    final startedAt = cm.parseIsoStrictValue(archived['started_at']);
    final metres = archived['distance_m'];
    final lasted = archived['duration_s'];
    return startedAt != null &&
        deleted.any((d) => cm.isDeletedEffort((
              startedAt: startedAt,
              distanceMetres: metres is num ? metres.toDouble() : 0,
              duration: Duration(seconds: lasted is num ? lasted.toInt() : 0),
            ), d));
  }

  static bool _heldFromAnotherSource(
      Map<String, dynamic> archived, KnownEfforts held) {
    final startedAt = cm.parseIsoStrictValue(archived['started_at']);
    final metres = archived['distance_m'];
    final lasted = archived['duration_s'];
    return startedAt != null &&
        metres is num &&
        held.contains(startedAt, metres.toDouble(),
            duration: Duration(seconds: lasted is num ? lasted.toInt() : 0));
  }

  /// One warning per section naming every column the archive carried that
  /// this build's schema has no home for — not one per row.
  ///
  /// The names are what a reader can act on, and they are the same handful on
  /// every row of a section by construction, so a stale archive of 500 runs
  /// reports one line rather than 500.
  @visibleForTesting
  static void noteDroppedColumns(
    String section,
    List<String> dropped,
    RestoreResult result,
  ) {
    if (dropped.isEmpty) return;
    result.warn(RestoreWarning(
      RestoreWarningKind.columnsDropped,
      columns: [...dropped]..sort(),
    ));
    debugPrint('[restore] $section: dropped ${dropped.length} columns');
  }

  /// Carry an archive's own completeness verdict into the restore result.
  ///
  /// Restore is additive on every path — the online upsert re-homes rows and
  /// the offline path skips an id already on the device — so a short archive
  /// cannot delete anything. What it CAN do is read as a full history to
  /// someone about to wipe a phone on the strength of it, which is why the
  /// verdict has to reach the runner rather than stopping at the manifest.
  ///
  /// Only an explicit `complete: false` claims a shortfall, matching
  /// `exportJobShortfall`: an archive from a writer that predates the
  /// field says nothing about its own completeness, and warning on every
  /// one of those would be its own dishonesty.
  @visibleForTesting
  static void noteIncompleteArchive(dynamic manifest, RestoreResult result) {
    if (manifest is! Map || manifest['complete'] != false) return;
    final sections = (manifest['incomplete'] as List?)
            ?.whereType<String>()
            .toList(growable: false) ??
        const <String>[];
    result.archiveIncomplete = true;
    result.archiveIncompleteSections = sections;
    result.warn(
      const RestoreWarning(RestoreWarningKind.archiveIncomplete),
      first: true,
    );
  }

  /// Whether [manifest] says the archive was taken from an account other than
  /// [uid]. An archive that does not say is treated as the account's own.
  @visibleForTesting
  static bool isFromAnotherAccount(dynamic manifest, String uid) {
    final owner = manifest is Map ? manifest['exported_by_user_id'] : null;
    return owner is String && owner.isNotEmpty && owner != uid;
  }

  /// [isFromAnotherAccount] for a file not opened yet, so the question before
  /// a restore can say it. False when the file cannot be read: the restore
  /// itself refuses it, with the reason.
  static Future<bool> fileIsFromAnotherAccount(File file, String uid) async {
    final stream = InputFileStream(file.path);
    try {
      final manifest =
          _member(ZipDecoder().decodeStream(stream), 'manifest.json');
      return manifest != null &&
          isFromAnotherAccount(
              jsonDecode(utf8.decode(_bytesOf(manifest))), uid);
    } catch (e) {
      debugPrint('backup owner unread: ${loggableMessage('$e')}');
      return false;
    } finally {
      await stream.close();
    }
  }

  /// The archive's gym workouts in the shape [LocalGymStore] keeps,
  /// `{row, sets, …}`. Phone and web backups have the workouts and their sets
  /// in two files of plain rows, the export worker's has each workout's sets
  /// inside it, and older phone backups held the store's own records.
  @visibleForTesting
  static List<Map<String, dynamic>> archivedGymWorkouts(Archive archive) {
    final setsOf = <Object?, List<Map<String, dynamic>>>{};
    for (final set in _rowsOf(archive, 'gym_sets.json')) {
      (setsOf[set['workout_id']] ??= []).add(set);
    }
    return [
      for (final entry in _rowsOf(archive, 'gym_workouts.json'))
        if (entry['row'] is Map)
          entry
        else
          {
            'row': {...entry}..remove('sets'),
            'sets': [
              if (entry['sets'] case final List nested)
                for (final s in nested.whereType<Map>())
                  Map<String, dynamic>.from(s)
              else
                ...?setsOf[entry['id']],
            ]..sort((a, b) => _index(a).compareTo(_index(b))),
            'last_modified_at': entry['last_modified_at'],
          },
    ];
  }

  static num _index(Map<String, dynamic> set) =>
      set['set_index'] is num ? set['set_index'] as num : 0;

  /// The archive's food log in the shape [LocalFoodStore] keeps.
  @visibleForTesting
  static List<Map<String, dynamic>> archivedFoodLog(Archive archive) => [
        for (final entry in _rowsOf(archive, 'food_log.json'))
          entry['row'] is Map
              ? entry
              : {'row': entry, 'last_modified_at': entry['last_modified_at']},
      ];

  static List<Map<String, dynamic>> _rowsOf(Archive archive, String path) {
    final rows = _readJson(archive, path);
    return [
      if (rows is List)
        for (final r in rows)
          if (r is Map) Map<String, dynamic>.from(r),
    ];
  }

  /// Give a workout the account holds with no sets those of the backup, when
  /// nothing has changed it since the backup was made (decisions § 3464). One
  /// with a change on this phone the account has not taken is left alone.
  static Future<bool> _fillHeldGymSets(
    ApiClient api,
    String uid,
    String id,
    Map<String, dynamic> record, {
    required OwnedRows owned,
    required LocalGymStore? gymStore,
  }) async {
    final mark = gymStore?.accountMark();
    final version = owned.gymVersionsWithoutSets[id];
    final held = parseServerTimestamp(version);
    final archived = parseServerTimestamp(record['last_modified_at']);
    final sets = wholeArchivedGymSets(record);
    if (version == null ||
        sets == null ||
        held == null ||
        archived == null ||
        !held.isAtSameMomentAs(archived) ||
        (gymStore?.hasUnsentChange(id) ?? false)) {
      return false;
    }
    final answer = await fillGymSets(api, id, version: version, sets: sets);
    if (answer.status != GymWorkoutSaveStatus.saved) return false;
    if (mark != null && gymStore?.byId(id) != null && api.userId == uid) {
      final now = answer.copy!;
      try {
        await gymStore!.installRestored(
          StoredGymWorkout(
            row: now.row,
            sets: now.sets,
            syncState: SyncState.synced,
            lastModifiedAt: storedClockOrEpoch(now.version),
          ),
          mark: mark,
        );
      } catch (e) {
        debugPrint('[restore] gym sets not stored here: '
            '${loggableMessage('$e')}');
      }
    }
    return true;
  }

  /// Gym workouts and the food log, straight to the account. Only what it does
  /// not hold: a workout edited since the backup stays as it is now, and one
  /// an earlier restore left without its sets gets them. The food
  /// log is health data and is left out without consent, as the database would
  /// refuse it.
  Future<void> _restoreLogsOnline(
    ApiClient api,
    String uid,
    List<Map<String, dynamic>> gym,
    List<Map<String, dynamic>> food, {
    required bool consented,
    required OwnedRows owned,
    required String Function(String original, Set<String> held) idFor,
    required LocalGymStore? gymStore,
    required RestoreResult result,
  }) async {
    final dropped = {'gym': <String>{}, 'food': <String>{}};
    Map<String, dynamic> known(
        Map<String, dynamic> row, Set<String> columns, String section) {
      final kept = keepKnownColumns(row, columns);
      dropped[section]!.addAll(
          kept.dropped.where((c) => !kServerDerivedLogColumns.contains(c)));
      return kept.row;
    }

    for (final (i, record) in gym.indexed) {
      final row = Map<String, dynamic>.from(record['row'] as Map);
      final origId = row['id'];
      if (origId is! String || !isRowId(origId)) {
        result.warn(
            RestoreWarning(RestoreWarningKind.gymUnusableId, index: i));
        continue;
      }
      final id = idFor(origId, owned.gymWorkoutIds);
      try {
        if (owned.gymWorkoutIds.contains(id)) {
          if (await _fillHeldGymSets(api, uid, id, record,
              owned: owned, gymStore: gymStore)) {
            result.gymWorkoutsImported++;
          }
          continue;
        }
        await api.upsertGymWorkoutRowRaw(known(
            {...row, 'id': id, 'user_id': uid},
            kGymWorkoutRestoreColumns,
            'gym'));
        final sets = [
          for (final (n, set)
              in (record['sets'] as List? ?? const []).whereType<Map>().indexed)
            known({
              'set_index': n,
              ...Map<String, dynamic>.from(set),
              'id': id == origId && set['id'] is String
                  ? set['id']
                  : restoredCopyId(uid, '$id/$n'),
              'workout_id': id,
            }, kGymSetRestoreColumns, 'gym'),
        ];
        if (sets.isNotEmpty) await api.upsertGymSetRowsRaw(sets);
        result.gymWorkoutsImported++;
      } catch (e) {
        result.warn(RestoreWarning(RestoreWarningKind.gym,
            itemId: origId, error: e));
      }
    }

    // Those a restore made before signing in left here, not sent yet.
    try {
      await gymStore?.fillRestoredSets(gym);
    } catch (e) {
      result.warn(RestoreWarning(RestoreWarningKind.gym, error: e));
    }

    final foodRows = <Map<String, dynamic>>[];
    for (final (i, record)
        in (consented ? food : const <Map<String, dynamic>>[]).indexed) {
      final row = Map<String, dynamic>.from(record['row'] as Map);
      final origId = row['id'];
      if (origId is! String || !isRowId(origId)) {
        result.warn(
            RestoreWarning(RestoreWarningKind.foodUnusableId, index: i));
        continue;
      }
      final id = idFor(origId, owned.foodIds);
      if (owned.foodIds.contains(id)) continue;
      foodRows.add(known(
          {...row, 'id': id, 'user_id': uid}, kFoodLogRestoreColumns, 'food'));
    }
    for (var i = 0; i < foodRows.length; i += _kLogChunk) {
      final chunk = foodRows.skip(i).take(_kLogChunk).toList();
      try {
        await api.upsertFoodLogRowsRaw(chunk);
        result.foodLogImported += chunk.length;
      } catch (e) {
        result.warn(RestoreWarning(RestoreWarningKind.food, error: e));
      }
    }
    for (final MapEntry(key: section, value: names) in dropped.entries) {
      noteDroppedColumns(section, names.toList(), result);
    }
  }

  static const _kLogChunk = 200;

  /// [records] without those whose id is missing or could name a file outside
  /// its store, each left out with a warning of [kind] for its position.
  static List<Map<String, dynamic>> _withUsableIds(
    List<Map<String, dynamic>> records,
    RestoreWarningKind kind,
    RestoreResult result,
  ) {
    final usable = <Map<String, dynamic>>[];
    for (final (i, record) in records.indexed) {
      final row = record['row'];
      final id = row is Map ? row['id'] : null;
      if (id is String && isRowId(id)) {
        usable.add(record);
      } else {
        result.warn(RestoreWarning(kind, index: i));
      }
    }
    return usable;
  }

  /// Hydrate the local gym + food stores from `gym_workouts.json` /
  /// `food_log.json`, for a restore made before signing in. They go up with
  /// the next sync.
  Future<void> _restoreGymFood(
    Archive archive,
    LocalGymStore? gymStore,
    AccountMark? gymMark,
    LocalFoodStore? foodStore,
    AccountMark? foodMark,
    RestoreResult result,
    bool generateNewIds,
  ) async {
    if (gymStore != null && gymMark != null) {
      final gym = _withUsableIds(archivedGymWorkouts(archive),
          RestoreWarningKind.gymUnusableId, result);
      if (gym.isNotEmpty) {
        try {
          result.gymWorkoutsImported += await gymStore.restoreFromBackup(
            gym,
            mark: gymMark,
            generateNewIds: generateNewIds,
          );
          if (!generateNewIds) {
            result.gymWorkoutsImported += await gymStore.fillRestoredSets(gym);
          }
        } catch (e) {
          result.warn(RestoreWarning(RestoreWarningKind.gym, error: e));
        }
      }
    }
    if (foodStore != null && foodMark != null) {
      final food = _withUsableIds(archivedFoodLog(archive),
          RestoreWarningKind.foodUnusableId, result);
      if (food.isNotEmpty) {
        try {
          result.foodLogImported += await foodStore.restoreFromBackup(
            food,
            mark: foodMark,
            generateNewIds: generateNewIds,
          );
        } catch (e) {
          result.warn(RestoreWarning(RestoreWarningKind.food, error: e));
        }
      }
    }
  }

  /// Offline-first restore. Hydrates local stores and leaves the
  /// SyncService to push to Supabase on next sign-in.
  ///
  /// Tracks are decoded from the archive and attached to the in-memory
  /// `Run` object rather than re-gzipped to disk — once the user signs
  /// in, `ApiClient.saveRun` re-gzips and uploads, matching the normal
  /// save path. That means a big backup temporarily lives in memory
  /// during the restore loop; for typical libraries (hundreds of runs,
  /// not tens of thousands) this is fine. If that breaks someday, stage
  /// the `.json.gz` blobs to the cache dir keyed on run id instead.
  Future<RestoreResult> _restoreOffline({
    required Archive archive,
    required LocalRunStore? runStore,
    required LocalRouteStore? routeStore,
    required LocalGymStore? gymStore,
    required LocalFoodStore? foodStore,
    required bool generateNewIds,
    required void Function(RestoreProgress)? onProgress,
  }) async {
    final gymMark = gymStore?.accountMark();
    final foodMark = foodStore?.accountMark();
    final result = RestoreResult();
    result.warn(const RestoreWarning(RestoreWarningKind.offline));

    // Runs.
    if (runStore != null) {
      final runs = _readJson(archive, 'runs.json') as List?;
      if (runs != null) {
        var i = 0;
        final held = KnownEfforts([
          for (final s in runStore.summaryRuns)
            (
              startedAt: s.startedAt,
              distanceMetres: s.distanceMetres,
              duration: s.duration,
            ),
        ]);
        final restoredAt = DateTime.now().toUtc().toIso8601String();
        for (final entry in runs) {
          onProgress?.call(RestoreProgress.runs(i, runs.length));
          if (entry is! Map) { i++; continue; }
          final r = Map<String, dynamic>.from(entry);
          final origId = r['id'];
          if (origId is! String || !isRowId(origId)) {
            result.warn(RestoreWarning.unusableId(origId, isRun: true, index: i));
            i++;
            continue;
          }
          final newId = generateNewIds ? _randomUuid() : origId;

          // Additive, like the gym / food restore (`restoreFromBackup` skips
          // known ids): never clobber a local copy. `createBackup` only logs a
          // failed track download, so the archive's copy of a run can be
          // track-less while the on-device file still holds the full GPS
          // trace — and `save()` would overwrite it with the empty one.
          if (!generateNewIds && runStore.hasRun(newId)) {
            result.warn(
                RestoreWarning(RestoreWarningKind.runPresent, itemId: origId));
            i++;
            continue;
          }
          if (!generateNewIds && _heldFromAnotherSource(r, held)) {
            result.runsAlreadyHere++;
            i++;
            continue;
          }

          final track = _decodeTrack(archive, origId, result);

          try {
            final run = cm.Run(
              id: newId,
              startedAt:
                  cm.parseIsoStrictRequired(r['started_at'], 'started_at'),
              duration: Duration(seconds: (r['duration_s'] as num).toInt()),
              distanceMetres: (r['distance_m'] as num).toDouble(),
              track: track,
              routeId: r['route_id'] as String?,
              source: cm.RunSource.values.firstWhere(
                (s) => s.name == (r['source'] as String?),
                orElse: () => cm.RunSource.app,
              ),
              externalId: r['external_id'] as String?,
              // Older backups (pre-Apr 2026) may lack activity_type.
              // It rides in metadata as the Run's carrier (saveRun lifts
              // it into the column on sync), so coalesce to 'run' on
              // restore. The user can still edit it afterwards.
              metadata: () {
                final m = r['metadata'] is Map
                    ? Map<String, dynamic>.from(r['metadata'] as Map)
                    : <String, dynamic>{};
                m['activity_type'] ??= 'run';
                m[cm.MetadataKeys.restoredAt] = restoredAt;
                for (final link in const [
                  cm.MetadataKeys.eventId,
                  cm.MetadataKeys.raceListingId,
                ]) {
                  if (r[link] is String) m[link] = r[link];
                }
                return m;
              }(),
              createdAt: cm.parseIsoStrictValue(r['created_at']),
            );
            // Before the run, as an import does: a restore stopped in between
            // reads this row again. The upload asks for consent.
            final hrFile = _member(archive, 'hr/$origId.hr.json.gz');
            if (hrFile != null) {
              final kept = await runStore.keepImportedHeartRate(
                  newId, _bytesOf(hrFile));
              if (!kept) {
                result.warn(RestoreWarning(RestoreWarningKind.heartRate,
                    itemId: origId));
              }
            }
            await runStore.save(run);
            result.runsImported++;
            if (track.isNotEmpty) result.tracksUploaded++;
          } catch (e) {
            await runStore.dropImportedHeartRate(newId);
            result.warn(
              RestoreWarning(RestoreWarningKind.run, itemId: origId, error: e));
          }
          i++;
        }
      }
    } else {
      result.warn(const RestoreWarning(RestoreWarningKind.runsSkipped));
    }

    // Routes.
    if (routeStore != null) {
      final routes = _readJson(archive, 'routes.json') as List?;
      if (routes != null) {
        var i = 0;
        final heldRoutes = {for (final r in routeStore.routes) r.id: r};
        for (final entry in routes) {
          onProgress?.call(RestoreProgress.routes(i, routes.length));
          if (entry is! Map) { i++; continue; }
          final r = Map<String, dynamic>.from(entry);
          final origId = r['id'];
          if (origId is! String || !isRowId(origId)) {
            result.warn(RestoreWarning.unusableId(origId, isRun: false, index: i));
            i++;
            continue;
          }
          final newId = generateNewIds ? _randomUuid() : origId;
          try {
            final waypoints = <cm.Waypoint>[];
            final wp = r['waypoints'];
            if (wp is List) {
              for (final w in wp) {
                if (w is! Map) continue;
                waypoints.add(cm.Waypoint(
                  lat: (w['lat'] as num).toDouble(),
                  lng: (w['lng'] as num).toDouble(),
                  elevationMetres: (w['ele'] as num?)?.toDouble(),
                ));
              }
            }
            final route = cm.Route(
              id: newId,
              userId: r['user_id'] as String? ?? '',
              name: r['name'] as String? ?? 'Route',
              waypoints: waypoints,
              distanceMetres: (r['distance_m'] as num?)?.toDouble() ?? 0,
              elevationGainMetres:
                  (r['elevation_m'] as num?)?.toDouble() ?? 0,
              // A route already here keeps who can see it now.
              isPublic: heldRoutes[canonicalRouteId(newId)]?.isPublic ?? r['is_public'] == true,
              surface: r['surface'] as String?,
              tags: (r['tags'] as List?)?.cast<String>() ?? const [],
              featured: r['is_featured'] == true,
              runCount: (r['run_count'] as num?)?.toInt() ?? 0,
              // Bug caught by `backup_format_compat_test.dart` in
              // May 2026 — the offline restore was dropping
              // is_starred / description / club_id from the
              // archived route row. A Go-built backup (which
              // includes these) restored as an unstarred, descriptionless,
              // detached route. Plumb them through so the round-trip
              // matches what Go writes.
              isStarred: r['is_starred'] == true,
              description: r['description'] as String?,
              clubId: r['club_id'] as String?,
              createdAt: cm.parseIsoStrictValue(r['created_at']),
            );
            await routeStore.save(route);
            result.routesImported++;
          } catch (e) {
            result.warn(RestoreWarning(RestoreWarningKind.route,
              itemId: origId, error: e));
          }
          i++;
        }
      }
    }

    await _restoreGymFood(archive, gymStore, gymMark, foodStore, foodMark,
        result, generateNewIds);

    onProgress?.call(const RestoreProgress.done());
    return result;
  }

  /// Serialise a device-only [run] into the raw `runs.json` row shape the
  /// restore paths upsert, through the same shaper `ApiClient.saveRun` uses.
  /// `user_id` is omitted (restore stamps the new owner) and `track_url` is
  /// dropped (the blob rides in `tracks/<id>.json.gz` and the archived URL
  /// names the old owner's path).
  @visibleForTesting
  static Map<String, dynamic> rawRunRowForBackup(cm.Run run) =>
      cm.runRowFromRun(run, userId: '', createdAt: run.createdAt).toJson()
        ..remove('user_id')
        ..remove('track_url');

  List<cm.Waypoint> _decodeTrack(
      Archive archive, String runId, RestoreResult result) {
    final file = _member(archive, 'tracks/$runId.json.gz');
    if (file == null) return const [];
    try {
      return ApiClient.decodeTrackBlob(_bytesOf(file));
    } catch (e) {
      // The type only: a decode failure's message quotes the blob it choked
      // on, which is the archive's own bytes (GPS points), and debugPrint
      // reaches Sentry as a breadcrumb.
      debugPrint('[backup._decodeTrack] ${e.runtimeType}');
      result.warn(
          RestoreWarning(RestoreWarningKind.track, itemId: runId, error: e));
      return const [];
    }
  }

  // ----- helpers -----

  /// Serialise [body] to JSON and write it as an `ArchiveFile.bytes`
  /// entry to the open [encoder]. Used by the streaming
  /// `writeBackupZipStreaming` writer for the manifest + runs/routes/
  /// profile metadata; the on-the-fly write avoids buffering the
  /// whole encoded payload in RAM.
  static void _writeJsonEntry(
      ZipFileEncoder encoder, String path, Object body) {
    final bytes = utf8.encode(jsonEncode(body));
    encoder.addArchiveFile(ArchiveFile.bytes(path, bytes));
  }

  /// Return a shallow copy of [m] without [key]. Static — `_withoutKey`
  /// below is an instance method retained for the older online-restore
  /// path; this duplicates the shape so the new static writer doesn't
  /// need an instance.
  static Map<String, dynamic> _withoutKeyMap(
      Map<String, dynamic> m, String key) {
    final copy = Map<String, dynamic>.from(m);
    copy.remove(key);
    return copy;
  }

  static void _setOrDrop(Map<String, dynamic> row, String key, String? value) {
    if (value == null) {
      row.remove(key);
    } else {
      row[key] = value;
    }
  }

  static dynamic _readJson(Archive archive, String path) {
    final file = _member(archive, path);
    if (file == null) return null;
    final body = utf8.decode(_bytesOf(file));
    return jsonDecode(body);
  }

  String _randomUuid() => const Uuid().v4();
}

/// What the local writer put in an archive it just finished. The run and
/// route reads are paged and uncapped, so the only way this file can be short
/// of the account is a blob the writer could not download; [incomplete] names
/// the sections that happened to, in the same vocabulary the Go writer
/// publishes, and [blobsWanted] / [blobsWritten] is what the UI states.
class LocalArchiveSummary {
  final File file;
  final List<String> incomplete;
  final int blobsWanted;
  final int blobsWritten;
  const LocalArchiveSummary(
    this.file, {
    this.incomplete = const [],
    this.blobsWanted = 0,
    this.blobsWritten = 0,
  });

  bool get complete => incomplete.isEmpty;
  int get blobsMissing => blobsWanted - blobsWritten;
}

/// A finished on-device archive plus what its writer said about it.
class BackupOutcome {
  final File file;
  final LocalArchiveSummary? local;
  const BackupOutcome(this.file, {this.local});

  /// The local writer could not download every blob it asked for. Null
  /// when the archive is whole.
  LocalArchiveSummary? get localShortfall {
    final l = local;
    return l != null && !l.complete ? l : null;
  }
}

class BackupProgress {
  final String stage; // runs | routes | profile | tracks | writing | done
  final int current;
  final int total;
  const BackupProgress._(this.stage, this.current, this.total);
  const BackupProgress.stage(String s) : this._(s, 0, 1);
  const BackupProgress.tracks(int c, int t) : this._('tracks', c, t);
  const BackupProgress.done() : this._('done', 1, 1);
  @override
  String toString() => '$stage ($current/$total)';
}

class RestoreProgress {
  final String stage; // reading | profile | runs | routes | done
  final int current;
  final int total;
  const RestoreProgress._(this.stage, this.current, this.total);
  const RestoreProgress.stage(String s) : this._(s, 0, 1);
  const RestoreProgress.runs(int c, int t) : this._('runs', c, t);
  const RestoreProgress.routes(int c, int t) : this._('routes', c, t);
  const RestoreProgress.done() : this._('done', 1, 1);
  @override
  String toString() => '$stage ($current/$total)';
}

class RestoreResult {
  /// The archive's manifest declared itself short of the account it came from.
  bool archiveIncomplete = false;
  /// Which sections the archive named as short, in the writers' shared
  /// vocabulary (`runs`, `routes`, `tracks`, `hr_series`, …).
  List<String> archiveIncompleteSections = const [];
  int runsImported = 0;
  int routesImported = 0;
  int tracksUploaded = 0;
  int gymWorkoutsImported = 0;
  int foodLogImported = 0;

  /// Runs the account already has under another id, left as they are.
  int runsAlreadyHere = 0;

  /// Runs left out because the runner deleted them and can still restore them
  /// from Recently deleted.
  int runsInTrash = 0;

  /// Runs left out because their activity was deleted on Strava. Nothing here
  /// brings them back.
  int runsGoneOnStrava = 0;

  /// The archive came from another account, so its rows got new ids.
  bool copied = false;
  bool profileRestored = false;

  /// Structured, never text: [restoreWarningText] renders each one.
  final List<RestoreWarning> warnings = [];

  /// Record [w], logging its raw detail. [first] puts it ahead of the rest.
  void warn(RestoreWarning w, {bool first = false}) {
    debugPrint('[restore] $w');
    if (first) {
      warnings.insert(0, w);
    } else {
      warnings.add(w);
    }
  }
}
