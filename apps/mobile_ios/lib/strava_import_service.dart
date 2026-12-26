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
import 'strava_gear.dart';
import 'strava_importer.dart';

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

  /// Photos the added runs have in the archive that were not imported.
  final int photos;

  /// Runs that were already here without a map, and have one now.
  final int filledMaps;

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
        heartRateDropped: heartRateDropped,
        firstRun: firstRun,
        lastRun: lastRun,
        error: error,
      );

  StravaImportProgress withPhotosMissed(int missed) => missed == 0
      ? this
      : StravaImportProgress(
          phase: phase,
          rows: rows,
          nextRow: nextRow,
          added: added,
          alreadyHere: alreadyHere,
          leftOut: leftOut,
          photos: photos + missed,
          filledMaps: filledMaps,
          heartRateDropped: heartRateDropped,
          firstRun: firstRun,
          lastRun: lastRun,
          error: error,
        );

  StravaImportProgress after(StravaArchiveBatch batch,
      {required Set<String> saved,
      required int heartRateDropped,
      required int filledMaps}) {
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

  /// Runs saved on this phone that the server does not have yet.
  int get toUpload => _store.queuedImportCount;

  /// Gear and photos of the runs added, attached once each run is on the
  /// server. Saved with the position, so a killed app still attaches them.
  List<StravaRunExtras> _extras = [];

  String? _path;
  Future<void>? _running;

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
    _failures = newImportFailureLog();
    _unreadableMaps = newImportFailureLog();
    _missingMaps = newImportFailureLog();
    _extras = [];
    _tries = 0;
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
    _failures = saved.failures;
    _unreadableMaps = saved.unreadableMaps;
    _missingMaps = saved.missingMaps;
    _extras = saved.extras;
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
    _extras = [];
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
        running != null && _store.currentUserIdProvider?.call() == userId;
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
    final here = <RunEffort>[
      for (final s in _store.summaries)
        (startedAt: s.startedAt, distanceMetres: s.distanceMetres),
    ];
    final knownIds = {
      for (final s in _store.summaries) ?s.externalId,
    };
    // Runs from web or the Strava link may not have reached this phone.
    // Without a connection the upload still refuses to write over one.
    if (api?.userId != null) {
      try {
        for (final r in await api!.fetchOwnedRunIdentities()) {
          here.add((startedAt: r.startedAt, distanceMetres: r.distanceMetres));
          if (r.externalId case final id?) knownIds.add(id);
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
    final archive = await StravaArchive.open(
      File(_path!),
      startRow: _progress.nextRow,
      knownIds: knownIds,
      withoutMap: withoutMap.keys.toSet(),
      efforts: here,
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
            await _store.saveImportedRuns(runs, heartRate: heartRate);
        _extras.addAll([
          for (final x in batch.extras)
            if (saved.contains(x.runId)) x,
        ]);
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
        final filled = await _fillMaps(api, batch.mapsFound, withoutMap);
        _set(_progress.after(batch,
            saved: saved, heartRateDropped: dropped, filledMaps: filled));
        _tries = 0;
        await _writeState();
      }
    } finally {
      await archive.close();
    }
  }

  /// Give runs already on the server without a map the one the archive has.
  /// A run whose copy on this phone holds a track is left alone: that track
  /// is the runner's, and sync is what sends it. Returns how many it gave.
  Future<int> _fillMaps(ApiClient? api, List<Run> found,
      Map<String, String> withoutMap) async {
    final filled = <String>[];
    for (final run in found) {
      if (api == null || _abandoned) break;
      final id = withoutMap[run.externalId];
      if (id == null) continue;
      try {
        if ((await _store.runById(id))?.track.isNotEmpty ?? false) continue;
        if (await api.attachImportedTrack(runId: id, from: run) ==
            TrackAttach.stored) {
          filled.add(id);
        }
      } catch (e) {
        recordImportFailure(
          _missingMaps,
          name: run.metadata?[MetadataKeys.title] as String? ??
              '${run.metadata?[MetadataKeys.stravaId]}',
          startedAt: run.startedAt.toIso8601String(),
          error: e,
        );
      }
    }
    if (filled.isNotEmpty) {
      try {
        await _store.saveManyFromRemote(await api!.getRunsByIds(filled));
      } catch (e) {
        debugPrint('Strava import: filled runs not read back: $e');
      }
    }
    return filled.length;
  }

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

  /// Runs read at a time to attach: their photos are in memory together.
  static const _attachBatch = 10;

  /// Give the added runs that reached the server their shoe and photos.
  ///
  /// Auxiliary (L4): a shoe or a photo that fails never fails its run or the
  /// import; a photo that does not land is counted as not imported. A run
  /// still waiting to upload when the import ends, because the phone went
  /// offline, gets neither, and its photos are counted too.
  Future<void> _attachExtras(ApiClient? api) async {
    final path = _path;
    if (_extras.isEmpty) return;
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
      final chunk = _extras.take(_attachBatch).toList();
      final landed = [
        for (final x in chunk)
          if (_store.isSynced(x.runId) && !_store.isQueuedImport(x.runId)) x,
      ];
      var missed = 0;
      for (final x in chunk) {
        if (!landed.contains(x)) missed += x.photos.length;
      }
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
      var bytes = const <String, Uint8List>{};
      if (wanted.isNotEmpty) {
        try {
          bytes = await Isolate.run(() => readStravaArchiveMembers(path, wanted));
        } catch (e) {
          debugPrint('Strava import: photos not read: $e');
        }
      }
      for (final x in landed) {
        for (var i = 0; i < x.photos.length; i++) {
          if (_abandoned) return;
          if (!await _uploadPhoto(api!, x.runId, bytes[x.photos[i]], i)) {
            missed++;
          }
        }
      }
      _extras = _extras.skip(chunk.length).toList();
      _set(_progress.withPhotosMissed(missed));
      await _writeState();
    }
  }

  void _missRest() {
    final missed = _extras.fold(0, (n, x) => n + x.photos.length);
    _extras = [];
    _set(_progress.withPhotosMissed(missed));
  }

  /// Strip the photo's EXIF, GPS included, before it leaves the phone, as a
  /// photo added by hand is; one the strip cannot read is not sent.
  Future<bool> _uploadPhoto(
      ApiClient api, String runId, Uint8List? raw, int position) async {
    if (raw == null) return false;
    final mime = detectImageMime(raw);
    if (mime == null) return false;
    try {
      await api.addRunPhoto(
        runId: runId,
        bytes: stripImageExif(raw, mime),
        contentType: mime,
        extension: imageExtensionForMime(mime),
        positionIdx: position,
      );
      return true;
    } catch (e) {
      debugPrint('Strava import: a photo was not uploaded: $e');
      return false;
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
        'owner': _store.currentUserIdProvider?.call(),
        'phase': p.phase.name,
        'tries': _tries,
        'rows': p.rows,
        'next_row': p.nextRow,
        'added': p.added,
        'already_here': p.alreadyHere,
        'left_out': {for (final e in p.leftOut.entries) e.key.name: e.value},
        'photos': p.photos,
        'filled_maps': p.filledMaps,
        'heart_rate_dropped': p.heartRateDropped,
        'first_run': p.firstRun?.toIso8601String(),
        'last_run': p.lastRun?.toIso8601String(),
        'failures': _failuresJson(_failures),
        'failures_truncated': _failures.truncated,
        'unreadable_maps': _failuresJson(_unreadableMaps),
        'unreadable_maps_truncated': _unreadableMaps.truncated,
        'missing_maps': _failuresJson(_missingMaps),
        'missing_maps_truncated': _missingMaps.truncated,
        'extras': [for (final x in _extras) x.toJson()],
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
        int tries,
        StravaImportProgress progress,
        ImportFailureLog failures,
        ImportFailureLog unreadableMaps,
        ImportFailureLog missingMaps,
        List<StravaRunExtras> extras,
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
        tries: j['tries'] as int,
        failures: failures,
        // A position saved before unreadable maps were kept apart has none.
        unreadableMaps: _failuresFromJson(
            j['unreadable_maps'], j['unreadable_maps_truncated']),
        missingMaps:
            _failuresFromJson(j['missing_maps'], j['missing_maps_truncated']),
        // A position saved before photos and shoes were attached has none.
        extras: [
          for (final x in (j['extras'] as List? ?? const [])
              .cast<Map<String, dynamic>>())
            StravaRunExtras.fromJson(x),
        ],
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
