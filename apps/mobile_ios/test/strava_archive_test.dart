import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/import_failures.dart';
import '../lib/import_refusal.dart';
import '../lib/imported_run_id.dart';
import '../lib/strava_importer.dart';
import 'strava_archive_helper.dart';

/// `StravaArchive` over archives shaped like Strava's own. The column, date
/// and sport rules are core_models' and are tested there against the shared
/// fixture; this is what the reader does with them.

const _header = [
  'Activity ID', 'Activity Date', 'Activity Name', 'Activity Type',
  'Activity Description', 'Elapsed Time', 'Distance', 'Max Heart Rate',
  'Relative Effort', 'Commute', 'Activity Private Note', 'Activity Gear',
  'Filename', 'Athlete Weight', 'Bike Weight', 'Elapsed Time', 'Moving Time',
  'Distance', 'Max Speed', 'Average Speed', 'Elevation Gain',
  'Average Cadence', 'Max Heart Rate', 'Average Heart Rate', 'Media',
];

List<String> _row(
  int id, {
  String? date,
  String name = 'Morning Run',
  String type = 'Run',
  String description = '',
  String privateNote = '',
  String file = '',
  String elapsed = '2400.0',
  String moving = '1800.0',
  String metres = '5000.0',
  String media = '',
}) =>
    [
      '$id', date ?? 'Apr ${id % 28 + 1}, ${2000 + id ~/ 28}, 7:30:00 AM',
      name, type, description, '2400', '5.00', '', '', 'false', privateNote,
      'Blue Shoes', file, '', '', elapsed, moving, metres, '', '', '41.6',
      '85.5', '172.0', '148.6', media,
    ];

