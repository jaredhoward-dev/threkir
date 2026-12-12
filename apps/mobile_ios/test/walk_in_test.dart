import 'package:flutter_test/flutter_test.dart';

import '../lib/course_jump.dart' show JumpBounds;
import '../lib/walk_in.dart';

/// The Dart twin of web's `parks/walk_in.test.ts`: the same cases, in order.
const _line = [
  [-77.2844, 37.5892],
  [-77.285, 37.5893],
  [-77.2856, 37.5892],
];

Map<String, Object?> _stored([Map<String, Object?> over = const {}]) => {
      'line': _line,
      'distance_m': 270,
      'car_park': {'lat': 37.5895, 'lng': -77.2841},
      ...over,
    };

void main() {
  test(
      'parseWalkIn reads the line, the distance and the car park, and sends directions to the car park',
      () {
    final walk = parseWalkIn(_stored())!;
    expect(walk.line, [
      (lat: 37.5892, lng: -77.2844),
      (lat: 37.5893, lng: -77.285),
      (lat: 37.5892, lng: -77.2856),
    ]);
    expect(walk.distanceM, 270);
    expect(walk.carPark, (lat: 37.5895, lng: -77.2841));
    expect(walk.arriveAt, (lat: 37.5895, lng: -77.2841));
  });

  test(
      'parseWalkIn sends directions to where the walk begins when no car park is known',
      () {
    final absent = _stored()..remove('car_park');
    for (final raw in [_stored({'car_park': null}), absent]) {
      final walk = parseWalkIn(raw);
      expect(walk?.carPark, isNull);
      expect(walk?.arriveAt, (lat: 37.5892, lng: -77.2844));
    }
  });

  test('parseWalkIn is null for a course without a walk', () {
    expect(parseWalkIn(null), isNull);
  });

  test(
      'parseWalkIn is null for anything that is not a walk, so the page shows the course as before',
      () {
    final bad = <Object?>[
      '270 m',
      [_stored()],
      _stored({
        'line': [_line[0]],
      }),
      _stored({
        'line': [
          [-77.2844, 91],
          _line[1],
        ],
      }),
      _stored({
        'line': [
          [-77.2844, 37.5892, 12],
          _line[1],
        ],
      }),
      _stored({'line': 'x'}),
      _stored({'distance_m': 0}),
      _stored({'distance_m': '270'}),
      _stored({
        'car_park': {'lat': 37.5895},
      }),
      _stored({
        'car_park': {'lat': 37.5895, 'lng': 181},
      }),
      _stored({'car_park': 'lot'}),
    ];
    for (final raw in bad) {
      expect(parseWalkIn(raw), isNull, reason: '$raw');
    }
  });

  test(
      'courseDirections ends at the car park, else where the trail begins, else the start, and names which',
      () {
    const start = (lat: 37.5892, lng: -77.2856);
    expect(courseDirections(start, null), (to: start, end: DirectionsEnd.start));
    expect(
      courseDirections(start, parseWalkIn(_stored())),
      (to: (lat: 37.5895, lng: -77.2841), end: DirectionsEnd.carPark),
    );
    expect(
      courseDirections(start, parseWalkIn(_stored({'car_park': null}))),
      (to: (lat: 37.5892, lng: -77.2844), end: DirectionsEnd.trail),
    );
  });

  test(
      'boundsWithWalk grows the course bounds to hold a walk that leaves them, and leaves them alone otherwise',
      () {
    const course =
        JumpBounds(south: 37.59, west: -77.3, north: 37.6, east: -77.2857);
    final grown = boundsWithWalk(course, parseWalkIn(_stored())!.line);
    expect(
      (grown.south, grown.west, grown.north, grown.east),
      (37.5892, -77.3, 37.6, -77.2844),
    );
    final same = boundsWithWalk(course, const [
      (lat: 37.595, lng: -77.29),
      (lat: 37.596, lng: -77.291),
    ]);
    expect(
      (same.south, same.west, same.north, same.east),
      (course.south, course.west, course.north, course.east),
    );
  });
}
