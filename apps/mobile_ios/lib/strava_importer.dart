import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:core_models/core_models.dart';
import 'package:csv/csv.dart';
import 'package:flutter/foundation.dart';
import 'package:gpx_parser/gpx_parser.dart';

import 'cross_source_dedup.dart';
import 'embedded_bests.dart';
import 'heart_rate_series.dart';
import 'import_failures.dart';
import 'import_refusal.dart';
import 'imported_run_id.dart';
import 'zip_member.dart';

/// One activity's own file: its track, the device's distance at each point,
/// and the total the file itself states (a FIT session's, a trackless TCX's
/// laps), which is the run's distance only when there is no track, and
/// whether the file itself says the session was indoors (a FIT session's
/// `sub_sport`; a file that merely has no positions does not), and the heart
/// rate of a file that has no positions to carry it.
typedef _ActivityFile = ({
  Route route,
  List<double?>? distancesMetres,
  double? totalMetres,
  bool indoor,
  List<HeartRateSample> heartRate,
  String? exportedRunId,
  List<Waypoint>? firstTrack,
});

/// A track for a run already here. [elapsed] is how long the row says the
/// activity took with its stops, and [firstTrack] the first of the tracks the
/// run's was joined from, when there were several.
typedef StravaMapFound = ({
  Run run,
  Duration? elapsed,
  List<Waypoint>? firstTrack,
});

typedef _RowEffort = ({int index, TimedEffort effort});

/// A run read from its row and file, with the heart rate that is not along its
/// track and its Strava gear name.
typedef _RunRead = ({
  Run run,
  List<({int bpm, DateTime? timestamp})> series,
  String gear,
});

/// What an added run brings from the archive besides itself: its Strava gear
/// name and its photos, attached once the run is on the server.
class StravaRunExtras {
  final String runId;

  /// The `Activity Gear` cell, matched to a shoe at attach time.
  final String gear;

  /// Archive paths of the photos to upload, relative to `activities.csv`.
  final List<String> photos;

  /// The run was here before this import, which only brings the photos an
  /// earlier one could not.
  final bool owed;

  StravaRunExtras forRun(String id) =>
      StravaRunExtras(runId: id, gear: gear, photos: photos, owed: owed);

  const StravaRunExtras({
    required this.runId,
    required this.gear,
    required this.photos,
    this.owed = false,
  });

  Map<String, Object?> toJson() =>
      {'run_id': runId, 'gear': gear, 'photos': photos, 'owed': owed};

  static StravaRunExtras fromJson(Map<String, dynamic> j) => StravaRunExtras(
        runId: j['run_id'] as String,
        gear: j['gear'] as String,
        photos: (j['photos'] as List).cast<String>(),
        owed: j['owed'] as bool? ?? false,
      );
}

/// Photos uploaded per activity, as on web.
const int kMaxStravaPhotosPerActivity = 10;

/// The photos a `Media` cell names that can be uploaded: Strava separates them
/// with `|`, older exports with `,`. Only formats the EXIF strip can clean, so
/// a HEIC never uploads with its GPS. Mirrors web `parseStravaMediaPaths`.
List<String> stravaMediaPaths(String cell) => [
      for (final p in cell.split(RegExp(r'[|,]')))
        if (RegExp(r'\.(jpe?g|png|webp)$', caseSensitive: false)
            .hasMatch(p.trim()))
          p.trim(),
    ];

/// Read [paths] (relative to `activities.csv`) out of the archive at
/// [zipPath]. A path the archive lacks or cannot unpack is absent. Runs
/// synchronously: call it in an isolate.
Map<String, Uint8List> readStravaArchiveMembers(
    String zipPath, List<String> paths) {
  final input = InputFileStream(zipPath);
  try {
    final archive = openZipArchive(input);
    final prefix = StravaArchiveReader._prefixOf(
        StravaArchiveReader._findActivityList(archive));
    final wanted = {for (final p in paths) '$prefix$p': p};
    final out = <String, Uint8List>{};
    for (final f in archive.files) {
      final rel = wanted[StravaArchiveReader._memberName(f)];
      if (rel == null || !f.isFile) continue;
      try {
        final bytes = readZipMember(f);
        if (bytes != null) out[rel] = bytes;
      } catch (e) {
        debugPrint('Strava archive: a photo would not unpack: $e');
      }
      f.clear();
    }
    return out;
  } finally {
    input.closeSync();
  }
}

/// What a stretch of `activities.csv` held.
class StravaArchiveBatch {
  final List<Run> runs;

