import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'exif_strip.dart';
import 'health_consent_gate.dart';
import 'import_failures.dart';
import 'import_queue_drain.dart';
import 'import_refusal.dart';
import 'local_run_store.dart';
import 'run_notice_log.dart';
import 'strava_gear.dart';
import 'imported_run_id.dart';
import 'strava_importer.dart';
import 'strava_photo_id.dart';

enum StravaImportPhase { idle, opening, reading, uploading, done, failed }

/// Where a Strava archive import has got to, and its result once it is over.
class StravaImportProgress {
  const StravaImportProgress({
    this.phase = StravaImportPhase.idle,
    this.rows = 0,
    this.nextRow = 0,
    this.added = 0,
    this.alreadyHere = 0,
    this.leftOut = const {},
    this.photos = 0,
    this.filledMaps = 0,
    this.shownMaps = 0,
    this.filledPhotos = 0,
    this.missingPhotos = 0,
    this.heartRateDropped = 0,
    this.firstRun,
    this.lastRun,
    this.error,
  });

  final StravaImportPhase phase;

  /// Activities in the archive, of every kind.
  final int rows;

  /// How many of them have been read.
  final int nextRow;
  final int added;
  final int alreadyHere;
  final Map<StravaLeftOutKind, int> leftOut;

  /// Photos importing this archive again will not bring: a file the EXIF strip
  /// cannot clean, one the archive lacks, or past the limit.
  final int photos;

  /// Runs that were already here without a map, and have one now.
  final int filledMaps;

  /// Those of [filledMaps] that people other than the runner can see.
  final int shownMaps;

  /// Photos added to runs that were already here and still owed them.
  final int filledPhotos;

  /// Runs that are here with photos still in the archive, less those held by
  /// their map: [StravaImportService.missingPhotos] is the count to show.
  final int missingPhotos;

  /// Runs kept without heart rate, for want of health-data consent.
  final int heartRateDropped;

  /// The earliest and latest start among the added runs.
  final DateTime? firstRun;
  final DateTime? lastRun;

  /// What ended the import, when [phase] is [StravaImportPhase.failed].
  final Object? error;

  bool get running =>
      phase == StravaImportPhase.opening ||
      phase == StravaImportPhase.reading ||
      phase == StravaImportPhase.uploading;

  int get leftOutTotal => leftOut.values.fold(0, (a, b) => a + b);

  StravaImportProgress copyWith({
    StravaImportPhase? phase,
    int? rows,
    Object? error,
  }) =>
      StravaImportProgress(
        phase: phase ?? this.phase,
        rows: rows ?? this.rows,
        nextRow: nextRow,
        added: added,
        alreadyHere: alreadyHere,
        leftOut: leftOut,
        photos: photos,
        filledMaps: filledMaps,
        shownMaps: shownMaps,
        filledPhotos: filledPhotos,
        missingPhotos: missingPhotos,
        heartRateDropped: heartRateDropped,
        firstRun: firstRun,
        lastRun: lastRun,
        error: error,
      );

  StravaImportProgress withPhotos(
          {int filled = 0, required int missing, int lost = 0}) =>
      StravaImportProgress(
        phase: phase,
        rows: rows,
        nextRow: nextRow,
        added: added,
        alreadyHere: alreadyHere,
        leftOut: leftOut,
        photos: photos + lost,
        filledMaps: filledMaps,
        shownMaps: shownMaps,
        filledPhotos: filledPhotos + filled,
        missingPhotos: missingPhotos + missing,
        heartRateDropped: heartRateDropped,
        firstRun: firstRun,
        lastRun: lastRun,
        error: error,
      );

  StravaImportProgress after(StravaArchiveBatch batch,
      {required Set<String> saved,
      required int heartRateDropped,
      required int filledMaps,
      required int shownMaps}) {
    final counts = {...leftOut};
    batch.leftOut.forEach((k, n) => counts[k] = (counts[k] ?? 0) + n);
    var first = firstRun;
    var last = lastRun;
    for (final r in batch.runs) {
      if (!saved.contains(r.id)) continue;
      if (first == null || r.startedAt.isBefore(first)) first = r.startedAt;
      if (last == null || r.startedAt.isAfter(last)) last = r.startedAt;
    }
    return StravaImportProgress(
      phase: phase,
      rows: rows,
      nextRow: batch.nextRow,
      added: added + saved.length,
      alreadyHere:
          alreadyHere + batch.alreadyHere + batch.runs.length - saved.length,
      leftOut: counts,
      photos: photos + batch.photos,
      filledMaps: this.filledMaps + filledMaps,
      shownMaps: this.shownMaps + shownMaps,
      filledPhotos: filledPhotos,
      missingPhotos: missingPhotos,
      heartRateDropped: this.heartRateDropped + heartRateDropped,
      firstRun: first,
      lastRun: last,
    );
  }
}

