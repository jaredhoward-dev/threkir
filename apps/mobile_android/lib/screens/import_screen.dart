import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppSpace, AppSemanticColors, ListCard, PageHeader, ProgressBar, PushedPage;

import '../health_consent_gate.dart';
import '../auth_error.dart';
import '../backup.dart';
import '../cross_source_dedup.dart';
import '../csv_run_importer.dart';
import '../health_connect_importer.dart';
import '../import_failures.dart';
import '../import_refusal.dart';
import '../l10n/gen/app_localizations.dart';
import '../local_food_store.dart';
import '../local_gym_store.dart';
import '../local_route_store.dart';
import '../imported_run_id.dart' show ImportAccountChanged;
import '../local_run_store.dart';
import '../run_notice_log.dart';
import '../missing_run_pull.dart';
import '../preferences.dart';
import '../restore_warning.dart';
import '../settings_destination.dart';
import '../settings_sync.dart';
import '../fitness_surface_requests.dart';
import '../strava_import_service.dart';
import '../widgets/import_failure_report.dart';
import '../widgets/strava_import_status.dart';
import 'run_screen.dart' show runSessionBusy;

/// Build the post-import status line. Appends a no-route note when the batch
/// came in without any GPS geometry, so a map-less run detail reads as
/// expected rather than a bug (#37). The caller decides — a Health Connect
/// import carries tracks only when the exercise-route permission is granted.
String buildImportStatus({
  required int savedCount,
  required int errorCount,
  required String label,
  required AppLocalizations l10n,
  bool noGpsNote = false,
}) {
  final base = errorCount == 0
      ? l10n.importStatusImported(savedCount, label)
      : l10n.importStatusImportedWithErrors(savedCount, errorCount);
  if (noGpsNote && savedCount > 0) {
    return l10n.importStatusNoGpsNote(base, label);
  }
  return base;
}

/// Bulk import screen — Strava ZIP, Health Connect / Apple Health,
/// CSV summary, and full-backup ZIP. CSV and Backup-ZIP both work
/// **offline-first** so a user can restore on a freshly-installed
/// device before signing in; `SyncService` pushes to Supabase the
/// next time the user signs in.
class ImportScreen extends StatefulWidget {
  final ApiClient? apiClient;
  final LocalRunStore runStore;
  /// Optional. When supplied, the Backup-ZIP path also restores routes;
  /// without it the path silently skips them. Callers that don't have a
  /// LocalRouteStore handy (smoke tests, share-target entry points) can
  /// still drive runs-only restore.
  final LocalRouteStore? routeStore;
  /// Optional. Where a backup restored before signing in puts its gym and food
  /// logs.
  final LocalGymStore? gymStore;
  final LocalFoodStore? foodStore;
  /// Optional. When supplied, a Health Connect import that finds a body
  /// weight seeds `body_weight_kg` (only when the user hasn't set one).
  final Preferences? preferences;
  final SettingsSyncService? settingsSync;

  /// Test seam — the Health Connect workout-read permission sheet.
  /// Production callers leave null (the screen calls
  /// `HealthConnectImporter.requestPermission`).
  final Future<bool> Function()? requestHealthPermissionFn;

  /// Test seam — the Health Connect workout read. Production callers leave
  /// null (the screen calls `HealthConnectImporter.fetchWorkouts`).
  final Future<HealthConnectImport> Function()? fetchHealthWorkoutsFn;

  /// Test seam — the exercise-route permission sheet, which refuses outright
  /// off Android. Production callers leave null.
  final Future<bool> Function()? requestHealthRoutePermissionFn;

  /// Test seam — the Health Connect route read, which also refuses outright
  /// off Android. Production callers leave null.
  final Future<HealthConnectRoutes> Function()? fetchHealthRoutesFn;

  /// Test seam — the system file picker, which has no implementation off a
  /// real device. Production callers leave null (the screen calls
  /// `FilePicker.pickFiles`).
  final Future<FilePickerResult?> Function({
    FileType type,
    List<String>? allowedExtensions,
  })? pickFilesFn;

  /// Where "Make a backup" goes. Null opens the Account page, where Full
  /// backup is; the Account page itself passes a pop back to that row.
  final VoidCallback? onMakeBackup;

  const ImportScreen({
    super.key,
    this.apiClient,
    required this.runStore,
    this.routeStore,
    this.gymStore,
    this.foodStore,
    this.preferences,
    this.settingsSync,
    this.requestHealthPermissionFn,
    this.fetchHealthWorkoutsFn,
    this.requestHealthRoutePermissionFn,
    this.fetchHealthRoutesFn,
    this.pickFilesFn,
    this.onMakeBackup,
  });

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

/// Which card an import was started from, so its progress and result show
/// there rather than under four cards.
enum _ImportSource { health, csv, backup }

enum _ImportOutcome {
  done,

  /// Nothing failed and nothing was imported: a permission was refused.
  refused,
  failed,
}

class _ImportScreenState extends State<ImportScreen> {
  late final _stravaImport = StravaImportService.of(widget.runStore);

