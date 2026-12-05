import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

void main() {
  Map<String, dynamic> row([Map<String, dynamic> segment = const {}]) => {
        'id': 'c-1',
        'park_id': 'p-1',
        'slug': 'beaver-lake-trail',
        'status': 'open',
        'laps': null,
        'course_shape': 'loop',
        'global_segments': {
          'id': 's-1',
          'name': 'Beaver Lake Trail',
          'distance_m': '3595',
          'surface': 'trail',
          'preview': null,
          ...segment,
        },
      };

  test('reads the segment surface the course filter narrows by', () {
    final c = ParkCourseSummary.fromRow(row())!;
    expect(c.surface, 'trail');
    expect(c.distanceM, 3595);
    expect(ParkCourseSummary.select, contains('surface'));
  });

  test('a missing or blank surface reads as none', () {
    expect(ParkCourseSummary.fromRow(row({'surface': null}))!.surface, isNull);
    expect(ParkCourseSummary.fromRow(row({'surface': '  '}))!.surface, isNull);
  });

  test('a row whose segment RLS hid is dropped', () {
    expect(ParkCourseSummary.fromRow({...row(), 'global_segments': null}),
        isNull);
  });
}