/// The app's one Strava archive import.
///
/// It belongs to the run store, not to a screen: leaving the import screen,
/// or the whole tab, changes nothing, and coming back shows where it has got
/// to. Each batch is on disk before the next is read, with the row it ended
/// at, so a killed app carries on from there the next time it opens. No
/// foreground service keeps it alive in the background; it asks for no
/// permission the app does not have (decisions § 3019).
class StravaImportService extends ChangeNotifier {
  StravaImportService._(this._store, this._stateFile);

  static final _services = Expando<StravaImportService>();

  /// The import for [store]. The screen and the launch that resumes one have
  /// to reach the same object.
  static StravaImportService of(LocalRunStore store) =>
      _services[store] ??= StravaImportService._(store, _defaultStateFile);

  @visibleForTesting
  static void debugUseStateFile(LocalRunStore store, File file) =>
      _services[store] = StravaImportService._(store, () async => file);

  static Future<File> _defaultStateFile() async => File(
      '${(await getApplicationSupportDirectory()).path}/strava_import.json');

  final LocalRunStore _store;
  final Future<File> Function() _stateFile;

  StravaImportProgress _progress = const StravaImportProgress();
  StravaImportProgress get progress => _progress;

  ImportFailureLog _failures = newImportFailureLog();
  ImportFailureLog get failures => _failures;

  /// Runs added without their map because their own file in the archive
  /// will not unpack. Not failures: the run is here, and reading the archive
  /// again cannot give it a map (decisions § 3239).
  ImportFailureLog _unreadableMaps = newImportFailureLog();
  ImportFailureLog get unreadableMaps => _unreadableMaps;

  /// Runs already here whose map the archive has and that could not be given
  /// it this time. Choosing the same file again tries just those again.
  ImportFailureLog _missingMaps = newImportFailureLog();
  ImportFailureLog get missingMaps => _missingMaps;

  /// Runs without a map whose file in the archive has one that is not theirs by
  /// its time or distance, so they were not given it (decisions § 3657).
  ImportFailureLog _unfitMaps = newImportFailureLog();
  ImportFailureLog get unfitMaps => _unfitMaps;

  /// Runs that keep a map shorter than the file's, because other people can see
  /// them (decisions § 3764).
  ImportFailureLog _sharedMaps = newImportFailureLog();
  ImportFailureLog get sharedMaps => _sharedMaps;

  /// Runs on the account whose map it can never hold.
  ImportFailureLog _tooLargeMaps = newImportFailureLog();

  /// Runs whose map is larger than the account can hold: those in the last
  /// pass, and those an import added that wait on this phone for the runner to
  /// send them without it (decisions § 3388).
  ImportFailureLog get tooLargeMaps {
    final log = newImportFailureLog()
      ..items.addAll(_tooLargeMaps.items)
      ..truncated = _tooLargeMaps.truncated;
    for (final s in _store.blockedSummaries) {
      if (!_waitsOnMap(s.id) ||
          !(s.externalId?.startsWith('strava:') ?? false)) {
        continue;
      }
      if (log.items.length >= kMaxRecordedImportFailures) {
        log.truncated++;
        continue;
      }
      log.items.add(ImportFailure(
        name: s.title ?? s.externalId!.substring('strava:'.length),
        startedAt: s.startedAt.toIso8601String(),
        reason: ImportFailureReason.tooLarge,
        detail: '',
      ));
    }
    return log;
  }

  /// What the result is drawn from: a run sent without its map leaves
  /// [tooLargeMaps] and [photosHeldByMap] with no import running.
  late final Listenable resultChanges = Listenable.merge([this, _store]);

  /// Runs with photos in the archive that waited on this phone for their map
  /// when the photos were sent.
  List<String> _photosHeld = [];

  /// How many of them still wait. Choosing the file again brings their photos
  /// only once the runner has sent the run without its map.
  int get photosHeldByMap => _photosHeld.where(_waitsOnMap).length;

  /// Runs here with photos the same file, chosen again, can still give.
  int get missingPhotos {
    final here = {for (final s in _store.summaries) s.id};
    return _progress.missingPhotos +
        _photosHeld.where((id) => here.contains(id) && !_waitsOnMap(id)).length;
  }

  bool _waitsOnMap(String runId) =>
      _store.blockedReason(runId) == RunPushBlockReason.trackTooLarge;

  /// Runs saved on this phone that the server does not have yet.
  int get toUpload => _store.queuedImportCount;

  /// Runs of the archive the account did not take, because they are in Recently
  /// deleted. Counted by the upload queue, which may run long after the import
  /// (decisions § 3402).
  int get inTrash => _store
      .noticesOf(RunNotice.leftOutOfStrava, _store.currentUserIdProvider?.call())
      .length;

