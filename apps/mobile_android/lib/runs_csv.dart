import 'package:core_models/core_models.dart';

/// The columns of the runs CSV, in order.
///
/// The first five are the ones every earlier file carried, under the same
/// names, so an older app still reads a new file. The run's own id is
/// `run_id` and not `id`: an older importer takes an `id` column as the id to
/// save under, which would replace a run with its trackless CSV row.
///
/// Twin of `RUNS_CSV_COLUMNS` in `apps/web/src/lib/backup/runs_csv.ts`.
const List<String> kRunsCsvColumns = <String>[
  'date',
  'distance_m',
  'duration_s',
  'pace_s_per_km',
  'source',
  'activity_type',
  'title',
  'elevation_gain_m',
  'avg_bpm',
  'run_id',
  'external_id',
];

/// Columns a person reading the file wants, added after [kRunsCsvColumns]
/// when the caller says how: the start in local time, and the distance, time
/// and pace in the runner's own unit. The machine columns before them stay, so
/// `CsvRunImporter` still reads the file back. Twin of
/// `RUNS_CSV_LOCAL_COLUMNS`.
const List<String> kRunsCsvLocalColumns = <String>[
  'local_date',
  'local_time',
  'distance',
  'unit',
  'time',
  'pace',
];

/// How [buildRunsCsv] writes [kRunsCsvLocalColumns]. [offsetMinutes] is the
/// zone's offset east of UTC at an instant; [deviceOffsetMinutes] by default.
class RunsCsvLocal {
  const RunsCsvLocal({
    required this.unit,
    this.offsetMinutes = deviceOffsetMinutes,
  });

  /// `km` or `mi`.
  final String unit;
  final int Function(DateTime utc) offsetMinutes;
}

/// The device's own zone, as the browser's `getTimezoneOffset` reads it.
int deviceOffsetMinutes(DateTime utc) => utc.toLocal().timeZoneOffset.inMinutes;

const double _metresPerMile = 1609.344;

/// One row per run, newest first, for a spreadsheet and for `CsvRunImporter`.
///
/// [rows] are raw `runs` rows. [includeHeartRate] follows the account's
/// health-data consent: without it the column is there and empty.
String buildRunsCsv(
  Iterable<Map<String, dynamic>> rows, {
  required bool includeHeartRate,
  RunsCsvLocal? local,
}) {
  final sorted = [
    for (final r in rows) (row: r, at: _startOf(r['started_at'])),
  ]..sort((a, b) {
      final x = a.at;
      final y = b.at;
      if (x == null || y == null) return (x == null ? 1 : 0) - (y == null ? 1 : 0);
      return y.compareTo(x);
    });
  final header = [...kRunsCsvColumns, if (local != null) ...kRunsCsvLocalColumns];
  final out = StringBuffer('${header.join(',')}\n');
  for (final (:row, :at) in sorted) {
    final meta = row['metadata'] is Map ? row['metadata'] as Map : const {};
    final distance = _finite(row['distance_m']) ?? 0;
    final duration = _finite(row['duration_s']) ?? 0;
    final pace = distance > 0 ? (duration / (distance / 1000)).round() : 0;
    final climb = _finite(row['elevation_gain_m']) ??
        _finite(meta[MetadataKeys.elevationM]);
    final bpm =
        includeHeartRate ? _finite(meta[MetadataKeys.avgBpm]) : null;
    final title = meta[MetadataKeys.title];
    out.writeln([
      at?.toUtc().toIso8601String() ?? '',
      '${distance.round()}',
      '${duration.round()}',
      '$pace',
      _cell(row['source']),
      _cell(row['activity_type'] ?? meta[MetadataKeys.activityType] ?? 'run'),
      title is String ? _freeText(title) : '',
      climb == null ? '' : '${climb.round()}',
      bpm == null || bpm <= 0 ? '' : '${bpm.round()}',
      _cell(row['id']),
      _cell(row['external_id']),
      if (local != null) ..._localCells(at, distance, duration, local),
    ].join(','));
  }
  return out.toString();
}

List<String> _localCells(
    DateTime? at, num metres, num seconds, RunsCsvLocal local) {
  String two(int n) => '$n'.padLeft(2, '0');
  var date = '';
  var time = '';
  if (at != null) {
    final utc = at.toUtc();
    final d = utc.add(Duration(minutes: local.offsetMinutes(utc)));
    date = '${d.year}-${two(d.month)}-${two(d.day)}';
    time = '${two(d.hour)}:${two(d.minute)}';
  }
  final perUnit = local.unit == 'mi' ? _metresPerMile : 1000;
  final units = metres / perUnit;
  final s = seconds.round();
  final clock = '${s ~/ 3600}:${two((s % 3600) ~/ 60)}:${two(s % 60)}';
  final pace = units > 0 ? (seconds / units).round() : null;
  return [
    date,
    time,
    units.toStringAsFixed(2),
    local.unit,
    clock,
    pace == null ? '' : '${pace ~/ 60}:${two(pace % 60)}',
  ];
}

DateTime? _startOf(Object? v) =>
    v is DateTime ? v : (v is String ? DateTime.tryParse(v) : null);

num? _finite(Object? v) => v is num && v.isFinite ? v : null;

String _cell(Object? v) => v == null ? '' : _quoted('$v');

final RegExp _formulaStart = RegExp(r'^[=+\-@\t\r]');

/// A title a spreadsheet would run as a formula gets a leading apostrophe,
/// which [runsCsvText] takes off again on the way back in.
String _freeText(String v) =>
    _quoted(_formulaStart.hasMatch(v) ? "'$v" : v);

/// [cell] as it read before [buildRunsCsv] made it safe for a spreadsheet.
String runsCsvText(String cell) =>
    cell.startsWith("'") && _formulaStart.hasMatch(cell.substring(1))
        ? cell.substring(1)
        : cell;

String _quoted(String v) =>
    v.contains(RegExp('[",\n\r]')) ? '"${v.replaceAll('"', '""')}"' : v;