  /// Gear and photos of [runs], for the ones that have any.
  final List<StravaRunExtras> extras;

  /// The heart-rate series of the [runs] whose file has no positions, by run
  /// id, gzipped as the server keeps it. Health data: the caller stores it
  /// only as it may store the runs' own heart rate (decisions § 2514).
  final Map<String, Uint8List> heartRate;

  /// Rows that are not a run, walk or hike, by kind.
  final Map<StravaLeftOutKind, int> leftOut;

  /// Rows for an activity that is already here.
  final int alreadyHere;

  /// Photos the rows of [runs] name that will not be imported: a format the
  /// EXIF strip cannot clean, one the archive lacks, or past
  /// [kMaxStravaPhotosPerActivity].
  final int photos;
  final List<ImportFailure> failures;

  /// The [runs] whose own file is in the archive and will not unpack. The csv
  /// row is still a whole run, so it is kept without its map and named here,
  /// apart from [failures]: reading the archive again cannot help it. Web's
  /// `unreadableMaps` (decisions § 3239). A run already here without a map
  /// whose file the archive lacks or cannot give is named here too.
  final List<ImportFailure> unreadableMaps;

  /// Rows of runs already here without a map, or that may have only a part of
  /// it, whose file has one, to be given to the run of the same external id.
  /// Only the track and the bests read from it are for that run; the rest of it
  /// is the runner's by now.
  final List<StravaMapFound> mapsFound;

  /// External ids of the rows whose activity was already here.
  final List<String> knownRows;

  /// The first row not yet read, where a later [StravaArchive.open] can start.
  final int nextRow;

  const StravaArchiveBatch({
    required this.runs,
    this.extras = const [],
    this.heartRate = const {},
    required this.leftOut,
    required this.alreadyHere,
    required this.photos,
    required this.failures,
    this.unreadableMaps = const [],
    this.mapsFound = const [],
    this.knownRows = const [],
    required this.nextRow,
  });
}

/// A Strava archive, read a few activities at a time.
///
/// The zip is never in memory: its directory is read once and each member
/// when its row comes up. A batch is bounded by its track points as well as
/// its runs, and nothing read before it is kept, so the size of the archive
/// and the years in it do not matter (decisions § 3019).
///
/// Everything runs in an isolate of its own, one [next] at a time, so a slow
/// caller is never given more than it asked for.
class StravaArchive {
  StravaArchive._(this._isolate, this._commands, this._replies, this.rowCount);

  final Isolate _isolate;
  final SendPort _commands;
  final StreamIterator<Object?> _replies;

  /// Activities in the archive, of every kind.
  final int rowCount;

  /// Opens [zipFile] at [startRow]. Rows whose external id is in [knownIds],
  /// or that match one of [efforts], are counted and their track is not read.
  /// [stravaEfforts] are the runs already here from Strava: a row matches one
  /// only when the two were also under way at the same moment, so a repeat of
  /// a track session is not taken for the repeat before it.
  ///
  /// Throws [ImportRefused] when it is not a Strava archive.
  ///
  /// A known row in [withoutMap] is a run here with no map: its file is read
  /// for one ([StravaArchiveBatch.mapsFound]). So is that of one in
  /// [unsureMap], a run without heart rate whose map may not be readable, when
  /// the row states heart rate, and of one in [shortMap], a run whose map may
  /// be a part of it, when its file is a GPX whose tracks are joined; neither is
  /// named as a map that could not be read.
  ///
  /// [userId] is the account the runs are for, null when signed out.
  static Future<StravaArchive> open(
    File zipFile, {
    String? userId,
    int startRow = 0,
    Set<String> knownIds = const {},
    Set<String> withoutMap = const {},
    Set<String> unsureMap = const {},
    Set<String> shortMap = const {},
    List<TimedEffort> efforts = const [],
    List<TimedEffort> stravaEfforts = const [],
  }) async {
    final port = ReceivePort();
    final replies = StreamIterator<Object?>(port);
    final isolate = await Isolate.spawn(
      _serveArchive,
      (
        reply: port.sendPort,
        path: zipFile.path,
        userId: userId,
        startRow: startRow,
        knownIds: knownIds,
        withoutMap: withoutMap,
        unsureMap: unsureMap,
        shortMap: shortMap,
        efforts: efforts,
        stravaEfforts: stravaEfforts,
      ),
      onError: port.sendPort,
      onExit: port.sendPort,
      debugName: 'strava-archive',
    );
    try {
      final opened = await _receive(replies);
      final (commands, rows) = opened as (SendPort, int);
      return StravaArchive._(isolate, commands, replies, rows);
    } catch (_) {
      isolate.kill(priority: Isolate.immediate);
      await replies.cancel();
      rethrow;
    }
  }