  /// Whether the import's card is there to say what became of it: not once it
  /// was closed, though its runs may still be going up.
  Future<bool> hasCard() async =>
      _progress.phase != StravaImportPhase.idle || await _readState() != null;

  void _forgetInTrash() {
    final owner = _store.currentUserIdProvider?.call();
    if (owner == null) return;
    const kind = RunNotice.leftOutOfStrava;
    _store.clearNotices(kind, _store.noticesOf(kind, owner), owner);
  }

  /// Gear and photos of the runs added, attached once each run is on the
  /// server. Saved with the position, so a killed app still attaches them.
  List<StravaRunExtras> _extras = [];

  /// External ids of the archive's rows that were already here. What each is
  /// owed is asked once the queue is up: a run still waiting on this phone
  /// says so on the server only then.
  List<String> _knownRows = [];

  String? _path;
  Future<void>? _running;

  /// Who the import in hand is for, null when it was started signed out.
  String? _account;

  /// Launches that tried to carry on from the row now saved. An activity that
  /// takes the app down with it must not do so on every launch.
  int _tries = 0;
  static const _maxTries = 2;

  /// The import in hand belongs to an account that has been deleted: it saves
  /// nothing more, neither runs nor its position.
  bool _abandoned = false;

  /// Completes when the import in hand is over.
  @visibleForTesting
  Future<void>? get debugRunning => _running;

  void _set(StravaImportProgress progress) {
    _progress = progress;
    notifyListeners();
  }

  /// Import the archive at [path]. Ignored while another is running.
  void start(String path, {ApiClient? api}) {
    if (_progress.running) return;
    _path = path;
    _account = _store.currentUserIdProvider?.call();
    _failures = newImportFailureLog();
    _unreadableMaps = newImportFailureLog();
    _missingMaps = newImportFailureLog();
    _unfitMaps = newImportFailureLog();
    _sharedMaps = newImportFailureLog();
    _tooLargeMaps = newImportFailureLog();
    _photosHeld = [];
    _extras = [];
    _knownRows = [];
    _tries = 0;
    _forgetInTrash();
    _set(const StravaImportProgress(phase: StravaImportPhase.opening));
    _run(api);
  }

  /// Carry on with an import the app was killed in, and show a finished one
  /// nobody has dismissed. Call once at launch.
  Future<void> resume({ApiClient? api}) async {
    if (_progress.phase != StravaImportPhase.idle) return;
    final saved = await _readState();
    if (saved == null || _progress.phase != StravaImportPhase.idle) return;
    _path = saved.path;
    _account = saved.owner;
    _failures = saved.failures;
    _unreadableMaps = saved.unreadableMaps;
    _missingMaps = saved.missingMaps;
    _unfitMaps = saved.unfitMaps;
    _sharedMaps = saved.sharedMaps;
    _tooLargeMaps = saved.tooLargeMaps;
    _photosHeld = saved.photosHeld;
    _extras = saved.extras;
    _knownRows = saved.knownRows;
    final path = saved.path;
    if (saved.progress.phase == StravaImportPhase.reading &&
        (path == null || !File(path).existsSync())) {
      // The system cleared the copy it gave us. What was read is kept, and
      // picking the file again finds the rest.
      _set(saved.progress.copyWith(
          phase: StravaImportPhase.failed,
          error: const FileSystemException('the archive is gone')));
      return;
    }
    if (saved.progress.phase == StravaImportPhase.reading &&
        saved.tries >= _maxTries) {
      _set(saved.progress.copyWith(
          phase: StravaImportPhase.failed,
          error: StateError('stopped at row ${saved.progress.nextRow}')));
      return;
    }
    _tries = saved.tries + 1;
    _set(saved.progress);
    if (saved.progress.running) _run(api);
  }

  void dismissFailures() {
    _failures = newImportFailureLog();
    notifyListeners();
    unawaited(_writeState());
  }

  /// Put the result away.
  Future<void> dismiss() async {
    if (_progress.running) return;
    _failures = newImportFailureLog();
    _unreadableMaps = newImportFailureLog();
    _missingMaps = newImportFailureLog();
    _unfitMaps = newImportFailureLog();
    _sharedMaps = newImportFailureLog();
    _tooLargeMaps = newImportFailureLog();
    _photosHeld = [];
    _extras = [];
    _knownRows = [];
    _forgetInTrash();
    _set(const StravaImportProgress());
    await _deleteState();
  }

  void _run(ApiClient? api) {
    final running = _import(api);
    _running = running;
    unawaited(running.whenComplete(() {
      if (identical(_running, running)) _running = null;
      _abandoned = false;
    }));
  }

