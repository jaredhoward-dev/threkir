import 'dart:convert';

import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart';

import 'import_failures.dart';
import 'imported_run_id.dart';
import 'runs_csv.dart' show runsCsvText;

/// One-shot bulk-import path for CSV exports. Accepts every shape the
/// app has produced:
///
/// * **The runs CSV** (`runs_csv.dart`) — Settings → "Export runs as CSV"
///   on either platform. Files made before it named the activity carry only
///   its first five columns. Lossy summary (no track, no metadata).
/// * **The server's `runs.csv`** — the one inside the "Everything" download
///   (`apps/job_worker/internal/dataexport`) and the `/export-data` export.
///   Carries `id`, `started_at`, `external_id`, `is_dnf`, the full `metadata`
///   JSON, etc. `csv_everything_export_import_test.dart` reads the committed
///   download and lists what is kept.
///
/// Output is a list of `Run` objects with empty tracks, ready to feed
/// straight into `LocalRunStore.save` — same shape `add_run_screen`
/// produces for a manual entry. Re-importing the same CSV is
/// idempotent: each row gets a stable `external_id` of
/// `csv:<iso>-<distance>-<duration>` (or the file's own `external_id`), so a
/// re-import collides on the `runs.external_id` unique index server-side and
/// on `LocalRunStore.save`'s id-replace semantics locally.
///
/// No run is saved under the id the file names ([_runId]).
///
/// **Lossy by design** — CSV is a summary format, the GPS track is
/// not recoverable. To round-trip runs with their tracks intact, use
/// the Full backup ZIP path (`BackupService`). See
/// [decisions.md § 65](../../docs/architecture/decisions.md#65-csv-import-is-a-summary-path-not-a-replacement-for-the-backup-zip).
class CsvRunImporter {
  /// [userId] is the account the runs are for, null when signed out.
  static CsvImportResult parse(String content, {String? userId}) {
    final records = _splitRecords(content);
    if (records.isEmpty) {
      return CsvImportResult.empty();
    }
    final headerCells = _parseRow(records.first.text);
    if (headerCells.isEmpty) return CsvImportResult.empty();

    final byName = <String, int>{};
    for (var i = 0; i < headerCells.length; i++) {
      byName[headerCells[i].toLowerCase().trim()] = i;
    }

    int? col(List<String> names) {
      for (final n in names) {
        final idx = byName[n];
        if (idx != null) return idx;
      }
      return null;
    }

    final startedAtIdx = col(const ['started_at', 'date', 'start_time']);
    final distanceIdx = col(const ['distance_m', 'distance']);
    final durationIdx = col(const ['duration_s', 'duration']);
    if (startedAtIdx == null || distanceIdx == null || durationIdx == null) {
      final headerFailure = newImportFailureLog();
      recordImportFailure(
        headerFailure,
        name: 'CSV header',
        error: 'Malformed CSV header: missing required columns '
            '(need started_at / date, distance_m, duration_s).',
      );
      return CsvImportResult(runs: const [], failures: headerFailure);
    }
    final sourceIdx = col(const ['source']);
    final activityIdx = col(const ['activity_type']);
    final titleIdx = col(const ['title']);
    final externalIdx = col(const ['external_id']);
    final sourceRunIdIdx = col(const ['run_id', 'id']);
    final elevationIdx = col(const ['elevation_gain_m', 'elevation_m']);
    final avgBpmIdx = col(const ['avg_bpm']);
    final dnfIdx = col(const ['is_dnf']);
    final routeIdx = col(const ['route_id']);
    final metadataIdx = col(const ['metadata']);
    final linkIdx = {
      for (final key in _raceLinkKeys) key: col([key]),
    };

    final runs = <Run>[];
    final exportedIds = <String, String>{};
    final idByExternalId = <String, String>{};
    final failures = newImportFailureLog();
    for (final record in records.skip(1)) {
      final i = record.line - 1;
      if (record.text.trim().isEmpty) continue;
      try {
        final cells = _parseRow(record.text);
        // Every required-column index must be in-range; otherwise the
        // row is shorter than the header expects.
        final minLen = [startedAtIdx, distanceIdx, durationIdx]
            .reduce((a, b) => a > b ? a : b);
        if (cells.length <= minLen) {
          recordImportFailure(failures,
              name: 'Row ${i + 1}',
              error: 'Malformed row: fewer columns than the header.');
          continue;
        }
        final startedAt = DateTime.tryParse(cells[startedAtIdx]);
        if (startedAt == null) {
          recordImportFailure(failures,
              name: 'Row ${i + 1}',
              error: 'Could not parse the date "${cells[startedAtIdx]}".');
          continue;
        }
        final distance = double.tryParse(cells[distanceIdx]);
        final durationSeconds = int.tryParse(cells[durationIdx]);
        if (distance == null || durationSeconds == null) {
          recordImportFailure(failures,
              name: 'Row ${i + 1}',
              startedAt: startedAt.toUtc().toIso8601String(),
              error: 'Could not parse the distance / duration.');
          continue;
        }
        // Parsing is not validating. `double.tryParse` accepts the literals
        // `NaN` and `Infinity`, and neither parse rejects a negative, so a
        // hand-edited or third-party CSV could import a run of -5 km. Nothing
        // downstream re-checks: `runs.distance_m` is `numeric(10, 2)` with no
        // CHECK and postgres numeric holds NaN, so one such row makes every
        // SQL aggregate that touches it -- weekly volume, the challenge
        // leaderboard, the coach roster's workload -- read NaN or come out
        // short. A non-finite value used to be refused only by accident,
        // because `_syntheticExternalId` calls `.round()` on it and that
        // throws; the row then reached the runner as an unexplained error
        // rather than as a bad measurement.
        if (!distance.isFinite || distance < 0 || durationSeconds < 0) {
          recordImportFailure(failures,
              name: 'Row ${i + 1}',
              startedAt: startedAt.toUtc().toIso8601String(),
              error: 'Distance and duration must be zero or more, and a real '
                  'number: got distance "${cells[distanceIdx]}", duration '
                  '"${cells[durationIdx]}".');
          continue;
        }

        final source = sourceIdx != null && sourceIdx < cells.length
            ? _parseSource(cells[sourceIdx])
            : RunSource.app;

        Map<String, dynamic> metadata = <String, dynamic>{};
        // 17-column form may carry the full metadata JSON in one column.
        if (metadataIdx != null && metadataIdx < cells.length) {
          final raw = cells[metadataIdx];
          if (raw.isNotEmpty) {
            try {
              final decoded = jsonDecode(raw);
              if (decoded is Map) {
                metadata = Map<String, dynamic>.from(decoded);
              }
            } catch (e) {
              // Bad metadata JSON shouldn't sink the row — report the
              // parse error itself and fall through to whatever the
              // per-column fields give us.
              debugPrint('CSV row ${i + 1}: metadata column not valid JSON: $e');
              recordImportFailure(failures,
                  name: 'Row ${i + 1}',
                  startedAt: startedAt.toUtc().toIso8601String(),
                  // The decoder's own message ("Unexpected character") does
                  // not say what was being decoded, and reaches the runner
                  // as an unknown error rather than an unreadable file.
                  error: 'Malformed metadata JSON, ignored: $e');
            }
          }
        }
        // The activity type is a CHECK-constrained column
        // (`runs_activity_type_check`), not free text, and the vocabulary is
        // read off the registered `ActivityType` rail rather than retyped
        // here so a sixth value cannot reach one and not the other. An
        // unrecognised value used to be written through verbatim: the import
        // reported success, and the row then failed to sync forever on a
        // postgres 23514 the runner never saw. Refusing here says so at the
        // moment the file is read. Case is normalised first -- our own export
        // writes lowercase, a hand edit may not, and refusing `Run` would be
        // pedantry. A genuinely different activity (`Ride`, `Swim`) is
        // refused rather than defaulted to `run`, because filing a bike ride
        // as a run is worse than not filing it.
        if (activityIdx != null && activityIdx < cells.length) {
          final v = cells[activityIdx].trim();
          if (v.isNotEmpty) {
            final canonical = v.toLowerCase();
            if (!ActivityType.values.any((a) => a.name == canonical)) {
              recordImportFailure(failures,
                  name: 'Row ${i + 1}',
                  startedAt: startedAt.toUtc().toIso8601String(),
                  error: 'Unknown activity type "$v". Supported: '
                      '${ActivityType.values.map((a) => a.name).join(', ')}.');
              continue;
            }
            metadata[MetadataKeys.activityType] = canonical;
          }
        }
        if (titleIdx != null && titleIdx < cells.length) {
          final v = runsCsvText(cells[titleIdx]).trim();
          if (v.isNotEmpty) metadata.putIfAbsent(MetadataKeys.title, () => v);
        }
        num? measure(int? idx) {
          if (idx == null || idx >= cells.length) return null;
          final v = num.tryParse(cells[idx].trim());
          return v != null && v.isFinite && v >= 0 ? v : null;
        }

        final elevation = measure(elevationIdx);
        if (elevation != null) {
          metadata.putIfAbsent(MetadataKeys.elevationM, () => elevation);
        }
        final avgBpm = measure(avgBpmIdx);
        if (avgBpm != null && avgBpm > 0) {
          metadata.putIfAbsent(MetadataKeys.avgBpm, () => avgBpm);
        }
        // `is_dnf` is a column the server's file writes beside the bag, not a
        // key in it. Unread, a run its owner marked unfinished came back as a
        // finished one and could stand as a record.
        if (dnfIdx != null && dnfIdx < cells.length) {
          final v = cells[dnfIdx].trim().toLowerCase();
          if (v == 'true' || v == 'false') {
            metadata[MetadataKeys.isDnf] = v == 'true';
          }
        }
        // The columns are what links a run to its race; the bag never is. A
        // value that is not a uuid would have Postgres refuse the whole row.
        for (final MapEntry(key: key, value: idx) in linkIdx.entries) {
          metadata.remove(key);
          if (idx == null || idx >= cells.length) continue;
          final v = cells[idx].trim();
          if (_uuid.hasMatch(v)) metadata[key] = v.toLowerCase();
        }
        // The storage paths of whichever account the file came from.
        metadata
          ..remove(MetadataKeys.trackUrl)
          ..remove(MetadataKeys.hrSeriesUrl);
        // CHECK constraint on the runs table requires activity_type —
        // see runs_metadata_activity_type_check. Default to 'run' so
        // a 5-column CSV (no activity_type) inserts cleanly.
        metadata.putIfAbsent(MetadataKeys.activityType, () => 'run');
        metadata[MetadataKeys.importedFrom] = 'csv';
        metadata[MetadataKeys.importedAt] = DateTime.now().toUtc().toIso8601String();

        // External id: prefer whatever the 17-column form carries
        // (server-assigned `csv:` or `strava:` etc.) so a re-import
        // dedupes against the original row. Fall back to a stable
        // synthetic for the 5-column form.
        String externalId;
        if (externalIdx != null &&
            externalIdx < cells.length &&
            cells[externalIdx].trim().isNotEmpty) {
          externalId = cells[externalIdx].trim();
        } else {
          externalId = _syntheticExternalId(
            startedAt: startedAt,
            distanceM: distance,
            durationS: durationSeconds,
          );
        }

        // Kept until the run is uploaded: the account is asked about this id
        // too, and a run read signed out gets the account's own id from it.
        final exportedId =
            sourceRunIdIdx != null && sourceRunIdIdx < cells.length
                ? cells[sourceRunIdIdx].trim()
                : '';
        final runId = idByExternalId.putIfAbsent(
            externalId, () => _runId(userId, exportedId, externalId));
        if (exportedId.isNotEmpty) exportedIds[runId] = exportedId;
        metadata[MetadataKeys.exportedRunId] =
            exportedId.isEmpty ? externalId : exportedId;

        String? routeId;
        if (routeIdx != null && routeIdx < cells.length) {
          final raw = cells[routeIdx].trim();
          routeId = raw.isEmpty ? null : raw;
        }

        runs.add(Run(
          id: runId,
          startedAt: startedAt,
          duration: Duration(seconds: durationSeconds),
          distanceMetres: distance,
          track: const [],
          source: source,
          externalId: externalId,
          routeId: routeId,
          metadata: metadata,
        ));
      } catch (e) {
        recordImportFailure(failures, name: 'Row ${i + 1}', error: e);
      }
    }
    return CsvImportResult(
        runs: runs, failures: failures, exportedIds: exportedIds);
  }