  /// The next rows, or null once every row has been read.
  Future<StravaArchiveBatch?> next() async {
    _commands.send(null);
    return await _receive(_replies) as StravaArchiveBatch?;
  }

  Future<void> close() async {
    _isolate.kill(priority: Isolate.immediate);
    await _replies.cancel();
  }

  static Future<Object?> _receive(StreamIterator<Object?> replies) async {
    if (!await replies.moveNext()) throw StateError('strava archive closed');
    return switch (replies.current) {
      _Reply(:final value) => value,
      _Refusal(:final error) => throw error,
      // `onError` sends [error, stack] as strings; `onExit` sends null.
      [final Object error, ...] => throw StateError('strava archive: $error'),
      _ => throw StateError('strava archive ended'),
    };
  }
}

class _Reply {
  final Object? value;
  const _Reply(this.value);
}

class _Refusal {
  final Object error;
  const _Refusal(this.error);
}

typedef _ArchiveRequest = ({
  SendPort reply,
  String path,
  String? userId,
  int startRow,
  Set<String> knownIds,
  Set<String> withoutMap,
  Set<String> unsureMap,
  Set<String> shortMap,
  List<TimedEffort> efforts,
  List<TimedEffort> stravaEfforts,
});

Future<void> _serveArchive(_ArchiveRequest request) async {
  final StravaArchiveReader reader;
  try {
    reader = StravaArchiveReader(
      request.path,
      userId: request.userId,
      startRow: request.startRow,
      knownIds: request.knownIds,
      withoutMap: request.withoutMap,
      unsureMap: request.unsureMap,
      shortMap: request.shortMap,
      efforts: request.efforts,
      stravaEfforts: request.stravaEfforts,
    );
  } catch (e) {
    request.reply.send(_Refusal(
        e is ImportRefused || e is FileSystemException ? e : StateError('$e')));
    return;
  }
  final commands = ReceivePort();
  request.reply.send(_Reply((commands.sendPort, reader.rowCount)));
  await for (final _ in commands) {
    request.reply.send(_Reply(reader.next()));
  }
}

/// The synchronous half of [StravaArchive], which runs inside its isolate.
@visibleForTesting
class StravaArchiveReader {
  StravaArchiveReader(
    String path, {
    String? userId,
    int startRow = 0,
    Set<String> knownIds = const {},
    Set<String> withoutMap = const {},
    Set<String> unsureMap = const {},
    Set<String> shortMap = const {},
    List<TimedEffort> efforts = const [],
    List<TimedEffort> stravaEfforts = const [],
  })  : _userId = userId,
        _known = {...knownIds},
        _efforts = KnownEfforts(efforts, sameSource: stravaEfforts),
        _nextRow = startRow {
    _withoutMap.addAll(withoutMap);
    _unsureMap.addAll(unsureMap);
    _shortMap.addAll(shortMap);
    final input = InputFileStream(path);
    final archive = openZipArchive(input);
    final list = _findActivityList(archive);
    if (list == null) {
      throw const ImportRefused(ImportRefusalKind.notStravaExport,
          'Not a Strava export: no activities.csv found');
    }
    _prefix = _prefixOf(list);
    for (final f in archive.files) {
      final name = _memberName(f);
      if (f.isFile && !name.endsWith('/')) _members[name] = f;
    }
    final rows = const CsvDecoder()
        .convert(utf8.decode(_read(list), allowMalformed: true))
        .map((r) => [for (final cell in r) cell.toString()])
        .toList();
    final header = readStravaExportHeader(
        rows.firstOrNull ?? const [], rows.skip(1).take(50).toList());
    final layout = header.layout;
    if (layout == null) {
      throw ImportRefused(ImportRefusalKind.stravaColumnsMissing,
          'Strava CSV missing columns: ${header.missing.join(', ')}');
    }
    _layout = layout;
    // A trailing blank line is not an activity.
    _rows = rows
        .skip(1)
        .where((r) => r.any((cell) => cell.trim().isNotEmpty))
        .toList();
  }

  static const _listName = 'activities.csv';

  /// Stop a batch here. Twenty runs of an hour each are 72,000 points; one
  /// 24-hour ultra is more than that alone and makes a batch by itself.
  static const _maxBatchRuns = 20;
  static const _maxBatchPoints = 60000;