  /// Stop [userId]'s import and remove its saved position and the archive
  /// copy, once the server has confirmed the account deleted. Another
  /// account's import, and one started signed out, are left alone. False when
  /// the import did not stop in time or its position is still there.
  Future<bool> eraseOwner(String userId) async {
    final file = await _stateFile();
    Object? saved;
    try {
      if (file.existsSync()) saved = jsonDecode(await file.readAsString());
    } on FormatException catch (e) {
      debugPrint('Strava import: position not readable: $e');
    }
    final owner = saved is Map ? saved['owner'] : null;
    final running = _running;
    final runningIsTheirs =
        running != null &&
            (_account ?? _store.currentUserIdProvider?.call()) == userId;
    if (owner != userId && !runningIsTheirs) return true;
    if (running != null) {
      _abandoned = true;
      try {
        await running.timeout(const Duration(seconds: 10));
      } on TimeoutException {
        debugPrint('Strava import: still running after its account went');
        return false;
      }
    }
    if (_path == null && saved is Map && saved['path'] is String) {
      _path = saved['path'] as String;
    }
    await _deleteArchive();
    _path = null;
    await dismiss();
    return !file.existsSync();
  }

  Future<void> _import(ApiClient? api) async {
    try {
      if (_progress.phase != StravaImportPhase.uploading) await _read(api);
      if (_abandoned) {
        _set(const StravaImportProgress());
        return;
      }
      _set(_progress.copyWith(phase: StravaImportPhase.uploading));
      await _writeState();
      await _upload(api);
      _store.requireAccount(_account);
      await _findOwed(api);
      await _attachExtras(api);
      _set(_progress.copyWith(phase: StravaImportPhase.done));
      await _writeState();
      await _deleteArchive();
    } catch (e) {
      debugPrint('Strava import failed: $e');
      _set(_progress.copyWith(phase: StravaImportPhase.failed, error: e));
      // An archive that cannot be read will not read next time either. Any
      // other failure leaves the saved position, so the next launch tries.
      if (e is ImportRefused) await _deleteState();
    }
  }

  Future<void> _read(ApiClient? api) async {
    final here = <TimedEffort>[
      for (final s in _store.summaries)
        if (s.source != RunSource.strava)
          (
            startedAt: s.startedAt,
            distanceMetres: s.distanceMetres,
            duration: s.duration,
          ),
    ];
    final fromStrava = <TimedEffort>[
      for (final s in _store.summaries)
        if (s.source == RunSource.strava)
          (
            startedAt: s.startedAt,
            distanceMetres: s.distanceMetres,
            duration: s.duration,
          ),
    ];
    final heldHere = {for (final s in _store.summaries) s.id};
    final knownIds = {
      for (final s in _store.summaries) ?s.externalId,
    };
    // Runs from web or the Strava link may not have reached this phone.
    // Without a connection the upload still refuses to write over one.
    if (api?.userId != null) {
      try {
        for (final r in await api!.fetchOwnedRunIdentities()) {
          if (r.externalId case final id?) knownIds.add(id);
          // Already compared above, by the rule for its own source.
          if (heldHere.contains(r.id)) continue;
          (r.source == RunSource.strava ? fromStrava : here).add((
            startedAt: r.startedAt,
            distanceMetres: r.distanceMetres,
            duration: r.duration,
          ));
        }
      } catch (e) {
        debugPrint('Strava import: server runs not read: $e');
      }
    }
    var withoutMap = const <String, String>{};
    if (api?.userId != null) {
      try {
        withoutMap = await api!.fetchRunIdsWithoutTrack('strava:');
      } catch (e) {
        debugPrint('Strava import: runs without a map not read: $e');
      }
    }
    final consented = await healthDataConsented(api);
    var doubtful = const <String, DoubtfulMap>{};
    if (api?.userId != null) {
      try {
        doubtful = {
          for (final e in (await api!.fetchDoubtfulMaps('strava:')).entries)
            // Without consent no run has heart rate, so its lack says nothing.
            if (e.value.missing ||
                e.value.mayBeShort ||
                consented == true)
              e.key: e.value,
        };
      } catch (e) {
        debugPrint('Strava import: stored maps not looked for: $e');
      }
    }
    final archive = await StravaArchive.open(
      File(_path!),
      userId: _account ?? api?.userId,
      startRow: _progress.nextRow,
      knownIds: knownIds,
      withoutMap: {
        ...withoutMap.keys,
        for (final e in doubtful.entries)
          if (e.value.missing) e.key,
      },
      unsureMap: {
        for (final e in doubtful.entries)
          if (!e.value.missing && e.value.noHeartRate && consented == true)
            e.key,
      },
      shortMap: {
        for (final e in doubtful.entries)
          if (!e.value.missing && e.value.mayBeShort) e.key,
      },
      efforts: here,
      stravaEfforts: fromStrava,
    );
    try {
      _set(_progress.copyWith(
          phase: StravaImportPhase.reading, rows: archive.rowCount));
      await _writeState();
      while (true) {
        final batch = await archive.next();
        if (batch == null || _abandoned) break;
        var runs = batch.runs;
        var heartRate = batch.heartRate;
        var dropped = 0;
        // Known absent: the runs are stored without heart rate. Unknown
        // (offline): kept on this device, stripped by the upload (§ 2514).
        if (consented == false) {
          dropped = runs
              .where((r) => runHasHeartRate(r) || heartRate.containsKey(r.id))
              .length;
          runs = [for (final r in runs) runWithoutHeartRate(r)];
          heartRate = const {};
        }
        final saved =
            await _store.saveImportedRuns(runs,
                heartRate: heartRate, readFor: _account);
        _extras.addAll([
          for (final x in batch.extras)
            if (saved.contains(x.runId)) x,
        ]);
        _knownRows.addAll(batch.knownRows);
        for (final f in batch.failures) {
          if (_failures.items.length < kMaxRecordedImportFailures) {
            _failures.items.add(f);
          } else {
            _failures.truncated++;
          }
        }
        for (final f in batch.unreadableMaps) {
          if (_unreadableMaps.items.length < kMaxRecordedImportFailures) {
            _unreadableMaps.items.add(f);
          } else {
            _unreadableMaps.truncated++;
          }
        }
        final filled = await _fillMaps(
            api, batch.mapsFound, withoutMap, doubtful,
            consented: consented);
        _set(_progress.after(batch,
            saved: saved,
            heartRateDropped: dropped,
            filledMaps: filled.maps,
            shownMaps: filled.shown));
        _tries = 0;
        await _writeState();
      }
    } finally {
      await archive.close();
    }
  }

