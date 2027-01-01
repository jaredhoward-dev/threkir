import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/cross_source_dedup.dart';
import '../lib/import_failures.dart';
import '../lib/imported_run_id.dart';
import '../lib/local_run_store.dart';
import '../lib/strava_import_service.dart';
import '../lib/strava_importer.dart';
import 'strava_archive_helper.dart';
import 'strava_importer_zip_test.dart' show treadmillFit;

/// A whole archive, as Strava writes one (issue #1638): invented data in the
/// real column set, the phone's half of
/// apps/web/src/lib/integrations/strava_archive_import.test.ts.

const _gpx = '''<?xml version="1.0"?>
<gpx version="1.1" creator="test"><trk><trkseg>
  <trkpt lat="47.37" lon="8.54"><ele>400</ele><time>2024-03-21T06:30:00Z</time></trkpt>
  <trkpt lat="47.371" lon="8.541"><ele>405</ele><time>2024-03-21T07:00:00Z</time></trkpt>
</trkseg></trk></gpx>''';

String _id(int n) => '90000000${'$n'.padLeft(2, '0')}';

FullStravaRow _run(
  int n, {
  String? name,
  String? date,
  String type = 'Run',
  String file = '',
  double metres = 5000,
}) =>
    FullStravaRow(
      id: _id(n),
      date: date ?? 'Mar $n, 2024, 6:30:00 AM',
      name: name ?? 'Activity $n',
      type: type,
      file: file,
      metres: metres,
    );

Map<String, List<int>> _englishArchive() => {
      'activities.csv': utf8.encode(fullStravaCsv([
        FullStravaRow(
          id: _id(1),
          date: 'Mar 1, 2024, 6:30:00 AM',
          name: 'Morning Run',
          file: 'activities/9000000001.fit.gz',
          description: 'Felt strong, "negative" split.\nWindy on the way back',
          privateNote: 'left knee again',
          gear: 'Aurora Glide 4',
          elapsedS: 1900,
          metres: 5012.3,
          gainM: 42.4,
          cadence: 86,
          maxHr: 172,
          avgHr: 151.4,
          media: 'media/a1.jpg',
        ),
        _run(2, file: 'activities/9000000002.fit'),
        _run(3,
            name: 'Treadmill', file: 'activities/9000000003.fit', metres: 4800),
        _run(4, name: 'Typed in by hand'),
        _run(5,
            type: 'Ride', file: 'activities/9000000005.fit.gz', metres: 40000),
        _run(6, type: 'Virtual Ride'),
        _run(7, type: 'Swim', metres: 1500),
        _run(8, type: 'Yoga', metres: 0),
        _run(9, type: 'Weight Training', metres: 0),
        _run(10, type: 'Workout', metres: 0),
        _run(11, type: 'Walk', metres: 3000),
        _run(12, type: 'Hike', metres: 12000),
        _run(13, name: 'Also on the watch', metres: 10000),
        _run(14, name: 'Synced before', file: 'activities/9000000014.fit'),
        _run(15, name: 'File missing', file: 'activities/9000000015.gpx.gz'),
        _run(16, name: 'File corrupt', file: 'activities/9000000016.fit'),
        _run(17, name: 'Gzip corrupt', file: 'activities/9000000017.fit.gz'),
        _run(18, name: 'No date', date: ''),
        _run(20, name: 'Watch died', file: 'activities/9000000020.fit'),
        _run(19, type: 'Virtual Run'),
        _run(21, name: 'From a GPX', file: 'activities/9000000021.gpx'),
        _run(22, name: ''),
      ])),
      'activities/9000000001.fit.gz': gzip.encode(gpsFit()),
      'activities/9000000002.fit': gpsFit(),
      'activities/9000000003.fit': treadmillFit(),
      'activities/9000000005.fit.gz': gzip.encode(gpsFit()),
      'activities/9000000014.fit': gpsFit(),
      'activities/9000000016.fit': utf8.encode('this is not a FIT file'),
      'activities/9000000017.fit.gz': utf8.encode('this is not gzip'),
      'activities/9000000020.fit': gpsFit(session: false),
      'activities/9000000021.gpx': utf8.encode(_gpx),
      'media/a1.jpg': utf8.encode('a'),
    };