String _csv(List<List<String>> rows) => rows
    .map((r) => r.map((c) => '"${c.replaceAll('"', '""')}"').join(','))
    .join('\n');

String _tcx({String lead = '', int points = 3}) => '$lead'
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<TrainingCenterDatabase><Activities><Activity Sport="Running"><Lap>'
    '<Track>${[
      for (var i = 0; i < points; i++)
        '<Trackpoint><Time>2026-04-09T07:${'$i'.padLeft(2, '0')}:00Z</Time>'
            '<Position><LatitudeDegrees>${47.37 + i / 1000}</LatitudeDegrees>'
            '<LongitudeDegrees>8.54</LongitudeDegrees></Position>'
            '<AltitudeMeters>400</AltitudeMeters>'
            '<DistanceMeters>${i * 111}</DistanceMeters>'
            '<HeartRateBpm><Value>${140 + i}</Value></HeartRateBpm>'
            '</Trackpoint>',
    ].join()}</Track></Lap></Activity></Activities></TrainingCenterDatabase>';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('strava_archive_'));
  tearDown(() => dir.deleteSync(recursive: true));

  File zip(List<List<String>> rows,
      {Map<String, List<int>> files = const {}, String prefix = ''}) {
    final archive = Archive();
    void add(String name, List<int> bytes) =>
        archive.addFile(ArchiveFile('$prefix$name', bytes.length, bytes));
    add('activities.csv', utf8.encode(_csv([_header, ...rows])));
    files.forEach(add);
    return File('${dir.path}/strava.zip')
      ..writeAsBytesSync(ZipEncoder().encode(archive));
  }

  test('a run keeps its moving time, climb, cadence, heart rate and text',
      () async {
    final r = await readWholeArchive(zip([
      _row(1,
          description: 'Easy, then strides',
          privateNote: 'left calf',
          file: 'activities/9.tcx.gz',
          media: 'media/a.jpg|media/b.mp4|media/c.png'),
    ], files: {
      'activities/9.tcx.gz': gzip.encode(utf8.encode(_tcx(lead: '    \n'))),
    }));
    final run = r.runs.single;
    expect(run.id, stableRunIdFromExternalId('strava:1'));
    expect(run.duration, const Duration(seconds: 1800),
        reason: 'the ten minutes stopped are not running time');
    expect(run.distanceMetres, 5000);
    expect(run.track.map((w) => w.bpm), [140, 141, 142]);
    final meta = run.metadata!;
    expect(meta['avg_bpm'], 149);
    expect(meta['max_bpm'], 172);
    expect(meta['elevation_m'], 42);
    expect(meta['cadence_spm'], 171);
    expect(meta['strava_id'], '1');
    expect(meta['notes'], 'Easy, then strides');
    expect(meta.values, isNot(contains(contains('left calf'))),
        reason: 'notes can be shared, and the private note was not');
    expect(r.photos, 2);
  });

  test('a file this app wrote keeps the id of the run it names for the upload',
      () async {
    const id = '0b6f2d3e-6c1a-4f7e-9a51-2f9b0d2c7e11';
    const mark = '<extensions><threkir:run '
        'xmlns:threkir="https://threkir.com/xmlschemas/run/1">$id'
        '</threkir:run></extensions>';
    final r = await readWholeArchive(zip([
      _row(1, file: 'activities/1.tcx'),
      _row(2, file: 'activities/2.gpx'),
      _row(3, file: 'activities/3.tcx'),
      _row(4, file: 'activities/4.fit'),
    ], files: {
      'activities/4.fit':
          File('../../fixtures/threkir_run.fit').readAsBytesSync(),
      'activities/1.tcx':
          utf8.encode(_tcx().replaceFirst('</Activity>', '$mark</Activity>')),
      'activities/2.gpx': utf8.encode('<gpx><trk>$mark<trkseg>'
          '<trkpt lat="1" lon="2"/><trkpt lat="1" lon="2.1"/>'
          '</trkseg></trk></gpx>'),
      'activities/3.tcx': utf8.encode(_tcx()),
    }));
    expect(r.runs.map((x) => x.metadata!['exported_run_id']),
        [id, id, 'strava:3', id],
        reason: 'the upload asks the account and Recently deleted about it');
  });

  test('a folder that was unzipped and zipped again reads the same', () async {
    final files = {'activities/9.tcx': utf8.encode(_tcx())};
    final rows = [_row(1, file: 'activities/9.tcx')];
    final nested =
        await readWholeArchive(zip(rows, files: files, prefix: 'export_12/'));
    expect(nested.failures.items, isEmpty);
    expect(nested.runs.single.track, hasLength(3));
  });

  test('activities.csv two folders down is not an export', () async {
    await expectLater(
      readWholeArchive(zip([_row(1)], prefix: 'a/b/')),
      throwsA(isA<ImportRefused>()
          .having((e) => e.kind, 'kind', ImportRefusalKind.notStravaExport)),
    );
  });

  test('one unreadable file fails alone and says which', () async {
    final r = await readWholeArchive(zip([
      _row(1, name: 'Gone', file: 'activities/1.fit.gz'),
      _row(2, name: 'Empty', file: 'activities/2.fit.gz'),
      _row(3, name: 'Broken', file: 'activities/3.fit.gz'),
      _row(4, name: 'Undated', date: 'yesterday'),
      _row(5, name: 'Good'),
    ], files: {
      'activities/2.fit.gz': const [],
      'activities/3.fit.gz': gzip.encode(utf8.encode('not a fit file at all')),
    }));
    expect(r.runs.map((x) => x.metadata!['title']), ['Empty', 'Good']);
    expect(r.failures.items.map((f) => f.name), ['Gone', 'Broken', 'Undated']);
    expect(r.failures.items.map((f) => f.reason).toSet(),
        {ImportFailureReason.unparseable});
    expect(r.unreadableMaps.items.map((f) => f.name), ['Empty'],
        reason: 'a member that will not unpack still leaves the csv row');
  });

  test('a run already here is counted without reading its file', () async {
    final rows = [
      _row(1, file: 'activities/missing.fit.gz'),
      _row(2, date: 'Apr 9, 2026, 7:30:00 AM', file: 'activities/gone.fit.gz'),
      _row(3, date: 'May 9, 2026, 7:30:00 AM'),
    ];
    final r = await readWholeArchive(zip(rows), knownIds: {
      'strava:1',
    }, efforts: [
      // The same run recorded in the app, two seconds later and 7 m shorter.
      (
        startedAt: DateTime.utc(2026, 4, 9, 7, 30, 2),
        distanceMetres: 4993,
        duration: const Duration(minutes: 30),
      ),
    ]);
    expect(r.alreadyHere, 2);
    expect(r.failures.items, isEmpty);
    expect(r.runs.single.externalId, 'strava:3');
  });

  test('one run uploaded to Strava by two devices is added once', () async {
    final r = await readWholeArchive(zip([
      _row(1, date: 'Apr 9, 2026, 7:30:00 AM'),
      _row(2, date: 'Apr 9, 2026, 7:30:40 AM', metres: '5050.0'),
      _row(3, date: 'Apr 9, 2026, 8:30:00 AM'),
    ]));
    expect(r.runs.map((x) => x.externalId), ['strava:1', 'strava:3']);
    expect(r.alreadyHere, 1);
  });

  test('a long archive comes in small batches, and can start part-way',
      () async {
    final file = zip([for (var i = 1; i <= 50; i++) _row(i)]);
    final all = await readWholeArchive(file);
    expect(all.runs, hasLength(50));
    expect(all.batches, 3, reason: 'twenty runs at most are held at once');

    final archive = await StravaArchive.open(file);
    expect(archive.rowCount, 50);
    final first = (await archive.next())!;
    await archive.close();
    final rest = await readWholeArchive(file, startRow: first.nextRow);
    expect([...first.runs, ...rest.runs].map((r) => r.id),
        all.runs.map((r) => r.id));
  });

  test('a file that is not a zip is refused', () async {
    final file = File('${dir.path}/photo.zip')..writeAsStringSync('hello');
    await expectLater(
        readWholeArchive(file), throwsA(isA<ImportRefused>()));
  });
}