  bool _busy = false;
  _ImportSource? _source;
  _ImportOutcome _outcome = _ImportOutcome.done;
  String _status = '';
  int _imported = 0;
  int _total = 0;
  // Warnings from the backup-ZIP restore, which reports whole-archive
  // problems rather than per-activity ones.
  List<RestoreWarning> _errors = [];
  ImportFailureLog _failures = newImportFailureLog();
  String _failureProvider = '';
  // How many runs of the last import are on this device and not on the
  // server. A push that threw defers the whole batch; a push that returned a
  // non-empty `failed` set defers exactly those. Reporting either as a plain
  // success hid it entirely, and reporting only "some" makes 3-of-400
  // indistinguishable from 400-of-400.
  int _cloudPushDeferredCount = 0;
  // Runs the last import kept without heart rate, for want of health-data
  // consent (decisions § 2514).
  int _heartRateDroppedCount = 0;
  // Sessions the last Health Connect import found a route for but wasn't
  // allowed to read. Drives the route-permission offer — the runner is never
  // shown it speculatively, only once there are maps behind it.
  Set<String> _withheldRouteIds = const {};

  String _healthLabel(AppLocalizations l10n) =>
      healthLabelFor(l10n, isIOS: Platform.isIOS);

  Future<bool> _requestHealthPermission() =>
      widget.requestHealthPermissionFn?.call() ??
          HealthConnectImporter.requestPermission();

  Future<HealthConnectImport> _fetchHealthWorkouts() =>
      widget.fetchHealthWorkoutsFn?.call() ??
          HealthConnectImporter.fetchWorkouts(userId: widget.apiClient?.userId);

  Future<bool> _requestHealthRoutePermission() =>
      widget.requestHealthRoutePermissionFn?.call() ??
          requestHealthRoutePermission(isAndroid: Platform.isAndroid);

  Future<HealthConnectRoutes> _fetchHealthRoutes() =>
      widget.fetchHealthRoutesFn?.call() ??
          HealthConnectImporter.fetchRoutes();

  Future<FilePickerResult?> _pickFiles({
    FileType type = FileType.any,
    List<String>? allowedExtensions,
  }) =>
      (widget.pickFilesFn ?? FilePicker.pickFiles)(
        type: type,
        allowedExtensions: allowedExtensions,
      );

  void _begin(_ImportSource source, String status) => setState(() {
        _source = source;
        _outcome = _ImportOutcome.done;
        _busy = true;
        _status = status;
        _imported = 0;
        _total = 0;
        _errors = [];
        _failures = newImportFailureLog();
        _cloudPushDeferredCount = 0;
        _heartRateDroppedCount = 0;
      });

  Future<void> _importHealthConnect() async {
    final l10n = AppLocalizations.of(context);
    _begin(_ImportSource.health, l10n.importHealthRequestingPermission(_healthLabel(l10n)));

    try {
      final granted = await _requestHealthPermission();
      if (!granted) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _outcome = _ImportOutcome.refused;
          _status = l10n.importHealthPermissionDenied(_healthLabel(l10n));
        });
        return;
      }

      await _maybeSeedBodyWeight();
      await _runsAlreadyHere();

