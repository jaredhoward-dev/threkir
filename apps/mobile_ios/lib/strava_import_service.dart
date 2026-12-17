import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'health_consent_gate.dart';
import 'import_failures.dart';
import 'import_queue_drain.dart';
import 'import_refusal.dart';
import 'local_run_store.dart';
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

  /// Photos the added runs have in the archive. They are not imported.
  final int photos;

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
        heartRateDropped: heartRateDropped,
        firstRun: firstRun,
        lastRun: lastRun,
        error: error,
      );

  StravaImportProgress after(StravaArchiveBatch batch,
      {required Set<String> saved, required int heartRateDropped}) {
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

  /// Runs saved on this phone that the server does not have yet.
  int get toUpload => _store.queuedImportCount;

  String? _path;
  Future<void>? _running;

  /// Launches that tried to carry on from the row now saved. An activity that
  /// takes the app down with it must not do so on every launch.
  int _tries = 0;
  static const _maxTries = 2;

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
    _set(const StravaImportProgress());
    await _deleteState();
  }

  void _run(ApiClient? api) {
    final running = _import(api);
    _running = running;
    unawaited(running.whenComplete(() {
      if (identical(_running, running)) _running = null;
    }));
  }

  Future<void> _import(ApiClient? api) async {
    try {
      if (_progress.phase != StravaImportPhase.uploading) await _read(api);
      _set(_progress.copyWith(phase: StravaImportPhase.uploading));
      await _writeState();
      await _upload(api);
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
    final consented = await healthDataConsented(api);
    final archive = await StravaArchive.open(
      File(_path!),
      startRow: _progress.nextRow,
      knownIds: knownIds,
      efforts: here,
    );
    try {
      _set(_progress.copyWith(
          phase: StravaImportPhase.reading, rows: archive.rowCount));
      await _writeState();
      while (true) {
        final batch = await archive.next();
        if (batch == null) break;
        var runs = batch.runs;
        var dropped = 0;
        // Known absent: the runs are stored without heart rate. Unknown
        // (offline): kept on this device, stripped by the upload (§ 2514).
        if (consented == false) {
          dropped = runs.where(runHasHeartRate).length;
          runs = [for (final r in runs) runWithoutHeartRate(r)];
        }
        final saved = await _store.saveImportedRuns(runs);
        for (final f in batch.failures) {
          if (_failures.items.length < kMaxRecordedImportFailures) {
            _failures.items.add(f);
          } else {
            _failures.truncated++;
          }
        }
        _set(_progress.after(batch, saved: saved, heartRateDropped: dropped));
        _tries = 0;
        await _writeState();
      }
    } finally {
      await archive.close();
    }
  }

  Future<void> _upload(ApiClient? api) async {
    if (api?.userId == null || toUpload == 0) return;
    // The store notifies as each batch lands; pass it on for the count.
    _store.addListener(notifyListeners);
    try {
      await drainImportQueue(api!, _store);
    } finally {
      _store.removeListener(notifyListeners);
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
        'heart_rate_dropped': p.heartRateDropped,
        'first_run': p.firstRun?.toIso8601String(),
        'last_run': p.lastRun?.toIso8601String(),
        'failures': [
          for (final f in _failures.items)
            {
              'name': f.name,
              'started_at': f.startedAt,
              'reason': f.reason.name,
              'detail': f.detail,
            },
        ],
        'failures_truncated': _failures.truncated,
      });
    } catch (e) {
      debugPrint('Strava import: position not saved: $e');
    }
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
      final failures = newImportFailureLog()
        ..truncated = j['failures_truncated'] as int;
      for (final f in (j['failures'] as List).cast<Map<String, dynamic>>()) {
        failures.items.add(ImportFailure(
          name: f['name'] as String,
          startedAt: f['started_at'] as String?,
          reason: ImportFailureReason.values.byName(f['reason'] as String),
          detail: f['detail'] as String,
        ));
      }
      DateTime? date(String key) =>
          j[key] == null ? null : DateTime.parse(j[key] as String);
      return (
        path: j['path'] as String?,
        tries: j['tries'] as int,
        failures: failures,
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