  static const _raceLinkKeys = [
    MetadataKeys.eventId,
    MetadataKeys.raceListingId,
  ];

  static final _uuid = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
      caseSensitive: false);

  /// The id a row is saved under: never the file's own. That one may belong to
  /// another account, which makes the database refuse the row for good, or to a
  /// run of this account the phone could not see, which this copy without a map
  /// must not stand in for. Signed in, it is the id a backup of the same
  /// account would give the run here, so a CSV and then a backup land on one
  /// run and the backup brings the map. A run read signed out gets that id when
  /// an account takes it up (`LocalRunStore.adoptImports`, decisions § 3378).
  static String _runId(String? userId, String exportedId, String externalId) =>
      userId == null
          ? stableRunIdFromExternalId(externalId)
          : restoredCopyId(
              userId, exportedId.isEmpty ? externalId : exportedId);

  static RunSource _parseSource(String raw) {
    final v = raw.trim().toLowerCase();
    for (final s in RunSource.values) {
      if (s.name == v) return s;
    }
    return RunSource.app;
  }

  /// Deterministic synthetic id for the lossy 5-column CSV. Two
  /// imports of the exact same row produce the same id; the
  /// `runs.external_id` unique index dedupes at the DB and
  /// `LocalRunStore.save` replaces by `Run.id` locally, so the
  /// pairing keeps re-imports idempotent on both sides.
  ///
  /// Format: `csv:<iso-z>-<distance-m>-<duration-s>`. Includes the
  /// ISO-Z start time (millisecond-truncated to keep the id stable
  /// across formatter quirks) + rounded distance + duration. Two
  /// different runners with the same exact start time would collide,
  /// but the start time is already a near-unique key per user, and
  /// distance + duration make the collision space vanishingly small.
  @visibleForTesting
  static String syntheticExternalId({
    required DateTime startedAt,
    required double distanceM,
    required int durationS,
  }) =>
      _syntheticExternalId(
        startedAt: startedAt,
        distanceM: distanceM,
        durationS: durationS,
      );

  static String _syntheticExternalId({
    required DateTime startedAt,
    required double distanceM,
    required int durationS,
  }) {
    // toIso8601String() includes microseconds — strip to seconds so a
    // round-trip through different formatters lands on the same id.
    final utc = startedAt.toUtc();
    final iso =
        '${utc.year.toString().padLeft(4, '0')}-${utc.month.toString().padLeft(2, '0')}-${utc.day.toString().padLeft(2, '0')}T'
        '${utc.hour.toString().padLeft(2, '0')}:${utc.minute.toString().padLeft(2, '0')}:${utc.second.toString().padLeft(2, '0')}Z';
    return 'csv:$iso-${distanceM.round()}-$durationS';
  }

  /// The file's records, each with the 1-based line it starts on. A line
  /// break inside a quoted cell belongs to the cell, so a title with one in it
  /// stays one row. A quote nobody closes ends at its own line, so one bad row
  /// cannot swallow the rest. A leading byte-order mark is dropped.
  static List<({String text, int line})> _splitRecords(String content) {
    final text = content.startsWith('\uFEFF') ? content.substring(1) : content;
    final lines = const LineSplitter().convert(text);
    final out = <({String text, int line})>[];
    for (var i = 0; i < lines.length; i++) {
      var end = i;
      var quotes = '"'.allMatches(lines[i]).length;
      while (quotes.isOdd && end + 1 < lines.length) {
        end++;
        quotes += '"'.allMatches(lines[end]).length;
      }
      if (quotes.isOdd) end = i;
      out.add((text: lines.sublist(i, end + 1).join('\n'), line: i + 1));
      i = end;
    }
    return out;
  }

  /// Minimal RFC 4180 row splitter — handles quoted fields, escaped
  /// quotes (`""`), embedded commas and embedded line breaks.
  static List<String> _parseRow(String line) {
    final out = <String>[];
    final buf = StringBuffer();
    var i = 0;
    var inQuotes = false;
    while (i < line.length) {
      final ch = line[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < line.length && line[i + 1] == '"') {
            buf.write('"');
            i += 2;
            continue;
          }
          inQuotes = false;
          i++;
          continue;
        }
        buf.write(ch);
        i++;
        continue;
      }
      if (ch == ',') {
        out.add(buf.toString());
        buf.clear();
        i++;
        continue;
      }
      if (ch == '"' && buf.isEmpty) {
        inQuotes = true;
        i++;
        continue;
      }
      buf.write(ch);
      i++;
    }
    out.add(buf.toString());
    return out;
  }
}