  /// Give runs already on the server without a map, or whose stored map is
  /// lost or only the first track of its file, the one the archive has. A run
  /// without a map whose copy on this phone holds a track is left alone: sync is what sends that, unless the
  /// track is held back, which nothing sends. The phone's own track is never
  /// sent from here: it may be from before a crop on Strava, under the figures
  /// of after (decisions § 3657). When it was that same first track, it takes
  /// the whole one too. Returns how many it gave, and how many of
  /// those runs other people can see.
  Future<({int maps, int shown})> _fillMaps(
      ApiClient? api,
      List<StravaMapFound> found,
      Map<String, String> withoutMap, Map<String, DoubtfulMap> doubtful,
      {required bool? consented}) async {
    final filled = <String>[];
    final whole = <String, StravaMapFound>{};
    var shown = 0;
    for (final map in found) {
      final (:run, :elapsed, :firstTrack) = map;
      if (api == null || _abandoned) break;
      final named = doubtful[run.externalId];
      final id = withoutMap[run.externalId] ?? named?.id;
      if (id == null) continue;
      try {
        final here = named == null ? await _store.runById(id) : null;
        if (here != null && runLeavingPhone(here).track.isNotEmpty) continue;
        switch (await api.attachImportedTrack(
            runId: id,
            from: run,
            elapsed: elapsed,
            firstTrack: firstTrack)) {
          case TrackAttach.stored:
            filled.add(id);
            if (firstTrack != null) whole[id] = map;
          case TrackAttach.storedAndShown:
            filled.add(id);
            if (firstTrack != null) whole[id] = map;
            shown++;
          case TrackAttach.unfit:
            _recordMap(_unfitMaps, run, 'the map does not fit the run');
          case TrackAttach.shared:
            _recordMap(_sharedMaps, run,
                'others can see the run, so its short map was kept');
          case TrackAttach.alreadyThere || TrackAttach.noRun:
            break;
        }
      } catch (e) {
        if (named != null && !named.missing) {
          debugPrint('Strava import: the map of $id was not looked at: $e');
          continue;
        }
        _recordMap(
            e is TrackTooLargeException ? _tooLargeMaps : _missingMaps, run, e);
      }
    }
    if (filled.isNotEmpty) {
      try {
        final pulled = await api!.getRunsByIds(filled);
        await _store.saveManyFromRemote([
          for (final run in pulled)
            if (whole[run.id] case (run: final from, :final firstTrack?, elapsed: _)
                when isSameTrack(
                    (await _store.runById(run.id))?.track ?? const [],
                    firstTrack))
              _withTrack(run,
                  (consented == false ? runWithoutHeartRate(from) : from).track)
            else
              run,
        ]);
      } catch (e) {
        debugPrint('Strava import: filled runs not read back: $e');
      }
    }
    return (maps: filled.length, shown: shown);
  }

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