  final String? _userId;
  final Set<String> _known;
  final _withoutMap = <String>{};
  final _unsureMap = <String>{};
  final _shortMap = <String>{};
  final KnownEfforts _efforts;
  final _members = <String, ArchiveFile>{};
  late final String _prefix;
  late final StravaExportLayout _layout;
  late final List<List<String>> _rows;
  int _nextRow;

  int get rowCount => _rows.length;

  /// At the root, or one folder down: unzipping the download and zipping the
  /// folder again, which a Mac does, puts everything inside that folder.
  static ArchiveFile? _findActivityList(Archive archive) {
    ArchiveFile? nested;
    for (final f in archive.files) {
      final name = _memberName(f);
      if (name == _listName) return f;
      final parts = name.split('/');
      if (parts.length == 2 &&
          parts.last == _listName &&
          parts.first != '__MACOSX') {
        nested ??= f;
      }
    }
    return nested;
  }

  /// A member's path with `/` as the only separator. Some Windows tools write
  /// `\` when an unpacked export is zipped again, and the decoder keeps the
  /// name as written.
  static String _memberName(ArchiveFile file) => file.name.replaceAll(r'\', '/');

  /// The folder `activities.csv` sits in, which every path in it is under.
  static String _prefixOf(ArchiveFile? list) {
    if (list == null) return '';
    final name = _memberName(list);
    return name.substring(0, name.length - _listName.length);
  }

  /// Whether [packed] ends in the length of what it unpacked to, as a whole
  /// gzip stream does. `gzip.decode` hands back what it has of one cut short
  /// and does not throw, so this is the only sign of it; a stream of several
  /// members also fails this, which is why a file that still parses is kept.
  static bool _gzipLengthHolds(Uint8List packed, int length) {
    if (packed.length < 18) return false;
    final stated = ByteData.sublistView(packed, packed.length - 4)
        .getUint32(0, Endian.little);
    return stated == length & 0xFFFFFFFF;
  }

  static Uint8List _read(ArchiveFile file) {
    final bytes = readZipMember(file);
    if (bytes == null) {
      throw FormatException('Malformed export: cannot read ${file.name}');
    }
    return bytes;
  }

  StravaArchiveBatch? next() {
    if (_nextRow >= _rows.length) return null;
    final runs = <Run>[];
    final extras = <StravaRunExtras>[];
    final heartRate = <String, Uint8List>{};
    final leftOut = <StravaLeftOutKind, int>{};
    final failures = newImportFailureLog();
    final unreadableMaps = newImportFailureLog();
    final mapsFound = <StravaMapFound>[];
    final knownRows = <String>[];
    var alreadyHere = 0;
    var photos = 0;
    var points = 0;
    final from = _nextRow;
    while (_nextRow < _rows.length &&
        _nextRow - from < _maxBatchRuns * 10 &&
        runs.length + mapsFound.length < _maxBatchRuns &&
        points < _maxBatchPoints) {
      final row = readStravaExportRow(_rows[_nextRow++], _layout);
      final kind = classifyStravaActivity(row.type);
      if (kind.leftOut case final k?) {
        leftOut[k] = (leftOut[k] ?? 0) + 1;
        continue;
      }
      final externalId = 'strava:${row.id}';
      if (_known.contains(externalId)) {
        alreadyHere++;
        knownRows.add(externalId);
        final noMap = _withoutMap.remove(externalId);
        final unsure =
            _unsureMap.remove(externalId) && row.averageHeartRate != null;
        final short = _shortMap.remove(externalId) &&
            !noMap &&
            _hasSeveralTracks(row.filename);
        if (noMap || unsure || short) {
          final found = _mapFor(row, externalId, kind.activityType!,
              noMap ? unreadableMaps : newImportFailureLog());
          if (found != null &&
              (noMap || unsure || found.firstTrack != null)) {
            mapsFound.add((
              run: found.run,
              firstTrack: found.firstTrack,
              elapsed: switch (row.elapsedS) {
                final s? => Duration(seconds: s.round()),
                null => null,
              },
            ));
            points += found.run.track.length;
          }
        }
        continue;
      }
      try {
        final startedAt = row.startedAt;
        if (startedAt == null) {
          throw FormatException(
              'Could not parse the Activity Date "${row.rawDate}"');
        }
        if (row.id.isEmpty) {
          throw const FormatException('Malformed export: no Activity ID');
        }
        if (_efforts.contains(startedAt, row.distanceM ?? 0,
            duration: Duration(seconds: (row.durationS ?? 0).round()))) {
          alreadyHere++;
          continue;
        }
        final (:file, :unreadable) = _parseTrack(row.filename);
        final present = [
          for (final p in stravaMediaPaths(row.media))
            if (_members.containsKey('$_prefix$p')) p,
        ];
        final kept = present.take(kMaxStravaPhotosPerActivity).toList();
        final own =
            _runFrom(row, file, startedAt, externalId, kind.activityType!, kept);
        // A row with no distance is compared by its file's: the start alone
        // does not say (decisions § 3657; web's `effortOfFile`).
        if ((row.distanceM ?? 0) <= 0 &&
            _efforts.contains(startedAt, own.distanceMetres,
                duration: own.duration)) {
          alreadyHere++;
          continue;
        }
        final (:run, :series, :gear) = _withOtherUploads((
          run: own,
          series: [
            if (own.track.length < 2)
              for (final s in file?.heartRate ?? const <HeartRateSample>[])
                (bpm: s.bpm, timestamp: s.timestamp),
          ],
          gear: row.gear,
        ), kind.activityType!);
        runs.add(run);
        points += run.track.length;
        if (series.isNotEmpty) {
          heartRate[run.id] = encodeHeartRateSeries(series);
          points += series.length;
        }
        photos += _photoCount(row.media) - kept.length;
        if (kept.isNotEmpty || gear.trim().isNotEmpty) {
          extras
              .add(StravaRunExtras(runId: run.id, gear: gear, photos: kept));
        }
        _known.add(externalId);
        _efforts.addFromSameSource((
          startedAt: startedAt,
          distanceMetres: run.distanceMetres,
          duration: run.duration,
        ));
        if (unreadable != null && run.track.length < 2) {
          recordImportFailure(
            unreadableMaps,
            name: row.name.isEmpty ? row.id : row.name,
            startedAt: startedAt.toIso8601String(),
            error: unreadable,
          );
        }
      } catch (e) {
        recordImportFailure(
          failures,
          name: row.name.isEmpty ? row.id : row.name,
          startedAt: row.startedAt?.toIso8601String(),
          error: e,
        );
      }
    }
    return StravaArchiveBatch(
      runs: runs,
      extras: extras,
      heartRate: heartRate,
      leftOut: leftOut,
      alreadyHere: alreadyHere,
      photos: photos,
      failures: failures.items,
      unreadableMaps: unreadableMaps.items,
      mapsFound: mapsFound,
      knownRows: knownRows,
      nextRow: _nextRow,
    );
  }

  /// The rows for a run, walk or hike, by when they start.
  late final Map<int, List<_RowEffort>> _rowsByWindow = _indexRows();

  static int _windowOf(DateTime at) =>
      at.millisecondsSinceEpoch ~/ kCrossSourceTimeWindow.inMilliseconds;

  Map<int, List<_RowEffort>> _indexRows() {
    final out = <int, List<_RowEffort>>{};
    for (var i = 0; i < _rows.length; i++) {
      final row = readStravaExportRow(_rows[i], _layout);
      final startedAt = row.startedAt;
      if (startedAt == null ||
          classifyStravaActivity(row.type).leftOut != null) {
        continue;
      }
      (out[_windowOf(startedAt)] ??= []).add((
        index: i,
        effort: (
          startedAt: startedAt,
          distanceMetres: row.distanceM ?? 0,
          duration: Duration(seconds: (row.durationS ?? 0).round()),
        ),
      ));
    }
    return out;
  }

  /// What [_effortOf] read from a file, by row.
  final _effortsOfFiles = <int, TimedEffort>{};

  /// A row as it is compared with a run that starts at [near]. One with no
  /// distance is compared by the figures it would be stored with, its file's
  /// (decisions § 3657; web's `effortOfFile`). One whose file cannot be read
  /// matches nothing.
  _RowEffort _effortOf(_RowEffort r, DateTime near) {
    final (:index, :effort) = r;
    if (effort.distanceMetres > 0 ||
        effort.startedAt.difference(near).abs() > kCrossSourceTimeWindow) {
      return r;
    }
    return (
      index: index,
      effort: _effortsOfFiles[index] ??= () {
        final row = readStravaExportRow(_rows[index], _layout);
        try {
          final own = _runFrom(row, _parseTrack(row.filename).file,
              effort.startedAt, 'strava:${row.id}', '', const []);
          return (
            startedAt: effort.startedAt,
            distanceMetres: own.distanceMetres,
            duration: own.duration,
          );
        } catch (e) {
          debugPrint('Strava archive: a row without a distance was not '
              'compared: $e');
          return effort;
        }
      }(),
    );
  }

  /// The rows still to come that are [run], the row just read, uploaded a
  /// second time, closest first. A row that is also another run's, here
  /// already or as close in this archive, is left to that one.
  List<StravaExportRow> _otherUploadsOf(Run run) {
    final effort = (
      startedAt: run.startedAt,
      distanceMetres: run.distanceMetres,
      duration: run.duration,
    );
    final at = _windowOf(run.startedAt);
    final near = [
      for (var w = at - 2; w <= at + 2; w++)
        for (final r in _rowsByWindow[w] ?? const <_RowEffort>[])
          if (r.index != _nextRow - 1) _effortOf(r, run.startedAt),
    ];
    Duration off(TimedEffort a, TimedEffort b) =>
        a.startedAt.difference(b.startedAt).abs();
    bool isAnothers(TimedEffort upload) =>
        _efforts.contains(upload.startedAt, upload.distanceMetres,
            duration: upload.duration) ||
        near.any((r) =>
            !isOtherUpload(r.effort, effort) &&
            isOtherUpload(upload, r.effort) &&
            off(upload, r.effort) <= off(upload, effort));
    final uploads = [
      for (final r in near)
        if (r.index >= _nextRow &&
            isOtherUpload(r.effort, effort) &&
            !isAnothers(r.effort))
          r,
    ]..sort((a, b) => off(a.effort, effort).compareTo(off(b.effort, effort)));
    return [
      for (final r in uploads)
        if (readStravaExportRow(_rows[r.index], _layout) case final row
            when !_known.contains('strava:${row.id}'))
          row,
    ];
  }

  /// [read] with what it lacks taken from the run's other uploads in this
  /// archive: a map with the bests read from it, heart rate and a shoe. Those
  /// rows are then skipped as already here. Nothing it has is replaced
  /// (decisions § 3523; web's `fromOtherUploads`).
  _RunRead _withOtherUploads(_RunRead read, String activityType) {
    var (:run, :series, :gear) = read;
    for (final row in _otherUploadsOf(run)) {
      if (gear.trim().isEmpty) gear = row.gear;
      if (run.metadata?[MetadataKeys.avgBpm] == null &&
          row.averageHeartRate != null) {
        run = _withTrackAndMetadata(run, run.track, {
          ...?run.metadata,
          MetadataKeys.avgBpm: row.averageHeartRate!.round(),
          if (run.metadata?[MetadataKeys.maxBpm] == null &&
              row.maxHeartRate != null)
            MetadataKeys.maxBpm: row.maxHeartRate!.round(),
        });
      }
      final noMap = run.track.length < 2;
      final noReadings =
          series.isEmpty && !run.track.any((p) => p.bpm != null);
      if (!noMap && !noReadings) continue;
      final _ActivityFile? file;
      try {
        file = _parseTrack(row.filename).file;
      } catch (e) {
        debugPrint('Strava archive: another upload was not read: $e');
        continue;
      }
      if (file == null) continue;
      final track = _runFrom(row, file, row.startedAt!, 'strava:${row.id}',
              activityType, const [])
          .track;
      final along = [
        for (final p in track)
          if (p.bpm case final bpm?) (bpm: bpm, timestamp: p.timestamp),
      ];
      final givesMap = noMap && track.length >= 2;
      if (givesMap) {
        final map = noReadings ? track : _withoutBpm(track);
        run = _withTrackAndMetadata(
          run,
          map,
          enrichMetadataWithEmbeddedBests(
            track: map,
            deviceDistancesMetres: file.distancesMetres,
            metadata: run.metadata,
          ),
        );
      }
      if (noReadings && !(givesMap && along.isNotEmpty)) {
        series = along.isNotEmpty
            ? along
            : [
                for (final s in file.heartRate)
                  (bpm: s.bpm, timestamp: s.timestamp),
              ];
      }
    }
    return (run: run, series: series, gear: gear);
  }

  static List<Waypoint> _withoutBpm(List<Waypoint> track) => [
        for (final p in track)
          Waypoint(
            lat: p.lat,
            lng: p.lng,
            elevationMetres: p.elevationMetres,
            timestamp: p.timestamp,
            cumulativeDistanceMetres: p.cumulativeDistanceMetres,
          ),
      ];

  static Run _withTrackAndMetadata(
          Run run, List<Waypoint> track, Map<String, dynamic>? metadata) =>
      Run(
        id: run.id,
        startedAt: run.startedAt,
        duration: run.duration,
        distanceMetres: run.distanceMetres,
        track: track,
        source: run.source,
        externalId: run.externalId,
        metadata: metadata,
      );

  /// The run [row]'s file makes, when it has a line. One the archive lacks or
  /// cannot give goes in [unreadable]; one recorded without GPS is neither.
  ({Run run, List<Waypoint>? firstTrack})? _mapFor(StravaExportRow row,
      String externalId, String activityType, ImportFailureLog unreadable) {
    final startedAt = row.startedAt;
    if (startedAt == null) return null;
    Object? error;
    try {
      final parsed = _parseTrack(row.filename);
      error = parsed.unreadable;
      if (error == null) {
        final run =
            _runFrom(row, parsed.file, startedAt, externalId, activityType,
                const []);
        return run.track.length < 2
            ? null
            : (run: run, firstTrack: parsed.file?.firstTrack);
      }
    } catch (e) {
      error = e;
    }
    recordImportFailure(
      unreadable,
      name: row.name.isEmpty ? row.id : row.name,
      startedAt: startedAt.toIso8601String(),
      error: error,
    );
    return null;
  }

  static final _photo = RegExp(r'\.(jpe?g|png|webp|heic)$', caseSensitive: false);

  static int _photoCount(String media) => media
      .split(RegExp(r'[|,]'))
      .where((p) => _photo.hasMatch(p.trim()))
      .length;

  Run _runFrom(StravaExportRow row, _ActivityFile? file, DateTime startedAt,
      String externalId, String activityType, List<String> photos) {
    final points = file?.route.waypoints ?? const <Waypoint>[];
    final stream = file?.distancesMetres;
    // The file's own distance stream, when clean, is what the watch measured
    // and lapped on, so the split table reads it off every point (#1387).
    final deviceCum = deviceCumulativeMetres(stream, points.length);
    final track = [
      for (var i = 0; i < points.length; i++)
        Waypoint(
          lat: points[i].lat,
          lng: points[i].lng,
          elevationMetres: points[i].elevationMetres,
          timestamp: points[i].timestamp,
          bpm: points[i].bpm,
          cumulativeDistanceMetres: deviceCum?[i],
        ),
    ];
    // Strava's own figure, as web and the Strava link store it; the file's
    // only when the row has none. A file with no track has no positions to
    // measure, so its own total stands in, and one whose session states a total
    // is taken at it before the hop-sum (web: `readTrack` in strava-zip.ts).
    final total = file?.totalMetres ?? 0;
    final distance = importedDistanceMetres(
      totalMetres: row.distanceM,
      stream: stream,
      pointCount: points.length,
      fallbackMetres: total > 0 ? total : file?.route.distanceMetres,
    );
    final first = track.firstOrNull?.timestamp;
    final last = track.lastOrNull?.timestamp;
    final duration = row.durationS != null
        ? Duration(seconds: row.durationS!.round())
        : first != null && last != null
            ? last.difference(first)
            : Duration.zero;
    final climb = row.elevationGainM;
    final cadence = row.averageCadence;
    return Run(
      id: importedRunId(_userId, externalId),
      startedAt: startedAt,
      duration: duration,
      distanceMetres: distance,
      track: track,
      source: RunSource.strava,
      externalId: externalId,
      metadata: enrichMetadataWithEmbeddedBests(
        track: track,
        deviceDistancesMetres: stream,
        metadata: {
          if (row.name.isNotEmpty) MetadataKeys.title: row.name,
          if (row.description.isNotEmpty) MetadataKeys.notes: row.description,
          MetadataKeys.activityType: activityType,
          MetadataKeys.stravaId: row.id,
          // A file this app wrote names the run itself, which may be deleted
          // here or still there (decisions § 3417).
          MetadataKeys.exportedRunId: file?.exportedRunId ?? externalId,
          MetadataKeys.importedFrom: 'strava',
          MetadataKeys.stravaActivityType: row.type,
          // Written with the run and cleared once they are up, so an import
          // that is cut off leaves the run saying which photos it is owed.
          if (photos.isNotEmpty) MetadataKeys.importPendingPhotos: photos,
          MetadataKeys.importedAt: DateTime.now().toUtc().toIso8601String(),
          if (stravaActivityIndoor(
              sport: row.type, fileIndoor: file?.indoor))
            MetadataKeys.indoor: true,
          if (climb != null && climb > 0) MetadataKeys.elevationM: climb.round(),
          // Strava's cadence is of one foot.
          if (cadence != null)
            MetadataKeys.cadenceSpm: (cadence * 2).round(),
          if (row.averageHeartRate != null)
            MetadataKeys.avgBpm: row.averageHeartRate!.round(),
          if (row.maxHeartRate != null)
            MetadataKeys.maxBpm: row.maxHeartRate!.round(),
        },
      ),
    );
  }

  static final _trackTag = RegExp(r'<(?:[\w.-]+:)?trk[\s>]');

  /// Whether the file at [path] is a GPX with more than one track in it, by its
  /// text: parsing every file of a long history takes minutes.
  bool _hasSeveralTracks(String path) {
    final member = _members['$_prefix$path'];
    final name = path.toLowerCase();
    final gzipped = name.endsWith('.gpx.gz');
    if (member == null || !gzipped && !name.endsWith('.gpx')) return false;
    try {
      final bytes = _read(member);
      final text = latin1.decode(gzipped ? gunzipCapped(bytes) : bytes);
      return _trackTag.allMatches(text).skip(1).isNotEmpty;
    } catch (e) {
      debugPrint('Strava archive: whether a map is whole was not read: $e');
      return false;
    }
  }

  /// The track a row names, or no file when it names none: a manual entry or
  /// an indoor run is the row alone. A named file that is missing, in a format
  /// nothing reads or corrupt throws, because the archive promised something
  /// it does not hold. One that is there and will not unpack is `unreadable`
  /// instead, and the row still makes a run, as on web (`readTrack` in
  /// strava-zip.ts). So is a FIT with no session and fewer than two positions,
  /// whose heart rate is kept.
  ({_ActivityFile? file, Object? unreadable}) _parseTrack(String path) {
    if (path.isEmpty) return (file: null, unreadable: null);
    final member = _members['$_prefix$path'];
    if (member == null) {
      throw FormatException(
          'Malformed export: track file not found in zip: $path');
    }
    final name = path.toLowerCase().replaceFirst(RegExp(r'\.gz$'), '');
    final format = name.split('.').last;
    if (!const {'gpx', 'tcx', 'fit'}.contains(format)) {
      throw FormatException('Unsupported file format: $path');
    }
    const corrupt = (
      file: null,
      unreadable: FormatException('Corrupt gzip member'),
    );
    var cutShort = false;
    try {
      var bytes = _read(member);
      if (path.toLowerCase().endsWith('.gz')) {
        if (bytes.isEmpty) return corrupt;
        final packed = bytes;
        try {
          bytes = gunzipCapped(packed);
        } on FormatException {
          return corrupt;
        }
        cutShort = !_gzipLengthHolds(packed, bytes.length);
      }
      if (bytes.isEmpty) throw const FormatException('the file is empty');
      final _ActivityFile file;
      switch (format) {
        case 'gpx':
          final gpx = RouteParser.recordingFromGpx(utf8.decode(bytes));
          file = (
            route: gpx.route,
            distancesMetres: null,
            totalMetres: null,
            indoor: false,
            heartRate: const [],
            exportedRunId: gpx.exportedRunId,
            firstTrack: gpx.firstTrack,
          );
        case 'tcx':
          final xml = utf8.decode(bytes);
          final tcx = RouteParser.tcxWithDistances(xml);
          file = (
            route: tcx.route,
            distancesMetres: tcx.distancesMetres,
            totalMetres: tcx.route.waypoints.length < 2
                ? RouteParser.tcxLapDistanceMetres(xml)
                : null,
            indoor: false,
            heartRate: tcx.route.waypoints.isEmpty
                ? RouteParser.tcxHeartRateSeries(xml)
                : const [],
            exportedRunId: RouteParser.exportedRunId(xml),
            firstTrack: null,
          );
        default:
          final fit = FitParser.parseActivity(bytes);
          file = (
            route: fit.route,
            distancesMetres: fit.distancesMetres,
            totalMetres: fit.sessionDistanceMetres,
            indoor: fit.indoor,
            heartRate: fit.heartRateSeries,
            exportedRunId: fit.exportedRunId,
            firstTrack: null,
          );
          if (!fit.hasSession && fit.route.waypoints.length < 2) {
            return (
              file: file,
              unreadable: const FormatException('Corrupt FIT file: no session'),
            );
          }
      }
      return (file: file, unreadable: null);
    } on ZipMemberTooLarge catch (e) {
      return (file: null, unreadable: e);
    } catch (e) {
      if (cutShort) return corrupt;
      throw FormatException('Could not parse $path: $e');
    }
  }
}