/// A run recorded on a watch and one the linked account brought earlier.
const _knownIds = {'strava:9000000014'};
final _efforts = <TimedEffort>[
  (
    startedAt: DateTime.utc(2024, 3, 13, 6, 30, 40),
    distanceMetres: 10120,
    duration: const Duration(minutes: 50),
  ),
];

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('strava_audit_'));
  tearDown(() => dir.deleteSync(recursive: true));

  File english() => writeStravaZip('${dir.path}/strava.zip', _englishArchive());

  test('a whole English archive: what is added, left out, already here '
      'and failed', () async {
    final r = await readWholeArchive(english(),
        knownIds: _knownIds, efforts: _efforts);

    expect(r.runs.map((x) => x.metadata!['strava_id']), [
      for (final n in [1, 2, 3, 4, 11, 12, 17, 20, 19, 21, 22]) _id(n),
    ]);
    expect(r.leftOut, {
      StravaLeftOutKind.ride: 2,
      StravaLeftOutKind.swim: 1,
      StravaLeftOutKind.yoga: 1,
      StravaLeftOutKind.gym: 2,
    });
    expect(r.alreadyHere, 2);
    expect(r.failures.items.map((f) => (f.name, f.reason)), [
      ('File missing', ImportFailureReason.unparseable),
      ('File corrupt', ImportFailureReason.unparseable),
      ('No date', ImportFailureReason.unparseable),
    ]);
    expect(r.unreadableMaps.items.map((f) => (f.name, f.reason)), [
      ('Gzip corrupt', ImportFailureReason.unparseable),
    ]);
    expect(r.photos, 0);

    final byId = {for (final x in r.runs) x.metadata!['strava_id']: x};
    expect(
      [for (final n in [1, 11, 12]) byId[_id(n)]!.metadata!['activity_type']],
      ['run', 'walk', 'hike'],
    );
    expect(
      [for (final n in [1, 2, 3, 4, 17, 21]) byId[_id(n)]!.track.length],
      [5, 5, 0, 0, 0, 2],
    );
    expect(byId[_id(3)]!.metadata!['indoor'], true);
    expect(byId[_id(19)]!.metadata!['indoor'], true);
    expect(byId[_id(4)]!.metadata!.containsKey('indoor'), isFalse);
    expect(r.heartRate.keys, [byId[_id(3)]!.id],
        reason: 'the treadmill file has heart rate and no positions');
  });

  test('a run whose file will not unpack is the csv row, without a map',
      () async {
    final r = await readWholeArchive(english(),
        knownIds: _knownIds, efforts: _efforts);
    final run = r.runs.singleWhere((x) => x.metadata!['strava_id'] == _id(17));
    expect(run.track, isEmpty);
    expect(run.distanceMetres, 5000);
    expect(run.duration, const Duration(seconds: 1800));
    expect(run.metadata!['title'], 'Gzip corrupt');
    expect(r.unreadableMaps.items.single.startedAt, '2024-03-17T06:30:00.000Z');
  });

  test('a FIT cut off before its session keeps the points it has', () async {
    final r = await readWholeArchive(english(),
        knownIds: _knownIds, efforts: _efforts);
    final run = r.runs.singleWhere((x) => x.metadata!['strava_id'] == _id(20));
    expect(run.track, hasLength(5));
    expect(run.track.map((w) => w.bpm), [140, 141, 142, 143, 144]);
    expect(r.unreadableMaps.items.map((f) => f.name),
        isNot(contains('Watch died')));
  });

  test('a run keeps what its csv row says: times, climb, heart rate, '
      'cadence, notes', () async {
    final r = await readWholeArchive(english(),
        knownIds: _knownIds, efforts: _efforts);
    final run = r.runs.first;
    expect(run.id, stableRunIdFromExternalId('strava:9000000001'));
    expect(run.externalId, 'strava:9000000001');
    expect(run.startedAt, DateTime.utc(2024, 3, 1, 6, 30));
    expect(run.duration, const Duration(seconds: 1800));
    expect(run.distanceMetres, closeTo(5012.3, 0.01));
    expect(run.track, hasLength(5));
    final meta = {...run.metadata!}..remove('imported_at');
    expect(meta, containsPair('title', 'Morning Run'));
    expect(meta, containsPair('activity_type', 'run'));
    expect(meta, containsPair('strava_id', '9000000001'));
    expect(meta, containsPair('imported_from', 'strava'));
    expect(meta, containsPair('strava_activity_type', 'Run'));
    expect(meta, containsPair('avg_bpm', 151));
    expect(meta, containsPair('max_bpm', 172));
    expect(meta, containsPair('cadence_spm', 172));
    expect(meta, containsPair('elevation_m', 42));
    expect(meta,
        containsPair('notes', 'Felt strong, "negative" split.\nWindy on the way back'));
    expect(jsonEncode(meta), isNot(contains('left knee')),
        reason: 'the private note is not kept');
  });

  test('a row with no Activity Name has no title, as on web', () async {
    final r = await readWholeArchive(english(),
        knownIds: _knownIds, efforts: _efforts);
    final run = r.runs.singleWhere((x) => x.metadata!['strava_id'] == _id(22));
    expect(run.metadata!.containsKey('title'), isFalse);
  });

  test('a row that fails with no Activity Name is named by its id', () async {
    final r = await readWholeArchive(writeStravaZip('${dir.path}/s.zip', {
      'activities.csv': utf8.encode(fullStravaCsv([
        _run(1, name: '', file: 'activities/gone.fit'),
        _run(2, name: '', file: 'activities/2.fit.gz'),
      ])),
      'activities/2.fit.gz': const [],
    }));
    expect(r.failures.items.single.name, _id(1));
    expect(r.unreadableMaps.items.single.name, _id(2));
    expect(r.runs.single.externalId, 'strava:${_id(2)}');
  });

  group('the same start and distance twice in one archive', () {
    FullStravaRow at(int n, String time, {double metres = 400, int elapsedS = 90}) =>
        FullStravaRow(
          id: _id(n),
          date: 'Mar 1, 2024, $time AM',
          name: 'Activity $n',
          type: 'Run',
          file: '',
          metres: metres,
          elapsedS: elapsedS,
          movingS: elapsedS,
        );
    File zipOf(List<FullStravaRow> rows) =>
        writeStravaZip('${dir.path}/strava.zip', {
          'activities.csv': utf8.encode(fullStravaCsv(rows)),
        });

    test('are told apart by the case table every copy of the rule replays',
        () {
      final cases = (jsonDecode(
              File('../../fixtures/strava_other_upload_cases.json')
                  .readAsStringSync()) as Map<String, dynamic>)['cases'] as List;
      expect(cases.length, greaterThanOrEqualTo(18));
      TimedEffort effort(dynamic e) => (
            startedAt: DateTime.utc(2026, 4, 15, 7)
                .add(Duration(seconds: e['start_s'] as int)),
            distanceMetres: (e['distance_m'] as num).toDouble(),
            duration: Duration(seconds: e['duration_s'] as int),
          );
      for (final c in cases) {
        final known = KnownEfforts(const [],
            sameSource: (c['held'] as List).map(effort));
        final candidate = effort(c['candidate']);
        expect(
            known.contains(candidate.startedAt, candidate.distanceMetres,
                duration: candidate.duration),
            c['other_upload'],
            reason: c['name'] as String);
      }
    });

    test('repeats of a track session, one after another, are all added',
        () async {
      final r = await readWholeArchive(zipOf([
        at(1, '6:30:00'),
        at(2, '6:32:30'),
        at(3, '6:35:00'),
      ]));
      expect(r.runs.map((x) => x.metadata!['strava_id']),
          [_id(1), _id(2), _id(3)]);
      expect(r.alreadyHere, 0);
    });

    test('one run uploaded by a watch and by a phone is added once',
        () async {
      final r = await readWholeArchive(zipOf([
        at(1, '6:30:00', metres: 5000, elapsedS: 1900),
        at(2, '6:30:20', metres: 5050, elapsedS: 1880),
      ]));
      expect(r.runs.map((x) => x.metadata!['strava_id']), [_id(1)]);
      expect(r.alreadyHere, 1);
    });

    test('one run uploaded twice with no time in either row is added once, '
        'by the time its file spans', () async {
      const halfHour = '''<?xml version="1.0"?>
<gpx version="1.1" creator="test"><trk><trkseg>
  <trkpt lat="47.37" lon="8.54"><ele>400</ele><time>2024-03-01T06:30:00Z</time></trkpt>
  <trkpt lat="47.371" lon="8.541"><ele>405</ele><time>2024-03-01T07:00:00Z</time></trkpt>
</trkseg></trk></gpx>''';
      FullStravaRow untimed(int n, String time, {String file = ''}) =>
          FullStravaRow(
            id: _id(n),
            date: 'Mar 1, 2024, $time AM',
            name: 'Activity $n',
            file: file,
            elapsedS: 0,
            movingS: 0,
          );
      final r = await readWholeArchive(
          writeStravaZip('${dir.path}/strava.zip', {
        'activities.csv': utf8.encode(fullStravaCsv([
          untimed(1, '6:30:00', file: 'activities/1.gpx'),
          untimed(2, '6:30:00', file: 'activities/2.gpx'),
        ])),
        'activities/1.gpx': utf8.encode(halfHour),
        'activities/2.gpx': utf8.encode(halfHour),
      }));
      expect(r.runs.map((x) => (x.externalId, x.duration.inSeconds)),
          [('strava:${_id(1)}', 1800)]);
      expect(r.alreadyHere, 1);

      // With no file there is no span: neither lasted any time, so both are
      // kept.
      final bare = await readWholeArchive(
          writeStravaZip('${dir.path}/bare.zip', {
        'activities.csv': utf8.encode(fullStravaCsv([
          untimed(3, '8:30:00'),
          untimed(4, '8:30:00'),
        ])),
      }));
      expect(bare.runs.map((x) => x.duration.inSeconds), [0, 0]);
      expect(bare.alreadyHere, 0);
    });

    group('the second upload of a run just added (decisions § 3523)', () {
      FullStravaRow upload(int n, String time,
              {String file = '',
              String gear = '',
              double? avgHr,
              int movingS = 1800,
              double metres = 5000}) =>
          FullStravaRow(
            id: _id(n),
            date: 'Mar 1, 2024, $time AM',
            name: 'Activity $n',
            file: file,
            gear: gear,
            avgHr: avgHr,
            movingS: movingS,
            metres: metres,
          );
      Future<WholeArchive> read(List<FullStravaRow> rows) =>
          readWholeArchive(writeStravaZip('${dir.path}/strava.zip', {
            'activities.csv': utf8.encode(fullStravaCsv(rows)),
            'activities/gps.fit': gpsFit(),
            'activities/indoor.fit': treadmillFit(),
            'activities/gps5k.fit': gpsFit(stream: false, sessionMetres: 5000),
            'activities/broken.fit.gz': utf8.encode('this is not gzip'),
            'activities/broken.fit': utf8.encode('this is not a FIT file'),
          }));

      test('gives it the map, heart rate and the average it lacks', () async {
        final r = await read([
          upload(1, '6:30:00', file: 'activities/broken.fit.gz'),
          upload(2, '6:30:20',
              file: 'activities/gps.fit', avgHr: 151, metres: 5050),
        ]);
        final run = r.runs.single;
        expect(run.externalId, 'strava:${_id(1)}');
        expect(run.distanceMetres, 5000);
        expect(run.metadata!['title'], 'Activity 1');
        expect(run.track.map((p) => p.bpm), [140, 141, 142, 143, 144]);
        expect(run.metadata!['avg_bpm'], 151);
        expect(r.unreadableMaps.isEmpty, isTrue);
        expect(r.heartRate, isEmpty, reason: 'it is along the track');
        expect(r.alreadyHere, 1);
        expect(r.failures.isEmpty, isTrue);
      });

      test('replaces nothing it has', () async {
        final r = await read([
          upload(1, '6:30:00', file: 'activities/indoor.fit', avgHr: 140),
          upload(2, '6:30:20', file: 'activities/gps.fit', avgHr: 151),
        ]);
        final alone = await read([
          upload(1, '6:30:00', file: 'activities/indoor.fit', avgHr: 140),
        ]);
        final run = r.runs.single;
        expect(run.metadata!['avg_bpm'], 140);
        expect(r.heartRate, alone.heartRate);
        expect(r.heartRate, isNotEmpty);
        expect(run.track, hasLength(5));
        expect(run.track.every((p) => p.bpm == null), isTrue,
            reason: 'its own readings are kept apart from the map');

        final whole = await read([
          upload(1, '6:30:00', file: 'activities/gps.fit', avgHr: 140),
          upload(2, '6:30:20', file: 'activities/indoor.fit', avgHr: 151),
        ]);
        expect(whole.runs.single.metadata!['avg_bpm'], 140);
        expect(whole.heartRate, isEmpty);
      });

      test('gives it them when neither row, or only one, states a distance',
          () async {
        for (final (first, second) in [
          (0.0, 0.0),
          (5000.0, 0.0),
          (0.0, 5000.0),
        ]) {
          final r = await read([
            upload(1, '6:30:00', file: 'activities/indoor.fit', metres: first),
            upload(2, '6:30:20',
                file: 'activities/gps5k.fit',
                avgHr: 151,
                metres: second,
                gear: 'Pegasus'),
          ]);
          final run = r.runs.single;
          expect(run.distanceMetres, 5000, reason: '$first, $second');
          expect(run.track, hasLength(5), reason: '$first, $second');
          expect(run.metadata!['avg_bpm'], 151, reason: '$first, $second');
          expect(r.alreadyHere, 1);
        }
      });

      test('with no distance and a file that measures another is its own run',
          () async {
        final r = await read([
          upload(1, '6:30:00', file: 'activities/indoor.fit', metres: 0),
          upload(2, '6:30:20', file: 'activities/gps.fit', metres: 0),
        ]);
        expect(r.runs.map((x) => x.track.length), [0, 5]);
        expect(r.alreadyHere, 0);
      });

      test('that cannot be read leaves the run as it was', () async {
        final r = await read([
          upload(1, '6:30:00', file: 'activities/broken.fit.gz'),
          upload(2, '6:30:20', file: 'activities/broken.fit'),
        ]);
        expect(r.runs.single.track, isEmpty);
        expect(r.unreadableMaps.items.map((f) => f.name), ['Activity 1']);
        expect(r.failures.isEmpty, isTrue);
        expect(r.alreadyHere, 1);
      });

      test('the next lap of a session is not one', () async {
        final r = await read([
          upload(1, '6:30:00', movingS: 90, metres: 400),
          upload(2, '6:32:00',
              movingS: 90, metres: 400, file: 'activities/gps.fit'),
        ]);
        expect(r.runs.map((x) => x.track.length), [0, 5]);
      });
    });

    test('a repeat is added when the one before it is already here from '
        'Strava, and the other upload of a run already here is not',
        () async {
      final r = await readWholeArchive(
        zipOf([
          at(2, '6:32:30'),
          at(4, '7:00:20', metres: 5050, elapsedS: 1880),
        ]),
        stravaEfforts: [
          (
            startedAt: DateTime.utc(2024, 3, 1, 6, 30),
            distanceMetres: 400,
            duration: const Duration(seconds: 90),
          ),
          (
            startedAt: DateTime.utc(2024, 3, 1, 7),
            distanceMetres: 5000,
            duration: const Duration(seconds: 1900),
          ),
        ],
      );
      expect(r.runs.map((x) => x.metadata!['strava_id']), [_id(2)]);
      expect(r.alreadyHere, 1);
    });

    test('the repeat after one already here from another provider is added, '
        'and a copy of it is not', () async {
      for (final (seconds, added) in [(90, 1), (151, 0), (0, 0)]) {
        final r = await readWholeArchive(zipOf([at(2, '6:32:30')]), efforts: [
          (
            startedAt: DateTime.utc(2024, 3, 1, 6, 30),
            distanceMetres: 400,
            duration: Duration(seconds: seconds),
          ),
        ]);
        expect(r.runs, hasLength(added), reason: '$seconds s');
        expect(r.alreadyHere, 1 - added, reason: '$seconds s');
      }
    });
  });

  test('the whole archive a second time adds nothing and fails the same rows',
      () async {
    final first = await readWholeArchive(english(),
        knownIds: _knownIds, efforts: _efforts);
    final second = await readWholeArchive(english(), knownIds: {
      ..._knownIds,
      for (final x in first.runs) x.externalId!,
    }, efforts: _efforts);
    expect(second.runs, isEmpty);
    expect(second.alreadyHere, first.alreadyHere + first.runs.length);
    expect(second.leftOut, first.leftOut);
    expect(second.failures.items.map((f) => f.name),
        first.failures.items.map((f) => f.name));
  });

  test('an account in a language read by position, in miles, with day-first '
      'dates', () async {
    FullStravaRow row(String id, String date, String type,
            {String shown = '3,11', double metres = 5005, bool full = false}) =>
        FullStravaRow(
          id: id,
          date: date,
          name: 'Actividad $id',
          type: type,
          shown: shown,
          metres: metres,
          gainM: full ? 30 : null,
          avgHr: full ? 150 : null,
          maxHr: full ? 170 : null,
          cadence: full ? 85 : null,
        );
    final r = await readWholeArchive(writeStravaZip('${dir.path}/es.zip', {
      'activities.csv': utf8.encode(fullStravaCsv([
        row('1', '10 mar 2024 6:30:00', 'Carrera', full: true),
        row('2', '11/03/2024 06:30:00', 'Carrera de montaña'),
        row('3', '12.03.2024, 06:30:00', 'Caminata'),
        row('4', '13 mar 2024 6:30:00', 'Vuelta ciclística',
            shown: '24,85', metres: 40000),
        row('5', '14 mar 2024 6:30:00', 'Natación'),
        row('6', '15 mar 2024 6:30:00', 'Yoga'),
      ], header: spanishStravaHeader)),
    }));
    expect(r.failures.items, isEmpty);
    expect(r.leftOut, {
      StravaLeftOutKind.ride: 1,
      StravaLeftOutKind.swim: 1,
      StravaLeftOutKind.yoga: 1,
    });
    expect(
      r.runs.map((x) =>
          (x.startedAt, x.metadata!['activity_type'], x.distanceMetres)),
      [
        (DateTime.utc(2024, 3, 10, 6, 30), 'run', 5005.0),
        (DateTime.utc(2024, 3, 11, 6, 30), 'run', 5005.0),
        (DateTime.utc(2024, 3, 12, 6, 30), 'walk', 5005.0),
      ],
    );
    final meta = r.runs.first.metadata!;
    expect(r.runs.first.duration, const Duration(seconds: 1800));
    expect(
      [meta['elevation_m'], meta['avg_bpm'], meta['max_bpm'], meta['cadence_spm']],
      [30, 150, 170, 170],
    );
  });

  test('an old export with one Distance column in miles is read in miles',
      () async {
    final r = await readWholeArchive(writeStravaZip('${dir.path}/mi.zip', {
      'activities.csv': utf8.encode(
          'Activity ID,Activity Date,Activity Name,Activity Type,'
          'Elapsed Time,Distance (mi),Filename\n'
          '1,"Mar 1, 2024, 6:30:00 AM",Lunch Run,Run,1800,3.11,\n'),
    }));
    expect(r.runs.single.distanceMetres, closeTo(5005, 1));
  });

  group('member names written with backslashes', () {
    Future<void> sameAsSlashes(String folder) async {
      final slashes = await readWholeArchive(english(),
          knownIds: _knownIds, efforts: _efforts);
      final zip = writeStravaZip(
        '${dir.path}/windows.zip',
        {..._englishArchive(), 'activities/': const [], 'media/': const []},
        folder: folder,
        separator: r'\',
      );
      final r = await readWholeArchive(zip,
          knownIds: _knownIds, efforts: _efforts);

      expect(r.runs.map((x) => x.id), slashes.runs.map((x) => x.id));
      expect(r.runs.map((x) => x.track.length),
          slashes.runs.map((x) => x.track.length));
      expect(r.failures.items.map((f) => f.name),
          slashes.failures.items.map((f) => f.name));
      expect(r.unreadableMaps.items.map((f) => f.name),
          slashes.unreadableMaps.items.map((f) => f.name));
      expect(r.heartRate.keys, slashes.heartRate.keys);
      expect(r.photos, slashes.photos);
      expect(readStravaArchiveMembers(zip.path, ['media/a1.jpg', 'media/'])
          .map((name, bytes) => MapEntry(name, utf8.decode(bytes))),
          {'media/a1.jpg': 'a'});
    }

    test('at the root (`activities\\1.fit.gz`) import the same runs',
        () => sameAsSlashes(''));

    test('one folder down (`export_1\\activities.csv`) import the same runs',
        () => sameAsSlashes('export_1/'));
  });

  test('a gzip member cut short, and one of random bytes, are runs without '
      'a map', () async {
    final whole = gzip.encode(gpsFit());
    final noise = Random(1638);
    final r = await readWholeArchive(writeStravaZip('${dir.path}/gz.zip', {
      'activities.csv': utf8.encode(fullStravaCsv([
        _run(1, name: 'Cut short', file: 'activities/1.fit.gz'),
        _run(2, name: 'Header only', file: 'activities/2.fit.gz'),
        _run(3, name: 'Random bytes', file: 'activities/3.fit.gz'),
        _run(4, name: 'Whole', file: 'activities/4.fit.gz'),
        _run(5, name: 'Two members', file: 'activities/5.gpx.gz'),
      ])),
      'activities/1.fit.gz': whole.sublist(0, whole.length ~/ 2),
      'activities/2.fit.gz': whole.sublist(0, 10),
      'activities/3.fit.gz': [for (var i = 0; i < 512; i++) noise.nextInt(256)],
      'activities/4.fit.gz': whole,
      'activities/5.gpx.gz': [
        ...gzip.encode(utf8.encode(_gpx.substring(0, 60))),
        ...gzip.encode(utf8.encode(_gpx.substring(60))),
      ],
    }));
    expect(r.failures.items, isEmpty);
    expect(r.unreadableMaps.items.map((f) => f.name),
        ['Cut short', 'Header only', 'Random bytes']);
    expect(r.runs.map((x) => x.track.length), [0, 0, 0, 5, 2]);
    expect(r.runs.map((x) => x.distanceMetres), everyElement(5000));
  });

  group('the import service', () {
    late LocalRunStore store;
    late File state;

    setUp(() async {
      state = File('${dir.path}/strava_import.json');
      store = LocalRunStore();
      await store.init(overrideDirectory: Directory('${dir.path}/runs'));
    });

    test('keeps a run whose file will not unpack and names it apart from '
        'the failures, across a relaunch', () async {
      final zip = writeStravaZip('${dir.path}/two.zip', {
        'activities.csv': utf8.encode(fullStravaCsv([
          _run(1, name: 'Gzip corrupt', file: 'activities/1.fit.gz'),
          _run(2, name: 'Gone', file: 'activities/2.fit'),
          _run(3),
        ])),
        'activities/1.fit.gz': utf8.encode('this is not gzip'),
      });
      StravaImportService.debugUseStateFile(store, state);
      final service = StravaImportService.of(store)..start(zip.path);
      await service.debugRunning;

      expect(service.progress.phase, StravaImportPhase.done);
      expect(service.progress.added, 2);
      expect(service.failures.items.map((f) => f.name), ['Gone']);
      expect(service.unreadableMaps.items.map((f) => f.name), ['Gzip corrupt']);
      expect(store.summaries.map((s) => s.externalId).toSet(),
          {'strava:${_id(1)}', 'strava:${_id(3)}'});

      StravaImportService.debugUseStateFile(store, state);
      final relaunched = StravaImportService.of(store);
      await relaunched.resume();
      expect(relaunched.unreadableMaps.items.map((f) => f.name),
          ['Gzip corrupt']);

      await relaunched.dismiss();
      expect(relaunched.unreadableMaps.isEmpty, isTrue);
    });

    test('a position saved before unreadable maps were kept still resumes',
        () async {
      state.writeAsStringSync(jsonEncode({
        'v': 1,
        'path': null,
        'owner': null,
        'phase': 'done',
        'tries': 0,
        'rows': 1,
        'next_row': 1,
        'added': 1,
        'already_here': 0,
        'left_out': <String, int>{},
        'photos': 0,
        'heart_rate_dropped': 0,
        'first_run': null,
        'last_run': null,
        'failures': <Object>[],
        'failures_truncated': 0,
      }));
      StravaImportService.debugUseStateFile(store, state);
      final service = StravaImportService.of(store);
      await service.resume();
      expect(service.progress.phase, StravaImportPhase.done);
      expect(service.unreadableMaps.isEmpty, isTrue);
    });
  });

  Future<WholeArchive> single(List<int> fit, {double metres = 0}) =>
      readWholeArchive(writeStravaZip('${dir.path}/one.zip', {
        'activities.csv': utf8.encode(fullStravaCsv([
          FullStravaRow(
            id: '1',
            date: 'Mar 1, 2024, 6:30:00 AM',
            name: 'Run 1',
            file: 'activities/1.fit',
            metres: metres,
          ),
        ])),
        'activities/1.fit': fit,
      }));

  test('a FIT with no session and fewer than two positions keeps its run and '
      'is a map the archive cannot give, as on web (decisions § 3657)',
      () async {
    for (final points in [0, 1]) {
      final r = await single(gpsFit(session: false, points: points),
          metres: 4800);
      expect(r.runs.single.track.length, lessThan(2));
      expect(r.failures.items, isEmpty);
      expect(r.unreadableMaps.items.single.detail, contains('no session'),
          reason: '$points points');
    }
    final two =
        await single(gpsFit(session: false, points: 2), metres: 4800);
    expect(two.unreadableMaps.items, isEmpty);
    expect(two.runs.single.track, hasLength(2));
  });

  test('a row with no distance takes the session total, else the length of '
      'the line, as on web (decisions § 3657)', () async {
    for (final (fit, metres) in [
      (gpsFit(stream: false, sessionMetres: 47), 47),
      (gpsFit(stream: false, sessionMetres: 0), 44),
      (gpsFit(stream: false, session: false), 44),
    ]) {
      expect((await single(fit)).runs.single.distanceMetres.round(), metres);
    }
  });

  test('a row with no distance is compared by its file\'s '
      '(decisions § 3657)', () async {
    final zip = writeStravaZip('${dir.path}/held.zip', {
      'activities.csv': utf8.encode(fullStravaCsv([
        const FullStravaRow(
          id: '1',
          date: 'Mar 1, 2024, 6:30:00 AM',
          name: 'Run 1',
          file: 'activities/1.fit',
          metres: 0,
        ),
      ])),
      'activities/1.fit': treadmillFit(),
    });
    for (final (metres, added) in [(5000.0, 0), (9000.0, 1)]) {
      final r = await readWholeArchive(zip, efforts: [
        (
          startedAt: DateTime.utc(2024, 3, 1, 6, 30, 2),
          distanceMetres: metres,
          duration: const Duration(minutes: 30),
        ),
      ]);
      expect(r.runs, hasLength(added));
      expect(r.alreadyHere, 1 - added);
    }
  });
}