      if (!mounted) return;
      setState(() => _status = l10n.importHealthReadingWorkouts);
      final account = widget.apiClient?.userId;
      final imported = await _fetchHealthWorkouts();
      final runs = imported.runs;
      final mapped = [for (final r in runs) if (r.track.isNotEmpty) r];
      var refilled = (
        filled: 0,
        pushDeferredCount: 0,
        inTrash: const <String>{},
        parkedCount: 0,
      );
      if (mapped.isNotEmpty) {
        // A run stored without its map is skipped below as already here, so
        // this is the only place a route read now reaches it. Its own catch:
        // a run that could not take its map takes it on the next import.
        try {
          refilled = await _fillHealthConnectTracks(
            {
              for (final r in mapped)
                if (HealthConnectImporter.sessionIdOf(r) case final id?)
                  id: r.track,
            },
            otherCopies: mapped,
            readFor: account,
          );
        } catch (e) {
          debugPrint('[ImportScreen] filling stored runs\' maps failed: $e');
        }
      }
      // Health Connect only releases a workout's route when the exercise-route
      // permission is granted, so an import can land with maps or without.
      // Only claim there are no tracks when there genuinely are none —
      // otherwise the note contradicts the maps the user can see (#37, #664).
      // The note asserts the source has no route data at all, so it is also
      // withheld when we know it does and was simply refused: the offer below
      // says the true thing instead.
      await _saveImportedRuns(
        runs,
        readFor: account,
        label: _healthLabel(l10n),
        provider: 'health',
        failures: imported.failures,
        noGpsNote: runs.every((r) => r.track.isEmpty) &&
            imported.withheldSessionIds.isEmpty,
        withheldRouteIds: imported.withheldSessionIds,
      );
      if (!mounted) return;
      setState(() {
        _withheldRouteIds = imported.withheldSessionIds;
        _cloudPushDeferredCount += refilled.pushDeferredCount;
        if (refilled.filled > 0) {
          _status =
              '$_status\n${l10n.importHealthRoutesAdded(refilled.filled)}';
        }
        if (refilled.inTrash.isNotEmpty) {
          _status = '$_status\n'
              '${l10n.recentlyDeletedRunsNotAdded(refilled.inTrash.length)}';
        }
        if (refilled.parkedCount > 0) {
          _status =
              '$_status\n${l10n.historySyncBlocked(refilled.parkedCount)}';
        }
      });
      if (account != null) {
        widget.runStore
            .clearNotices(RunNotice.leftOut, refilled.inTrash, account);
      }
    } catch (e) {
      debugPrint('[ImportScreen] health import failed: $e');
      if (!mounted) return;
      setState(() {
        _busy = false;
        // Health Connect hands back records, not a file the runner picked, so
        // a FormatException here is ours: importErrorText would call it an
        // unreadable file.
        _outcome = _ImportOutcome.failed;
        _status = l10n.importHealthFailed(
            _healthLabel(l10n),
            e is ImportAccountChanged
                ? importErrorText(l10n, e)
                : friendlyError(l10n, e));
      });
    }
  }

  /// Ask Health Connect for the exercise-route grant, then fill the maps in.
  ///
  /// Reached only by tapping the offer that appears once an import has found
  /// routes it wasn't allowed to read — the second permission sheet is
  /// something the runner asks for, never something that happens because they
  /// tapped "import". Refusal is a normal outcome: the offer goes away and
  /// every already-imported run stays exactly as it is, summary-only.
  Future<void> _allowRouteImport() async {
    final l10n = AppLocalizations.of(context);
    _begin(_ImportSource.health, l10n.importHealthRoutesRequesting);

    final granted = await _requestHealthRoutePermission();
    if (!mounted) return;
    if (!granted) {
      setState(() {
        _busy = false;
        _withheldRouteIds = const {};
        _outcome = _ImportOutcome.refused;
        _status = l10n.importHealthRoutesDenied;
      });
      return;
    }

    setState(() => _status = l10n.importHealthRoutesAdding);
    try {
      final backfill = await _backfillHealthConnectTracks();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _withheldRouteIds = const {};
        _cloudPushDeferredCount = backfill.pushDeferredCount;
        _status = [
          l10n.importHealthRoutesAdded(backfill.filled),
          if (backfill.inTrash.isNotEmpty)
            l10n.recentlyDeletedRunsNotAdded(backfill.inTrash.length),
          if (backfill.parkedCount > 0)
            l10n.historySyncBlocked(backfill.parkedCount),
        ].join('\n');
      });
      if (widget.apiClient?.userId case final owner?) {
        widget.runStore
            .clearNotices(RunNotice.leftOut, backfill.inTrash, owner);
      }
    } catch (e) {
      debugPrint('[ImportScreen] health import failed: $e');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _withheldRouteIds = const {};
        _outcome = _ImportOutcome.failed;
        _status = l10n.importHealthFailed(
            _healthLabel(l10n),
            e is ImportAccountChanged
                ? importErrorText(l10n, e)
                : friendlyError(l10n, e));
      });
    }
  }

  /// Re-read the routes now that Health Connect will release them and write
  /// them onto the runs already imported without one. Reports how many runs
  /// gained a map, and how many of those maps did not reach the server — the
  /// same two-part answer `_saveImportedRuns` gives. `inTrash` left this phone
  /// because the account has them in Recently deleted; they are written down
  /// too, so a runner who has left the screen hears of it. `parkedCount` wait
  /// for the runner.
  ///
  /// A released route whose session is not stored belongs to a copy that was
  /// left out as a second app's row for a stored run. Only the workout read
  /// says which run that is, so it is read again when there is such a route.
  Future<
      ({
        int filled,
        int pushDeferredCount,
        Set<String> inTrash,
        int parkedCount
      })> _backfillHealthConnectTracks() async {
    final account = widget.apiClient?.userId;
    final routes = await _fetchHealthRoutes();
    if (routes.tracks.isEmpty) {
      return (
        filled: 0,
        pushDeferredCount: 0,
        inTrash: const <String>{},
        parkedCount: 0,
      );
    }

    final storedSessions = {
      for (final summary in widget.runStore.summaryRuns)
        ?HealthConnectImporter.sessionIdOf(summary),
    };
    var otherCopies = const <Run>[];
    if (routes.tracks.keys.any((id) => !storedSessions.contains(id))) {
      // Its own catch: a failed workout read costs only the routes of copies
      // that were left out, never the ones stored runs hold under their own
      // session.
      try {
        otherCopies = [
          for (final run in (await _fetchHealthWorkouts()).runs)
            if (HealthConnectImporter.sessionIdOf(run) case final id?
                when !storedSessions.contains(id) &&
                    routes.tracks.containsKey(id))
              run,
        ];
      } catch (e) {
        debugPrint('Route backfill could not read the left-out copies: $e');
      }
    }
    return _fillHealthConnectTracks(routes.tracks,
        otherCopies: otherCopies, readFor: account);
  }

  /// Write [tracks], keyed by Health Connect session, onto the stored runs
  /// that have no map: each run's own session first, then a session in
  /// [otherCopies] that is the same run written by another app.
  Future<
      ({
        int filled,
        int pushDeferredCount,
        Set<String> inTrash,
        int parkedCount
      })> _fillHealthConnectTracks(
    Map<String, List<Waypoint>> tracks, {
    required List<Run> otherCopies,
    required String? readFor,
  }) async {
    // Open only the runs a released route can actually fill: the summary
    // index carries source, external_id and the effort, so the whole history
    // is filtered first, and the store skips a run its index knows has a map.
    final candidates = await widget.runStore.tracklessRuns([
      for (final summary in widget.runStore.summaryRuns)
        if (HealthConnectImporter.sessionIdOf(summary) case final sessionId?
            when tracks.containsKey(sessionId) ||
                otherCopies.any((copy) => isAggregatorCopy(summary, copy)))
          summary.id,
    ]);

    final filled = HealthConnectImporter.runsWithBackfilledTracks(
        candidates, tracks,
        otherCopies: otherCopies);
    // Keep the RESIDENT instances save() returns: markManySynced matches by
    // object identity, and our own `filled` copies can never match it.
    final storedFilled = <Run>[];
    for (final run in filled) {
      storedFilled
          .add(await widget.runStore.saveImport(run, readFor: readFor));
    }

    widget.runStore.requireAccount(readFor);
    final api = widget.apiClient;
    final userId = api?.userId;
    var pushDeferredCount = 0;
    var inTrash = const <String>{};
    var parkedCount = 0;
    if (filled.isNotEmpty && api != null && userId != null) {
      var landed = const <Run>[];
      try {
        final outcome = await api.saveRunsBatch(filled);
        if (outcome.blocked.isNotEmpty) {
          await widget.runStore.markBlocked(outcome.blocked);
        }
        final stored = outcome.alreadyStored;
        await widget.runStore.yieldToStored(stored,
            owner: userId,
            holdsMore: outcome.holdsMore,
            addsHeartRate: outcome.addsHeartRate,
            inTrash: outcome.inTrash);
        widget.runStore.noteLeftOut(filled, outcome.inTrash, owner: userId);
        bool parked(String id) => widget.runStore.blockedReason(id) != null;
        parkedCount = filled.where((r) => parked(r.id)).length;
        inTrash = outcome.inTrash.where((id) => !parked(id)).toSet();
        storedFilled.removeWhere((r) => stored.containsKey(r.id));
        final failed = outcome.failedIds;
        // A non-empty `failed` set is not an error and never throws: the
        // batch landed minus those runs, whose maps are on disk and not on
        // the server. Same claim as a thrown push, for fewer runs.
        pushDeferredCount =
            storedFilled.where((r) => failed.contains(r.id) && !parked(r.id)).length;
        landed =
            storedFilled.where((r) => !failed.contains(r.id)).toList();
      } catch (e) {
        // The maps are on disk; only the upload failed, and SyncService
        // retries it. Same claim, same words as the import path — a map that
        // exists only on this device is not a finished backfill.
        debugPrint('Route backfill cloud push failed: $e');
        pushDeferredCount = storedFilled.length;
      }
      await _markLandedSynced(landed);
    }
    return (
      filled: storedFilled.length,
      pushDeferredCount: pushDeferredCount,
      inTrash: inTrash,
      parkedCount: parkedCount,
    );
  }

  /// Seed `body_weight_kg` from Health Connect when the user hasn't set
  /// one. Never overwrites an existing weight. Best-effort: a failure here
  /// must not derail the workout import. Weight is health data, kept only
  /// with health-data consent (decisions § 2542), so nothing is seeded while
  /// consent is absent or unknown.
  Future<void> _maybeSeedBodyWeight() async {
    final prefs = widget.preferences;
    if (prefs == null || prefs.bodyWeightKg != null) return;
    if (await healthDataConsented(widget.apiClient) != true) return;
    final kg = await HealthConnectImporter.fetchLatestWeightKg();
    if (kg == null) return;
    prefs.setBodyWeightKg(kg);
    try {
      await widget.settingsSync?.updateUniversal(
        <String, dynamic>{SettingsKeys.bodyWeightKg: kg},
      );
    } catch (e) {
      debugPrint('Body-weight seed sync failed: $e');
    }
  }

  /// Record on this device that [landed] reached the server.
  ///
  /// Its own effect, its own catch. A failure here is NOT the deferral the
  /// push sites report: those runs ARE on the server, and only this device's
  /// sidecar note of that fact failed to persist. The next cold start reads
  /// them back as unsynced and `SyncService` pushes them again, which upserts
  /// onto the rows already there — no duplicate, no loss, nothing for the
  /// runner to act on. Folding it into the push's catch reported the whole
  /// batch as sitting on the device when the uploads had all succeeded.
  Future<void> _markLandedSynced(Iterable<Run> landed) async {
    try {
      await widget.runStore.markManySynced(landed);
    } catch (e) {
      debugPrint('Import: recording the pushed runs as synced failed: $e');
    }
  }

  /// Common save loop used by the Health Connect and CSV imports.
  /// Saves each run locally, then batch-pushes to the cloud if signed in.
  /// [failures] carries whatever the parse stage already recorded, so the
  /// report is one list rather than a parse list plus a save list.
  Future<void> _saveImportedRuns(
    List<Run> runs, {
    required String? readFor,
    required String label,
    required String provider,
    ImportFailureLog? failures,
    bool noGpsNote = false,
    Set<String> withheldRouteIds = const {},
  }) async {
    final l10n = AppLocalizations.of(context);
    final batch = withoutAggregatorCopies(
      runs,
      routeWithheld: (run) =>
          withheldRouteIds.contains(HealthConnectImporter.sessionIdOf(run)),
    );
    runs = batch.kept;
    setState(() {
      _total = runs.length;
      _status = l10n.importStatusSavingLocally;
    });

    final log = failures ?? newImportFailureLog();
    final savedRuns = <Run>[];
    // Heart rate is kept only with health-data consent (decisions § 2514).
    // Known absent: the runs are stored without it, here and on the server.
    // Unknown (offline): kept on this device, stripped by the upload.
    final heartRateDroppedIds = <String>{};
    if (await healthDataConsented(widget.apiClient) == false) {
      heartRateDroppedIds.addAll(runs.where(runHasHeartRate).map((r) => r.id));
      runs = [for (final r in runs) runWithoutHeartRate(r)];
    }
    // Persona-hunt Round 2 #3: cross-source dedup. The store's
    // existing runs include any prior Strava + Garmin ZIP imports;
    // an HC import of the same Garmin activity should skip rather
    // than double-count. Same logic in reverse for a Strava-after-HC
    // sequence. Snapshot once before the loop so each fuzzy check
    // runs against a consistent baseline. Reads the full-history index, not the
    // resident window, so a re-import still collides with a run from years ago;
    // isCrossSourceDuplicate only reads source, startedAt, distanceMetres and
    // duration, all carried by the summary.
    final existing = widget.runStore.summaryRuns;
    // The same activity again, which its start and distance miss once the
    // runner has corrected them.
    final externalIds = {for (final r in existing) ?r.externalId};
    var skippedCrossSource = batch.dropped;

    for (var i = 0; i < runs.length; i++) {
      final run = runs[i];
      if (externalIds.contains(run.externalId) ||
          widget.runStore.hasRun(run.id) ||
          isCrossSourceDuplicate(run, existing,
              alsoDistanceMetres: positionsMetres(run.track))) {
        skippedCrossSource++;
        if (mounted) {
          setState(() {
            _imported = i + 1;
            _status =
                l10n.importStatusSkippedDuplicates(skippedCrossSource);
          });
        }
        continue;
      }
      try {
        // The resident instance, not our own copy — see markManySynced.
        savedRuns
            .add(await widget.runStore.saveImport(run, readFor: readFor));
      } on ImportAccountChanged {
        rethrow;
      } catch (e) {
        debugPrint('Import: local save failed for ${run.id}: $e');
        recordImportFailure(
          log,
          name: run.metadata?[MetadataKeys.title]?.toString() ?? '',
          startedAt: run.startedAt.toUtc().toIso8601String(),
          error: e,
        );
      }
      if (mounted) {
        setState(() {
          _imported = i + 1;
          _status = l10n.importStatusSavedProgress(i + 1, runs.length);
        });
      }
    }

    widget.runStore.requireAccount(readFor);
    final api = widget.apiClient;
    final userId = api?.userId;
    var pushDeferredCount = 0;
    var alreadyStoredCount = 0;
    var inTrashCount = 0;
    var parkedCount = 0;
    if (api != null && userId != null && savedRuns.isNotEmpty) {
      if (mounted) setState(() => _status = l10n.importStatusSyncingToCloud);
      var landed = const <Run>[];
      try {
        // Adds only: a run the account already holds keeps its own title,
        // notes and heart rate (decisions § 3019).
        final outcome = await api.saveImportedRuns(
          savedRuns,
          onProgress: (saved) {
            if (mounted) {
              setState(() =>
                  _status = l10n.importStatusSyncProgress(saved, savedRuns.length));
            }
          },
        );
        // Import is where an over-size track actually arrives (decisions
        // § 1009), so this is the call site most likely to see a parked run —
        // park it here or the drain inherits a retry it can never finish.
        if (outcome.blocked.isNotEmpty) {
          await widget.runStore.markBlocked(outcome.blocked);
        }
        final failed = outcome.failedIds;
        // The server's copy of a run it already held is the one to keep, as
        // the Strava queue does; the next refresh brings it here. One whose
        // copy here holds more is parked for the runner.
        final stored = outcome.alreadyStored.keys.toSet();
        if (stored.isNotEmpty) {
          await widget.runStore.yieldToStored(outcome.alreadyStored,
              owner: userId,
              holdsMore: outcome.holdsMore,
              addsHeartRate: outcome.addsHeartRate,
              inTrash: outcome.inTrash);
          parkedCount = stored
              .where((id) => widget.runStore.blockedReason(id) != null)
              .length;
          inTrashCount = outcome.inTrash
              .where((id) => widget.runStore.blockedReason(id) == null)
              .length;
          alreadyStoredCount = stored.length - parkedCount - inTrashCount;
          savedRuns.removeWhere((r) => stored.contains(r.id));
        }
        // Mark only the runs that successfully uploaded — same
        // partial-success contract as SyncService / background_sync. The ones
        // left out are on disk and not on the server, which is the deferral
        // the catch below reports; a half-landed batch that never threw used
        // to report a clean import.
        pushDeferredCount =
            savedRuns.where((r) => failed.contains(r.id)).length;
        landed = savedRuns.where((r) => !failed.contains(r.id)).toList();
      } catch (e) {
        // The runs are on disk; only the upload failed, and SyncService
        // retries it. Say so instead of reporting a clean import.
        debugPrint('Batch cloud push failed: $e');
        pushDeferredCount = savedRuns.length;
      }
      await _markLandedSynced(landed);
    }

    if (!mounted) return;
    setState(() {
      _busy = false;
      _failures = log;
      _failureProvider = provider;
      _cloudPushDeferredCount = pushDeferredCount;
      _heartRateDroppedCount =
          savedRuns.where((r) => heartRateDroppedIds.contains(r.id)).length;
      _outcome = savedRuns.isEmpty && log.total > 0
          ? _ImportOutcome.failed
          : _ImportOutcome.done;
      _status = buildImportStatus(
        savedCount: savedRuns.length,
        errorCount: log.total,
        label: label,
        noGpsNote: noGpsNote,
        l10n: l10n,
      );
      final addedOnce =
          savedRuns.where((r) => batch.hadCopies.contains(r.id)).length;
      if (addedOnce > 0) {
        _status =
            '$_status\n${l10n.importHealthCopiesAddedOnce(addedOnce, label)}';
      }
      if (alreadyStoredCount > 0) {
        _status = '$_status\n${l10n.importStatusAlreadyHere(alreadyStoredCount)}';
      }
      if (inTrashCount > 0) {
        _status = '$_status\n${l10n.recentlyDeletedRunsNotAdded(inTrashCount)}';
      }
      if (parkedCount > 0) {
        _status = '$_status\n${l10n.historySyncBlocked(parkedCount)}';
      }
    });
  }

  Future<void> _importCsv() async {
    final l10n = AppLocalizations.of(context);
    final result = await _pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv'],
    );
    if (result == null || result.files.isEmpty) return;
    final path = result.files.first.path;
    if (path == null) return;

    if (!mounted) return;
    _begin(_ImportSource.csv, l10n.importStatusReadingCsv);

    try {
      final content = await File(path).readAsString();
      final account = widget.apiClient?.userId;
      final parsed = CsvRunImporter.parse(content, userId: account);
      final missing = parsed.runsNotIn(await _runsAlreadyHere());
      final skipped = parsed.runs.length - missing.length;
      final (runs: fresh, :inTrash) = await _csvRunsToAdd(parsed, missing);
      await _saveImportedRuns(
        fresh,
        readFor: account,
        label: 'CSV',
        provider: 'csv',
        failures: parsed.failures,
      );
      if (skipped > 0 && mounted) {
        setState(() => _status =
            '$_status\n${l10n.importStatusAlreadyHere(skipped)}');
      }
      if (inTrash > 0 && mounted) {
        setState(() => _status =
            '$_status\n${l10n.recentlyDeletedRunsNotAdded(inTrash)}');
      }
    } catch (e) {
      debugPrint('[ImportScreen] CSV import failed: $e');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _outcome = _ImportOutcome.failed;
        _status = l10n.importCsvFailed(importErrorText(l10n, e));
      });
    }
  }

  /// [missing] less the runs in Recently deleted, and without the links to
  /// events this account cannot see. Each check stands alone: when the account
  /// cannot be read the runs still come in, and the upload drops a link the
  /// database refuses.
  Future<({List<Run> runs, int inTrash})> _csvRunsToAdd(
      CsvImportResult parsed, List<Run> missing) async {
    final api = widget.apiClient;
    if (api == null || api.userId == null || missing.isEmpty) {
      return (runs: missing, inTrash: 0);
    }
    var runs = missing;
    try {
      final trashed = parsed.idsInTrash(missing, await api.trashedRunIds());
      runs = [for (final r in missing) if (!trashed.contains(r.id)) r];
    } catch (e) {
      debugPrint('[ImportScreen] deleted runs not read: $e');
    }
    final inTrash = missing.length - runs.length;
    final events = linkedEventIds(runs);
    if (events.isNotEmpty) {
      try {
        runs = withoutUnseenEvents(
            runs, await api.fetchExistingEventIds(events.toList()));
      } catch (e) {
        debugPrint('[ImportScreen] events not read: $e');
      }
    }
    return (runs: runs, inTrash: inTrash);
  }

  /// Every run the account already has. The phone can be behind the account, so
  /// a signed-in runner's missing runs are fetched first; if that fails, what
  /// the phone holds is still worth checking against.
  Future<List<Run>> _runsAlreadyHere() async {
    final api = widget.apiClient;
    if (api != null && api.userId != null) {
      try {
        await pullMissingRuns(api, widget.runStore,
            mayApply: () => !runSessionBusy.value);
      } catch (e) {
        debugPrint('[ImportScreen] reading the account\'s runs failed: $e');
      }
    }
    return widget.runStore.summaryRuns;
  }

  Future<void> _importBackupZip() async {
    final l10n = AppLocalizations.of(context);
    final picked = await _pickFiles(
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    if (picked == null || picked.files.isEmpty) return;
    final path = picked.files.first.path;
    if (path == null) return;

    if (!mounted) return;
    _begin(_ImportSource.backup, l10n.importStatusRestoringBackup);

    try {
      final res = await BackupService(api: widget.apiClient).restore(
        zipFile: File(path),
        runStore: widget.runStore,
        routeStore: widget.routeStore,
        gymStore: widget.gymStore,
        foodStore: widget.foodStore,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = [
          l10n.importStatusBackupRestored(
              res.runsImported, res.tracksUploaded, res.routesImported),
          ...restoreResultNotes(l10n, res),
        ].join('\n');
        _errors = res.warnings;
      });
    } catch (e) {
      debugPrint('[ImportScreen] backup restore failed: $e');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _outcome = _ImportOutcome.failed;
        _status = l10n.importBackupFailed(importErrorText(l10n, e));
      });
    }
  }

  Future<void> _importStrava() async {
    final result = await _pickFiles(
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    if (result == null || result.files.isEmpty) return;
    final path = result.files.first.path;
    if (path == null) return;

    if (!mounted) return;
    _stravaImport.start(path, api: widget.apiClient);
  }

  /// A link to the Fitness hub's Runs tab, closing whatever is over it.
  void _seeRuns() {
    if (!fitnessSurfaceRequests.request(FitnessTab.runs)) {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return PushedPage(
      title: l10n.importTitle,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          PageHeader(
            title: l10n.importTitle,
            padding: const EdgeInsets.only(top: 16, bottom: 12),
          ),
          ListCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFC4C02).withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.directions_run,
                          color: Color(0xFFFC4C02), size: 24),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l10n.importStravaCardTitle,
                              style: theme.textTheme.titleMedium),
                          Text(
                            l10n.importStravaCardSubtitle,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  l10n.importStravaHowToHeader,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  l10n.importStravaHowToSteps,
                  style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
                ),
                const SizedBox(height: 16),
                ListenableBuilder(
                  listenable: _stravaImport,
                  builder: (context, _) => SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      onPressed: _busy || _stravaImport.progress.running
                          ? null
                          : _importStrava,
                      icon: const Icon(Icons.upload_file),
                      label: Text(l10n.importStravaButton),
                    ),
                  ),
                ),
                StravaImportStatus(
                  service: _stravaImport,
                  onSeeRuns: _seeRuns,
                ),
              ],
            ),
          ),
          ListenableBuilder(
            listenable: _stravaImport,
            builder: (context, _) => _stravaImport.progress.running ||
                    _stravaImport.failures.isEmpty
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: AppSpace.lg),
                    child: ImportFailureReport(
                      log: _stravaImport.failures,
                      provider: 'strava',
                      onDismiss: _stravaImport.dismissFailures,
                    ),
                  ),
          ),
          const SizedBox(height: 16),
          ListCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.favorite,
                          color: theme.colorScheme.primary, size: 24),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_healthLabel(l10n),
                              style: theme.textTheme.titleMedium),
                          Text(
                            Platform.isIOS
                                ? l10n.importHealthSubtitleIos
                                : l10n.importHealthSubtitleAndroid,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  Platform.isIOS
                      ? l10n.importHealthDescriptionIos
                      : l10n.importHealthDescriptionAndroid,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: _busy ? null : _importHealthConnect,
                    icon: const Icon(Icons.health_and_safety),
                    label: Text(l10n.importHealthButton(_healthLabel(l10n))),
                  ),
                ),
                ..._statusFor(_ImportSource.health, theme, l10n),
                if (_withheldRouteIds.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    l10n.importHealthRoutesWithheld(_withheldRouteIds.length),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _allowRouteImport,
                      icon: const Icon(Icons.map_outlined),
                      label: Text(l10n.importHealthRoutesAllowButton),
                    ),
                  ),
                ],
              ],
            ),
          ),
          ..._failuresFor(_ImportSource.health),
          const SizedBox(height: 16),
          ListCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.tertiary.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.table_chart_outlined,
                          color: theme.colorScheme.tertiary, size: 24),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l10n.importCsvCardTitle,
                              style: theme.textTheme.titleMedium),
                          Text(
                            l10n.importCsvCardSubtitle,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  l10n.importCsvCardDescription,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: _busy ? null : _importCsv,
                    icon: const Icon(Icons.upload_file),
                    label: Text(l10n.importCsvButton),
                  ),
                ),
                ..._statusFor(_ImportSource.csv, theme, l10n),
              ],
            ),
          ),
          ..._failuresFor(_ImportSource.csv),
          const SizedBox(height: 16),
          ListCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: AppSemanticColors.of(context)
                            .success
                            .withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.unarchive_outlined,
                          color: AppSemanticColors.of(context).success,
                          size: 24),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l10n.importBackupCardTitle,
                              style: theme.textTheme.titleMedium),
                          Text(
                            l10n.importBackupCardSubtitle,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  l10n.importBackupCardDescription,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    key: const Key('importBackupMakeOne'),
                    onPressed: widget.onMakeBackup ??
                        () => openSettings(SettingsDestination.account),
                    child: Text(l10n.importBackupMakeOne),
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: _busy ? null : _importBackupZip,
                    icon: const Icon(Icons.folder_zip_outlined),
                    label: Text(l10n.importBackupButton),
                  ),
                ),
                ..._statusFor(_ImportSource.backup, theme, l10n),
              ],
            ),
          ),
          ..._failuresFor(_ImportSource.backup),
        ],
      ),
    );
  }

  /// The import's progress, then its result, inside the card it started from.
  List<Widget> _statusFor(
      _ImportSource source, ThemeData theme, AppLocalizations l10n) {
    if (_source != source || (!_busy && _status.isEmpty)) return const [];
    return [
      const SizedBox(height: AppSpace.md),
      Semantics(
        key: const Key('import-status'),
        // The result is an event; the per-run progress before it is not.
        liveRegion: !_busy,
        child: Row(
          children: [
            if (_busy)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              switch (_outcome) {
                _ImportOutcome.done => Icon(Icons.check_circle,
                    color: theme.colorScheme.primary, size: 18),
                _ImportOutcome.refused => Icon(Icons.info_outline,
                    color: theme.colorScheme.onSurfaceVariant, size: 18),
                _ImportOutcome.failed => Icon(Icons.error_outline,
                    color: theme.colorScheme.error, size: 18),
              },
            const SizedBox(width: 12),
            Expanded(child: Text(_status)),
          ],
        ),
      ),
      if (_busy && _total > 0) ...[
        const SizedBox(height: 12),
        ProgressBar(value: _imported / _total),
      ],
      if (!_busy && _heartRateDroppedCount > 0) ...[
        const SizedBox(height: 8),
        HeartRateNotKeptNote(
          message: l10n.importHeartRateNotKept(_heartRateDroppedCount),
          onGiveConsent: () => openHealthConsent(context,
              api: widget.apiClient,
              settingsSync: widget.settingsSync,
              preferences: widget.preferences),
        ),
      ],
      if (!_busy && _cloudPushDeferredCount > 0) ...[
        const SizedBox(height: 8),
        Text(
          l10n.importStatusCloudPushDeferred(_cloudPushDeferredCount),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            height: 1.4,
          ),
        ),
      ],
      if (_errors.isNotEmpty) ...[
        const SizedBox(height: 12),
        const Divider(),
        const SizedBox(height: 8),
        Text(l10n.importErrorsHeader,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            )),
        const SizedBox(height: 4),
        ..._errors.take(10).map((w) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: w.kind == RestoreWarningKind.healthDataNoConsent
                  ? HeartRateNotKeptNote(
                      message: restoreWarningText(l10n, w),
                      onGiveConsent: () => openHealthConsent(context,
                          api: widget.apiClient,
                          settingsSync: widget.settingsSync,
                          preferences: widget.preferences),
                    )
                  : Text(restoreWarningText(l10n, w),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      )),
            )),
        if (_errors.length > 10)
          Text(l10n.importErrorsMore(_errors.length - 10),
              style: theme.textTheme.bodySmall),
      ],
    ];
  }

  /// What the import could not read, in a card of its own under the one it
  /// started from.
  List<Widget> _failuresFor(_ImportSource source) =>
      _source != source || _busy || _failures.isEmpty
          ? const []
          : [
              const SizedBox(height: 16),
              ImportFailureReport(
                log: _failures,
                provider: _failureProvider,
                onDismiss: () =>
                    setState(() => _failures = newImportFailureLog()),
              ),
            ];
}

/// The platform health store's name as its vendor writes it in the reader's
/// locale — Apple's health app on iOS, Health Connect on Android. Caller
/// passes `Platform.isIOS` so it's unit-testable without
/// `debugDefaultTargetPlatformOverride` (which only affects the Flutter
/// target platform, not `dart:io`'s `Platform.isIOS`).
String healthLabelFor(AppLocalizations l10n, {required bool isIOS}) =>
    isIOS ? l10n.healthPlatformNameIos : l10n.healthPlatformNameAndroid;
