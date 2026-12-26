import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/csv_run_importer.dart';
import '../lib/imported_run_id.dart';
import '../lib/runs_csv.dart';

// The server's "Everything" download of one made-up account, as the Go
// builder writes it (apps/job_worker/internal/dataexport, rebuilt and checked
// by TestTheEverythingFixtureIsWhatTheBuilderWrites). Reading the committed
// file means a column the builder renames fails here, not on a runner's phone.
const _fixture =
    '../job_worker/internal/dataexport/testdata/everything_export.zip';

String _member(Archive zip, String name) =>
    utf8.decode(zip.findFile(name)!.content as List<int>);

Run _held(Map<String, dynamic> row) => Run(
      id: row['id'] as String,
      startedAt: DateTime.parse(row['started_at'] as String),
      duration: Duration(seconds: (row['duration_s'] as num).round()),
      distanceMetres: (row['distance_m'] as num).toDouble(),
      track: const [],
      source: RunSource.values.byName(row['source'] as String),
      externalId: row['external_id'] as String?,
      metadata: Map<String, dynamic>.from(row['metadata'] as Map),
    );

void main() {
  final zip = ZipDecoder().decodeBytes(File(_fixture).readAsBytesSync());
  final serverCsv = _member(zip, 'runs.csv');
  final rows = (jsonDecode(_member(zip, 'runs.json')) as List)
      .cast<Map<String, dynamic>>();
  final account = [for (final r in rows) _held(r)];
  Map<String, dynamic> row(String id) => rows.firstWhere((r) => r['id'] == id);

  group("the server's runs.csv from the Everything download", () {
    final parsed = CsvRunImporter.parse(serverCsv, userId: 'ben');
    String fileId(Run r) => parsed.exportedIds[r.id]!;

    test('the file has the server header, not the list header', () {
      final header = const LineSplitter().convert(serverCsv).first.split(',');
      expect(header.first, 'id');
      expect(header, containsAll(['started_at', 'external_id', 'metadata']));
      expect(header, isNot(contains('run_id')));
      expect(header, isNot(contains('date')));
    });

    test('every run row comes in and none is refused', () {
      expect(parsed.failures.items, isEmpty);
      expect(rows, isNotEmpty);
      expect(parsed.runs.map(fileId), rows.map((r) => r['id']));
    });

    test('no run is saved under the id the file names', () {
      final theirs = {for (final r in rows) r['id']};
      final signedOut = CsvRunImporter.parse(serverCsv);
      final cleo = CsvRunImporter.parse(serverCsv, userId: 'cleo');
      for (final (i, run) in parsed.runs.indexed) {
        expect(run.id, restoredCopyId('ben', fileId(run)),
            reason: 'the id a backup of the same account gives it here');
        expect(run.id, isNot(cleo.runs[i].id));
        expect(theirs, isNot(contains(run.id)));
        expect(theirs, isNot(contains(signedOut.runs[i].id)));
      }
      expect(cleo.runsNotIn(parsed.runs), isEmpty);
      expect(signedOut.runsNotIn(parsed.runs), isEmpty);
    });

    test('a run in Recently deleted is known by the file\'s id or the copy\'s',
        () {
      final [first, second, ...] = parsed.runs;
      expect(parsed.idsInTrash(parsed.runs, {fileId(first), second.id}),
          {first.id, second.id});
      expect(parsed.idsInTrash(parsed.runs, const {}), isEmpty);
    });

    test('start, distance, time and source are the account\'s own', () {
      for (final run in parsed.runs) {
        final from = row(fileId(run));
        expect(run.startedAt.isUtc, isTrue, reason: run.id);
        expect(run.startedAt, DateTime.parse(from['started_at'] as String),
            reason: run.id);
        expect(run.distanceMetres, (from['distance_m'] as num).round(),
            reason: run.id);
        expect(run.duration.inSeconds, from['duration_s'], reason: run.id);
        expect(run.source.name, from['source'], reason: run.id);
        expect(run.track, isEmpty);
      }
      final first = parsed.runs.firstWhere((r) => fileId(r).endsWith('1'));
      expect(first.startedAt, DateTime.utc(2026, 6, 1, 6));
      expect(first.distanceMetres, 10013);
      expect(first.duration, const Duration(minutes: 50));
    });

    test('a start written with another offset is the same instant', () {
      final shifted = serverCsv.replaceFirst(
          '2026-06-01T06:00:00+00:00,2026-06-01T06:50:00+00:00',
          '2026-06-01T08:00:00+02:00,2026-06-01T06:50:00+00:00');
      expect(shifted, isNot(serverCsv));
      final moved = CsvRunImporter.parse(shifted);
      final run = moved.runs
          .firstWhere((r) => moved.exportedIds[r.id]!.endsWith('1'));
      expect(run.startedAt.toUtc(), DateTime.utc(2026, 6, 1, 6));
    });

    test('an imported run keeps its external id; a recorded one gets a '
        'stable csv one', () {
      for (final run in parsed.runs) {
        final from = row(fileId(run));
        if (from['external_id'] != null) {
          expect(run.externalId, from['external_id'], reason: run.id);
        } else {
          expect(
              run.externalId,
              CsvRunImporter.syntheticExternalId(
                startedAt: run.startedAt,
                distanceM: run.distanceMetres,
                durationS: run.duration.inSeconds,
              ),
              reason: run.id);
        }
      }
      expect(parsed.runs.map((r) => r.externalId), contains('strava:9001'));
    });

    test('what the columns carry beyond the summary is kept', () {
      final byId = {for (final r in parsed.runs) fileId(r): r};
      for (final from in rows) {
        final run = byId[from['id']]!;
        final meta = run.metadata!;
        expect(meta[MetadataKeys.activityType], from['activity_type']);
        expect(run.routeId, from['route_id']);
        expect(meta[MetadataKeys.isDnf], from['is_dnf']);
        final theirs = from['metadata'] as Map;
        for (final key in theirs.keys) {
          expect(meta[key], theirs[key], reason: '${run.id} $key');
        }
        if (from['elevation_gain_m'] != null) {
          expect(meta[MetadataKeys.elevationM], from['elevation_gain_m']);
        }
        expect(meta[MetadataKeys.importedFrom], 'csv');
      }
      expect(rows.map((r) => r['activity_type']).toSet(), {'run', 'walk'});
      expect(rows.where((r) => r['route_id'] != null), isNotEmpty);
      expect(rows.where((r) => r['elevation_gain_m'] != null), isNotEmpty);
      expect(
          byId.values.where((r) => r.metadata![MetadataKeys.indoor] == true),
          hasLength(1));
      expect(
          byId.values.map((r) => r.metadata![MetadataKeys.title]),
          contains('River, "long" loop'));
    });

    test('a run marked did-not-finish comes back marked', () {
      const finished = ',app,run,false,Lost line,';
      expect(serverCsv, contains(finished));
      final dnf = CsvRunImporter.parse(
          serverCsv.replaceFirst(finished, ',app,run,true,Lost line,'));
      expect(dnf.failures.items, isEmpty);
      expect([
        for (final r in dnf.runs)
          if (r.metadata![MetadataKeys.isDnf] == true) dnf.exportedIds[r.id],
      ], [
        '22222222-2222-4222-8222-000000000004'
      ]);
    });

    test('back into the account it came from, nothing is new', () {
      expect(parsed.runsNotIn(account), isEmpty);
    });

    test('the file\'s own ids are enough to know a run is already held', () {
      final moved = [
        for (final r in account)
          Run(
            id: r.id,
            startedAt: r.startedAt.add(const Duration(days: 400)),
            duration: r.duration + const Duration(minutes: 9),
            distanceMetres: r.distanceMetres + 900,
            track: const [],
            source: r.source,
          ),
      ];
      expect(parsed.runsNotIn(moved), isEmpty);
    });

    test('held under other ids, the start, length and time still match', () {
      final renamed = [
        for (final (i, r) in account.indexed)
          Run(
            id: 'local-$i',
            startedAt: r.startedAt,
            duration: r.duration,
            distanceMetres: r.distanceMetres,
            track: const [],
            source: r.source,
          ),
      ];
      expect(parsed.runsNotIn(renamed), isEmpty);
    });

    test('into an account that holds none of them, every run is new', () {
      expect(parsed.runsNotIn(const []), hasLength(rows.length));
      final other = Run(
        id: 'someone-elses',
        startedAt: DateTime.utc(2026, 6, 1, 6),
        duration: const Duration(minutes: 31),
        distanceMetres: 5000,
        track: const [],
        source: RunSource.app,
      );
      expect(parsed.runsNotIn([other]), hasLength(rows.length));
    });

    test('a second import of the same file parses to the same runs', () {
      final again = CsvRunImporter.parse(serverCsv, userId: 'ben');
      expect(again.runs.map((r) => r.id), parsed.runs.map((r) => r.id));
      expect(again.runs.map((r) => r.externalId),
          parsed.runs.map((r) => r.externalId));
      expect(again.runsNotIn(parsed.runs), isEmpty);
    });
  });

  group('"A list of my runs" for the same account', () {
    for (final local in [null, const RunsCsvLocal(unit: 'mi')]) {
      final name = local == null ? 'machine columns' : 'with local columns';
      final listCsv =
          buildRunsCsv(rows, includeHeartRate: true, local: local);
      final parsed = CsvRunImporter.parse(listCsv);

      test('$name: the header is the list one', () {
        final header = const LineSplitter().convert(listCsv).first.split(',');
        expect(header.take(kRunsCsvColumns.length), kRunsCsvColumns);
        expect(header, isNot(contains('id')));
      });

      test('$name: every run comes in with the account\'s values', () {
        expect(parsed.failures.items, isEmpty);
        expect(parsed.runs, hasLength(rows.length));
        for (final run in parsed.runs) {
          final from = row(parsed.exportedIds[run.id]!);
          expect(run.startedAt.isUtc, isTrue);
          expect(run.startedAt, DateTime.parse(from['started_at'] as String));
          expect(run.distanceMetres, (from['distance_m'] as num).round());
          expect(run.duration.inSeconds, from['duration_s']);
          expect(run.source.name, from['source']);
          expect(run.metadata![MetadataKeys.activityType],
              from['activity_type']);
          expect(run.metadata![MetadataKeys.title],
              (from['metadata'] as Map)['title']);
          if (from['external_id'] != null) {
            expect(run.externalId, from['external_id']);
          }
          expect(run.id, stableRunIdFromExternalId(run.externalId!));
          expect(run.id, isNot(from['id']));
        }
      });

      test('$name: back into the account it came from, nothing is new', () {
        expect(parsed.runsNotIn(account), isEmpty);
        expect(parsed.runsNotIn(const []), hasLength(rows.length));
      });
    }

    test('both files name the same runs', () {
      final list = CsvRunImporter.parse(
          buildRunsCsv(rows, includeHeartRate: true));
      final server = CsvRunImporter.parse(serverCsv);
      expect(list.exportedIds.values.toSet(),
          server.exportedIds.values.toSet());
      expect(list.runsNotIn(server.runs), isEmpty);
      expect(server.runsNotIn(list.runs), isEmpty);
    });
  });
}
