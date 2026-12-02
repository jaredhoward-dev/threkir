import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

/// `GlobalSegmentSummary.fromRow` reads one row of Segments explore's walked
/// catalogue read (decisions § 2728). PostgREST may send a numeric column as
/// a string, and `preview` is kept as stored: the app parses it with
/// `parseCoursePreview`, which answers null for a missing or unreadable one,
/// so a bad preview must reach it rather than fail the whole catalogue here.
Map<String, dynamic> _row([Map<String, dynamic> overrides = const {}]) => {
  'id': 'seg-1',
  'name': 'Hill Loop',
  'surface': 'trail',
  'region': 'Virginia',
  'distance_m': 5000,
  'elevation_m': 120.5,
  'preview': {
    'line': [
      [-77.43, 37.54],
      [-77.42, 37.55],
    ],
    'box': [-77.43, 37.54, -77.42, 37.55],
  },
  ...overrides,
};

void main() {
  test('the select names every column fromRow reads, and never waypoints', () {
    final columns = GlobalSegmentSummary.select.split(', ');
    expect(
      columns,
      unorderedEquals([
        'id',
        'name',
        'surface',
        'region',
        'distance_m',
        'elevation_m',
        'preview',
      ]),
    );
    expect(columns, isNot(contains('waypoints')));
  });

  test('ints and doubles arrive as doubles', () {
    final s = GlobalSegmentSummary.fromRow(_row());
    expect(s.id, 'seg-1');
    expect(s.name, 'Hill Loop');
    expect(s.surface, 'trail');
    expect(s.region, 'Virginia');
    expect(s.distanceM, 5000.0);
    expect(s.elevationM, 120.5);

    final d = GlobalSegmentSummary.fromRow(
      _row({'distance_m': 4999.75, 'elevation_m': 0}),
    );
    expect(d.distanceM, 4999.75);
    expect(d.elevationM, 0.0);
  });

  test('numerics sent as strings are parsed', () {
    final s = GlobalSegmentSummary.fromRow(
      _row({'distance_m': '5012.4', 'elevation_m': '88'}),
    );
    expect(s.distanceM, 5012.4);
    expect(s.elevationM, 88.0);
  });

  test('an unreadable numeric string is no number, not a crash', () {
    final s = GlobalSegmentSummary.fromRow(
      _row({'distance_m': 'n/a', 'elevation_m': 'high'}),
    );
    expect(s.distanceM.isNaN, isTrue);
    expect(s.elevationM, isNull);
  });

  test('a null elevation and region stay null', () {
    final s = GlobalSegmentSummary.fromRow(
      _row({'elevation_m': null, 'region': null}),
    );
    expect(s.elevationM, isNull);
    expect(s.region, isNull);
    expect(s.distanceM, 5000.0);
  });

  test('a null preview reads as no preview', () {
    final s = GlobalSegmentSummary.fromRow(_row({'preview': null}));
    expect(s.preview, isNull);
  });

  test(
    'a malformed preview is kept as stored for parseCoursePreview to refuse',
    () {
      for (final bad in <Object>[
        'not json',
        42,
        <Object?>[],
        {'line': 'nope'},
        {
          'line': [
            ['x', 'y'],
          ],
        },
      ]) {
        final s = GlobalSegmentSummary.fromRow(_row({'preview': bad}));
        expect(s.preview, same(bad), reason: '$bad');
        expect(s.id, 'seg-1');
      }
    },
  );
}
