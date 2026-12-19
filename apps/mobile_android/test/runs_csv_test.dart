import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/csv_run_importer.dart';
import '../lib/export_file_name.dart';
import '../lib/runs_csv.dart';

/// Twin of `apps/web/src/lib/backup/runs_csv.test.ts`: the same rows, the same
/// bytes.
const _header = 'date,distance_m,duration_s,pace_s_per_km,source,activity_type,'
    'title,elevation_gain_m,avg_bpm,run_id,external_id';

Map<String, dynamic> _row({
  String id = 'r1',
  String startedAt = '2026-06-01T06:00:00+00:00',
  num distance = 5012.4,
  num duration = 1500,
  String source = 'app',
  String type = 'run',
  num? climb,
  String? externalId,
  Map<String, dynamic>? metadata,
}) =>
    {
      'id': id,
      'started_at': startedAt,
      'distance_m': distance,
      'duration_s': duration,
      'source': source,
      'activity_type': type,
      'elevation_gain_m': climb,
      'external_id': externalId,
      'metadata': metadata,
    };

void main() {
  test('writes every column, newest first', () {
    final csv = buildRunsCsv([
      _row(),
      _row(
        id: 'r2',
        startedAt: '2026-06-02T06:00:00+00:00',
        type: 'cycle',
        source: 'strava',
        climb: 120.4,
        externalId: 'strava:9',
        metadata: {'title': 'Café loop', 'avg_bpm': 141.6},
      ),
    ], includeHeartRate: true);
    expect(
      csv,
      '$_header\n'
      '2026-06-02T06:00:00.000Z,5012,1500,299,strava,cycle,Café loop,120,142,r2,strava:9\n'
      '2026-06-01T06:00:00.000Z,5012,1500,299,app,run,,,,r1,\n',
    );
  });

  test('leaves heart rate out without consent', () {
    final csv = buildRunsCsv([
      _row(metadata: {'avg_bpm': 141}),
    ], includeHeartRate: false);
    expect(csv.split('\n')[1], '2026-06-01T06:00:00.000Z,5012,1500,299,app,run,,,,r1,');
  });

  test('a title cannot run as a formula or break its row', () {
    final csv = buildRunsCsv([
      _row(metadata: {'title': '=HYPERLINK("x"),\nhi'}),
    ], includeHeartRate: false);
    expect(csv, contains('"\'=HYPERLINK(""x""),\nhi"'));
    expect(
      CsvRunImporter.parse(csv).runs.single.metadata?['title'],
      '=HYPERLINK("x"),\nhi',
    );
  });

  test('a run with no distance has no pace', () {
    final csv = buildRunsCsv([_row(distance: 0)], includeHeartRate: false);
    expect(csv.split('\n')[1], startsWith('2026-06-01T06:00:00.000Z,0,1500,0,'));
  });

  test('the local columns give the start in the runner\'s zone and the run in their unit', () {
    final rows = [
      _row(
          startedAt: '2026-06-01T23:30:00+00:00',
          distance: 10000,
          duration: 3725),
      {..._row(id: 'r0', distance: 0), 'started_at': null},
    ];
    final csv = buildRunsCsv(rows,
        includeHeartRate: false,
        local: RunsCsvLocal(unit: 'mi', offsetMinutes: (_) => 120));
    final lines = csv.split('\n');
    expect(lines[0], '$_header,local_date,local_time,distance,unit,time,pace');
    expect(lines[1], endsWith(',r1,,2026-06-02,01:30,6.21,mi,1:02:05,9:59'));
    expect(lines[2], endsWith(',r0,,,,0.00,mi,0:25:00,'));
  });

  test('no runs is a header on its own', () {
    expect(buildRunsCsv(const [], includeHeartRate: true), '$_header\n');
  });

  group('back into the app', () {
    final ride = Run(
      id: 'r1',
      startedAt: DateTime.utc(2026, 6, 1, 6),
      duration: const Duration(seconds: 1500),
      distanceMetres: 5012.4,
      track: const [],
      source: RunSource.app,
      metadata: const {'activity_type': 'cycle', 'title': 'Home'},
    );
    String file() => buildRunsCsv([
          _row(
            type: 'cycle',
            climb: 12,
            metadata: {'title': 'Home', 'avg_bpm': 130},
          ),
        ], includeHeartRate: true);

    test('a ride comes back as a ride with its title, climb and heart rate', () {
      final run = CsvRunImporter.parse(file()).runs.single;
      expect(run.metadata?['activity_type'], 'cycle');
      expect(run.metadata?['title'], 'Home');
      expect(run.metadata?['elevation_m'], 12);
      expect(run.metadata?['avg_bpm'], 130);
    });

    test('a run the account already has is not imported again', () {
      final parsed = CsvRunImporter.parse(file());
      expect(parsed.runsNotIn([ride]), isEmpty);
      expect(parsed.runsNotIn(const []), hasLength(1));
    });

    test('a file without ids is matched on start, length and time', () {
      final parsed = CsvRunImporter.parse(
        'date,distance_m,duration_s,pace_s_per_km,source\n'
        '2026-06-01T06:00:00.000Z,5012,1500,299,app\n'
        '2026-06-01T06:00:00.000Z,8000,1500,188,app\n'
        '2026-06-03T06:00:00.000Z,5012,1500,299,app\n',
      );
      expect(
        parsed.runsNotIn([ride]).map((r) => r.distanceMetres),
        [8000, 5012],
      );
    });

    test('a synced import is matched on its external id', () {
      final parsed = CsvRunImporter.parse(buildRunsCsv([
        _row(id: 'other', source: 'strava', externalId: 'strava:9'),
      ], includeHeartRate: false));
      final mine = Run(
        id: 'mine',
        startedAt: DateTime.utc(2025),
        duration: Duration.zero,
        distanceMetres: 1,
        track: const [],
        source: RunSource.strava,
        externalId: 'strava:9',
      );
      expect(parsed.runsNotIn([mine]), isEmpty);
    });
  });

  test('a byte-order mark and an unclosed quote cost only their own row', () {
    final parsed = CsvRunImporter.parse(
      '\uFEFFdate,distance_m,duration_s,title\n'
      '2026-06-01T06:00:00Z,"5000,1500,bad\n'
      '2026-06-02T06:00:00Z,6000,1500,good\n',
    );
    expect(parsed.runs.map((r) => r.distanceMetres), [6000]);
    expect(parsed.failures.total, 1);
  });

  test('export files are named for what they hold and the day', () {
    expect(
      exportFileName('runs', 'csv', now: DateTime(2026, 3, 7, 23, 59)),
      'threkir-runs-2026-03-07.csv',
    );
  });
}