  static void _recordMap(ImportFailureLog log, Run run, Object error) =>
      recordImportFailure(
        log,
        name: run.metadata?[MetadataKeys.title] as String? ??
            '${run.metadata?[MetadataKeys.stravaId]}',
        startedAt: run.startedAt.toIso8601String(),
        error: error,
      );

  Future<void> _upload(ApiClient? api) async {
    if (api?.userId == null ||
        (toUpload == 0 && !_store.hasImportedHeartRate)) {
      return;
    }
    // The store notifies as each batch lands; pass it on for the count.
    _store.addListener(notifyListeners);
    try {
      await drainImportQueue(api!, _store, stop: () => _abandoned);
    } finally {
      _store.removeListener(notifyListeners);
    }
  }

  /// Queue the photos the archive's runs that were already here still lack.
  Future<void> _findOwed(ApiClient? api) async {
    if (_knownRows.isEmpty || _abandoned) return;
    var onServer = const <String, ({String id, List<String> photos})>{};
    if (api?.userId != null) {
      try {
        onServer = await api!.fetchRunsOwedPhotos('strava:');
      } catch (e) {
        debugPrint('Strava import: runs owed photos not read: $e');
      }
    }
    final queued = {for (final x in _extras) x.runId};
    final localIds = {
      for (final s in _store.summaries) ?s.externalId: s.id,
    };
    for (final row in _knownRows) {
      final owed = onServer[row];
      final id = owed?.id ?? localIds[row];
      if (id == null) continue;
      var photos = owed?.photos ?? const <String>[];
      if (owed == null &&
          (_store.isQueuedImport(id) || _waitsOnMap(id))) {
        final local = (await _store.runById(id))
            ?.metadata?[MetadataKeys.importPendingPhotos];
        if (local is List) photos = local.whereType<String>().toList();
      }
      if (photos.isEmpty || !queued.add(id)) continue;
      _extras.add(StravaRunExtras(
          runId: id, gear: '', photos: photos, owed: owed != null));
    }
    _knownRows = [];
    await _writeState();
  }

  /// Follow the runs read before an account took them up to the ids it gave
  /// them ([takeUpImports]), or their shoes and photos would wait on a run that
  /// is no longer here.
  void _followTakenUpRuns() {
    if (_extras.every((x) => x.owed || _store.hasRun(x.runId))) return;
    final moved = {
      for (final s in _store.summaries)
        if (s.externalId case final ext? when ext.startsWith('strava:'))
          stableRunIdFromExternalId(ext): s.id,
    };
    _extras = [
      for (final x in _extras)
        x.owed || _store.hasRun(x.runId)
            ? x
            : x.forRun(moved[x.runId] ?? x.runId),
    ];
  }

  /// Runs read at a time to attach: their photos are in memory together.
  static const _attachBatch = 10;

  /// Give the added runs that reached the server their shoe and photos.
  ///
  /// Auxiliary (L4): a shoe or a photo that fails never fails its run or the
  /// import; a run a photo of which fails to upload is counted, and keeps the
  /// list of what it is owed for the next pass. A photo this archive does not
  /// hold stays owed too, and one that can never be stored does not; both are
  /// counted as not imported. A run still waiting to upload
  /// when the import ends, because the phone went offline, gets neither, and
  /// is counted too.
  Future<void> _attachExtras(ApiClient? api) async {
    final path = _path;
    if (_extras.isEmpty) return;
    _followTakenUpRuns();
    if (api?.userId == null || path == null || !File(path).existsSync()) {
      _missRest();
      return;
    }
    var shoes = <ShoeLike>[];
    if (_extras.any((x) => x.gear.trim().isNotEmpty)) {
      try {
        shoes = [
          for (final row in await api!.fetchMyGearWithDistance())
            if (shoeFromRow(row) case final shoe?) shoe,
        ];
      } catch (e) {
        debugPrint('Strava import: shoes not read: $e');
      }
    }
    while (_extras.isNotEmpty && !_abandoned) {
      _store.requireAccount(_account);
      final chunk = _extras.take(_attachBatch).toList();
      final landed = [
        for (final x in chunk)
          if (x.owed ||
              (_store.isSynced(x.runId) && !_store.isQueuedImport(x.runId)))
            x,
      ];
      var filled = 0;
      var lost = 0;
      var missing = _missed(chunk.where((x) => !landed.contains(x)));
      final byShoe = <String, List<String>>{};
      for (final x in landed) {
        final shoe = matchStravaShoe(x.gear, shoes);
        if (shoe != null) (byShoe[shoe] ??= []).add(x.runId);
      }
      for (final e in byShoe.entries) {
        try {
          await api!.addGearToRuns(e.key, e.value);
        } catch (err) {
          debugPrint('Strava import: shoe not set on ${e.value.length}: $err');
        }
      }
      final wanted = [for (final x in landed) ...x.photos];
      Map<String, Uint8List>? bytes = const {};
      if (wanted.isNotEmpty) {
        try {
          bytes = await Isolate.run(() => readStravaArchiveMembers(path, wanted));
        } catch (e) {
          bytes = null;
          debugPrint('Strava import: photos not read: $e');
        }
      }
      for (final x in landed) {
        if (x.photos.isEmpty) continue;
        final left = <String>[];
        var failed = false;
        for (final path in x.photos) {
          if (_abandoned) return;
          final raw = bytes?[path];
          if (bytes != null && raw == null) {
            lost++;
            left.add(path);
            continue;
          }
          switch (raw == null
              ? null
              : await _uploadPhoto(api!, x.runId, path, raw)) {
            case PhotoAdd.added:
              if (x.owed) filled++;
            case PhotoAdd.alreadyThere:
              break;
            case PhotoAdd.unusable:
              lost++;
            case null:
              failed = true;
              left.add(path);
          }
        }
        if (failed) missing++;
        if (left.length == x.photos.length) continue;
        await _recordOwed(api!, x.runId, left);
      }
      _extras = _extras.skip(chunk.length).toList();
      _set(_progress.withPhotos(filled: filled, missing: missing, lost: lost));
      await _writeState();
    }
  }