/// The events [runs] are linked to.
Set<String> linkedEventIds(Iterable<Run> runs) => {
      for (final r in runs)
        if (r.metadata?[MetadataKeys.eventId] case final String id) id,
    };

/// [runs], each without the link to an event that is not in [visible]. The
/// backup restore drops the same links (`backup.dart`).
List<Run> withoutUnseenEvents(List<Run> runs, Set<String> visible) => [
      for (final r in runs)
        if (r.metadata?[MetadataKeys.eventId] case final String id
            when !visible.contains(id))
          Run(
            id: r.id,
            startedAt: r.startedAt,
            duration: r.duration,
            distanceMetres: r.distanceMetres,
            track: r.track,
            routeId: r.routeId,
            source: r.source,
            externalId: r.externalId,
            metadata: {...?r.metadata}..remove(MetadataKeys.eventId),
            createdAt: r.createdAt,
          )
        else
          r,
    ];

class CsvImportResult {
  final List<Run> runs;

  /// Every row that did not import, each classified so the runner can tell
  /// a fixable file from an unfixable one. `name` is the 1-based CSV row
  /// (header is row 1, first data row is row 2) — for a CSV the row IS the
  /// identity, and a summary row need not carry a title.
  final ImportFailureLog failures;

  /// The id each run had in the account the file came from, by the id it was
  /// parsed under. Empty for a file made before the CSV carried one.
  final Map<String, String> exportedIds;

