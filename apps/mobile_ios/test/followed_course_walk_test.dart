import 'package:core_models/core_models.dart' show ParkCourseRow;
import 'package:flutter_test/flutter_test.dart';

import '../lib/live_course_timing.dart';

ParkCourseRow _course({String status = 'open', Object? walkIn}) =>
    ParkCourseRow(
      id: 'c1',
      parkId: 'p1',
      globalSegmentId: 's1',
      routeId: 'r1',
      slug: 'lake-loop',
      courseShape: 'loop',
      status: status,
      geometrySource: 'osm',
      checkpoints: const [],
      createdAt: DateTime.utc(2026, 1, 1),
      seasonalClosures: const [],
      seasonOpenEnded: false,
      trailNames: const [],
      walkIn: walkIn,
    );

const _stored = {
  'line': [
    [-78.403, 37.4],
    [-78.4, 37.4],
  ],
  'distance_m': 270,
  'car_park': null,
};

void main() {
  test('the stored walk, as lat and lng from where the runner arrives', () {
    expect(followedCourseWalk(_course(walkIn: _stored)), [
      (lat: 37.4, lng: -78.403),
      (lat: 37.4, lng: -78.4),
    ]);
  });

  test('a seasonal course keeps its walk', () {
    expect(followedCourseWalk(_course(status: 'seasonal', walkIn: _stored)),
        hasLength(2));
  });

  test('a closed course invites nobody to its start', () {
    expect(followedCourseWalk(_course(status: 'closed', walkIn: _stored)),
        isNull);
  });

  test('no walk, or one that cannot be read, is none', () {
    expect(followedCourseWalk(_course()), isNull);
    expect(followedCourseWalk(_course(walkIn: 'north of the lake')), isNull);
    expect(
        followedCourseWalk(_course(walkIn: {
          'line': [
            [-78.4, 37.4],
          ],
          'distance_m': 270,
        })),
        isNull);
  });
}