  void _missRest() {
    final missing = _missed(_extras);
    _extras = [];
    _set(_progress.withPhotos(missing: missing));
  }

  /// How many of [waiting] are owed photos, less those their map holds here,
  /// which are kept apart.
  int _missed(Iterable<StravaRunExtras> waiting) {
    var missing = 0;
    for (final x in waiting) {
      if (x.photos.isEmpty) continue;
      if (_waitsOnMap(x.runId)) {
        _photosHeld.add(x.runId);
      } else {
        missing++;
      }
    }
    return missing;
  }

  Future<void> _recordOwed(
      ApiClient api, String runId, List<String> left) async {
    for (var tries = 0; tries < 2 && !_abandoned; tries++) {
      try {
        return await api.setImportPendingPhotos(runId, left);
      } catch (e) {
        debugPrint('Strava import: photos still owed not recorded: $e');
      }
    }
  }

  /// Strip the photo's EXIF, GPS included, before it leaves the phone, as a
  /// photo added by hand is; one the strip cannot read is not sent. Null when
  /// the upload failed and may work another time.
  Future<PhotoAdd?> _uploadPhoto(
      ApiClient api, String runId, String path, Uint8List raw) async {
    final mime = detectImageMime(raw);
    if (mime == null) return PhotoAdd.unusable;
    try {
      return await api.addImportedRunPhoto(
        runId: runId,
        photoId: stravaPhotoId(runId, path),
        bytes: stripImageExif(raw, mime),
        contentType: mime,
        extension: imageExtensionForMime(mime),
      );
    } catch (e) {
      debugPrint('Strava import: a photo was not uploaded: $e');
      return null;
    }
  }

  /// The picker copies the archive into the app's cache, and it can be
  /// gigabytes. Nothing outside the app's own temporary folders is touched.
  Future<void> _deleteArchive() async {
    final path = _path;
    if (path == null) return;
    try {
      final temp = (await getTemporaryDirectory()).path;
      if (path.startsWith('$temp/')) await File(path).delete();
    } catch (e) {
      debugPrint('Strava import: archive copy not removed: $e');
    }
  }

  // -- the saved position ---------------------------------------------------

  Future<void> _writeState() async {
    if (_abandoned) return;
    final p = _progress;
    try {
      await writeJsonAtomic(await _stateFile(), {
        'v': 1,
        'path': _path,
        'owner': _account ?? _store.currentUserIdProvider?.call(),
        'phase': p.phase.name,
        'tries': _tries,
        'rows': p.rows,
        'next_row': p.nextRow,
        'added': p.added,
        'already_here': p.alreadyHere,
        'left_out': {for (final e in p.leftOut.entries) e.key.name: e.value},
        'photos': p.photos,
        'filled_maps': p.filledMaps,
        'shown_maps': p.shownMaps,
        'filled_photos': p.filledPhotos,
        'missing_photos': p.missingPhotos,
        'heart_rate_dropped': p.heartRateDropped,
        'first_run': p.firstRun?.toIso8601String(),
        'last_run': p.lastRun?.toIso8601String(),
        'failures': _failuresJson(_failures),
        'failures_truncated': _failures.truncated,
        'unreadable_maps': _failuresJson(_unreadableMaps),
        'unreadable_maps_truncated': _unreadableMaps.truncated,
        'missing_maps': _failuresJson(_missingMaps),
        'missing_maps_truncated': _missingMaps.truncated,
        'unfit_maps': _failuresJson(_unfitMaps),
        'unfit_maps_truncated': _unfitMaps.truncated,
        'shared_maps': _failuresJson(_sharedMaps),
        'shared_maps_truncated': _sharedMaps.truncated,
        'too_large_maps': _failuresJson(_tooLargeMaps),
        'too_large_maps_truncated': _tooLargeMaps.truncated,
        'photos_held': _photosHeld,
        'extras': [for (final x in _extras) x.toJson()],
        'known_rows': _knownRows,
      });
    } catch (e) {
      debugPrint('Strava import: position not saved: $e');
    }
  }