  const CsvImportResult({
    required this.runs,
    required this.failures,
    this.exportedIds = const {},
  });
  factory CsvImportResult.empty() =>
      CsvImportResult(runs: const [], failures: newImportFailureLog());

  /// The runs of this file that are not already in [existing].
  ///
  /// A run is already here when the file names its id or its `external_id`,
  /// or when one starts in the same second with the same length and time. The
  /// last is what a file without ids has to go on: the CSV rounds metres and
  /// seconds, so each may be one off. `isCrossSourceDuplicate` cannot answer
  /// this, because it leaves a pair from the same source to the server's
  /// `external_id` index and a run recorded in the app has none.
  List<Run> runsNotIn(Iterable<Run> existing) {
    final ids = <String>{};
    final externalIds = <String>{};
    final bySecond = <int, List<Run>>{};
    for (final r in existing) {
      ids.add(r.id);
      if (r.externalId != null) externalIds.add(r.externalId!);
      (bySecond[_second(r)] ??= []).add(r);
    }
    return [
      for (final run in runs)
        if (!ids.contains(exportedIds[run.id] ?? run.id) &&
            !ids.contains(run.id) &&
            !externalIds.contains(run.externalId) &&
            !(bySecond[_second(run)] ?? const <Run>[]).any((r) =>
                (r.distanceMetres - run.distanceMetres).abs() <= 1 &&
                (r.duration - run.duration).abs() <=
                    const Duration(seconds: 1)))
          run,
    ];
  }

  /// Those of [candidates] the runner deleted and can still restore, by the id
  /// each had in the file or has here.
  Set<String> idsInTrash(Iterable<Run> candidates, Set<String> trashed) => {
        for (final r in candidates)
          if (trashed.contains(r.id) || trashed.contains(exportedIds[r.id]))
            r.id,
      };

  static int _second(Run r) => r.startedAt.millisecondsSinceEpoch ~/ 1000;
}