  static List<Map<String, Object?>> _failuresJson(ImportFailureLog log) => [
        for (final f in log.items)
          {
            'name': f.name,
            'started_at': f.startedAt,
            'reason': f.reason.name,
            'detail': f.detail,
          },
      ];

  static ImportFailureLog _failuresFromJson(Object? items, Object? truncated) {
    final log = newImportFailureLog()..truncated = truncated as int? ?? 0;
    for (final f in (items as List? ?? const []).cast<Map<String, dynamic>>()) {
      log.items.add(ImportFailure(
        name: f['name'] as String,
        startedAt: f['started_at'] as String?,
        reason: ImportFailureReason.values.byName(f['reason'] as String),
        detail: f['detail'] as String,
      ));
    }
    return log;
  }

  Future<void> _deleteState() async {
    try {
      final file = await _stateFile();
      if (file.existsSync()) await file.delete();
    } catch (e) {
      debugPrint('Strava import: position not cleared: $e');
    }
  }

  Future<
      ({
        String? path,
        String? owner,
        int tries,
        StravaImportProgress progress,
        ImportFailureLog failures,
        ImportFailureLog unreadableMaps,
        ImportFailureLog missingMaps,
        ImportFailureLog unfitMaps,
        ImportFailureLog sharedMaps,
        ImportFailureLog tooLargeMaps,
        List<String> photosHeld,
        List<StravaRunExtras> extras,
        List<String> knownRows,
      })?> _readState() async {
    try {
      final file = await _stateFile();
      if (!file.existsSync()) return null;
      final j = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      // Another account's import is not this one's to show or finish.
      final owner = j['owner'] as String?;
      if (owner != null && owner != _store.currentUserIdProvider?.call()) {
        return null;
      }
      final failures =
          _failuresFromJson(j['failures'], j['failures_truncated']);
      DateTime? date(String key) =>
          j[key] == null ? null : DateTime.parse(j[key] as String);
      return (
        path: j['path'] as String?,
        owner: owner,
        tries: j['tries'] as int,
        failures: failures,
        // A position saved before unreadable maps were kept apart has none.
        unreadableMaps: _failuresFromJson(
            j['unreadable_maps'], j['unreadable_maps_truncated']),
        missingMaps:
            _failuresFromJson(j['missing_maps'], j['missing_maps_truncated']),
        unfitMaps:
            _failuresFromJson(j['unfit_maps'], j['unfit_maps_truncated']),
        sharedMaps:
            _failuresFromJson(j['shared_maps'], j['shared_maps_truncated']),
        tooLargeMaps: _failuresFromJson(
            j['too_large_maps'], j['too_large_maps_truncated']),
        photosHeld: [...(j['photos_held'] as List? ?? const []).cast<String>()],
        // A position saved before photos and shoes were attached has none.
        extras: [
          for (final x in (j['extras'] as List? ?? const [])
              .cast<Map<String, dynamic>>())
            StravaRunExtras.fromJson(x),
        ],
        knownRows: [...(j['known_rows'] as List? ?? const []).cast<String>()],
        progress: StravaImportProgress(
          phase: StravaImportPhase.values.byName(j['phase'] as String),
          rows: j['rows'] as int,
          nextRow: j['next_row'] as int,
          added: j['added'] as int,
          alreadyHere: j['already_here'] as int,
          leftOut: {
            for (final e in (j['left_out'] as Map<String, dynamic>).entries)
              StravaLeftOutKind.values.byName(e.key): e.value as int,
          },
          photos: j['photos'] as int,
          filledMaps: j['filled_maps'] as int? ?? 0,
          shownMaps: j['shown_maps'] as int? ?? 0,
          filledPhotos: j['filled_photos'] as int? ?? 0,
          missingPhotos: j['missing_photos'] as int? ?? 0,
          heartRateDropped: j['heart_rate_dropped'] as int,
          firstRun: date('first_run'),
          lastRun: date('last_run'),
        ),
      );
    } catch (e) {
      debugPrint('Strava import: saved position unreadable: $e');
      return null;
    }
  }
}
