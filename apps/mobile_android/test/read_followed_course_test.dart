import 'package:core_models/core_models.dart'
    show GlobalSegmentRow, ParkCourseListing, ParkCourseRow;
import 'package:flutter_test/flutter_test.dart';

import '../lib/live_course_timing.dart';
import '../lib/screens/run_screen.dart';
import '../lib/walk_in.dart' show DirectionsEnd;

const _stored = {
  'line': [
    [-77.503, 37.4995],
    [-77.5, 37.5],
  ],
  'distance_m': 270,
  'car_park': null,
};

/// A map whose every read throws, standing in for a stored walk the client
/// cannot read without failing.
class _ThrowingMap implements Map<String, Object?> {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('unreadable walk');
}

ParkCourseListing _listing({Object? walkIn}) => ParkCourseListing(
      course: ParkCourseRow(
        id: 'c1',
        parkId: 'p1',
        globalSegmentId: 's1',
        routeId: 'r1',
        slug: 'loop',
        courseShape: 'loop',
        status: 'open',
        geometrySource: 'osm',
        checkpoints: const [],
        createdAt: DateTime.utc(2026, 11, 20),
        seasonalClosures: const [],
        seasonOpenEnded: false,
        trailNames: const [],
        walkIn: walkIn,
      ),
      segment: GlobalSegmentRow.fromJson({
        'id': 's1',
        'name': 'Loop',
        'waypoints': [
          {'lat': 37.5, 'lng': -77.5},
          {'lat': 37.504, 'lng': -77.5},
        ],
        'distance_m': 444,
        'surface': 'trail',
        'is_active': true,
        'created_at': '2026-11-20T00:00:00Z',
        'start_gate_lat': 37.5,
        'start_gate_lng': -77.5,
        'start_gate_bearing_deg': 0,
        'start_gate_half_width_m': 15,
        'end_gate_lat': 37.504,
        'end_gate_lng': -77.5,
        'end_gate_bearing_deg': 0,
        'end_gate_half_width_m': 15,
      }),
    );

Future<FollowedCourse?> _read(ParkCourseListing? listing) =>
    readFollowedCourse('r1', fetchListing: (routeId) async {
      expect(routeId, 'r1');
      return listing;
    });

void main() {
  test('a course with a stored walk carries the walk to the map', () async {
    final course = (await _read(_listing(walkIn: _stored)))!;
    expect(course.courseId, 'c1');
    expect(course.geometry.distanceM, 444);
    expect(course.walkIn, [
      (lat: 37.4995, lng: -77.503),
      (lat: 37.5, lng: -77.5),
    ]);
    expect(course.directions?.end, DirectionsEnd.trail);
    expect(course.directions?.to, (lat: 37.4995, lng: -77.503));
  });

  test('a course without a walk is still followed, with none drawn',
      () async {
    final course = (await _read(_listing()))!;
    expect(course.courseId, 'c1');
    expect(course.walkIn, isNull);
    expect(course.directions?.end, DirectionsEnd.start);
  });

  test('a walk that throws as it is read costs the walk, not the course',
      () async {
    final course = (await _read(_listing(walkIn: _ThrowingMap())))!;
    expect(course.courseId, 'c1');
    expect(course.geometry.startGate, isNotNull);
    expect(course.walkIn, isNull);
    expect(course.directions, isNull);
  });

  test('a route that is no course\'s reads as none', () async {
    expect(await _read(null), isNull);
  });

  test('a failed course read throws for the caller to catch', () {
    expect(
      readFollowedCourse('r1',
          fetchListing: (_) async => throw StateError('offline')),
      throwsStateError,
    );
  });

  test('nothing to read with reads as none', () async {
    expect(await readFollowedCourse('r1'), isNull);
  });

  test('an injected lookup answers without the client', () async {
    final injected = (await _read(_listing(walkIn: _stored)))!;
    var fetched = false;
    final course = await readFollowedCourse('r1',
        lookup: (_) async => injected,
        fetchListing: (_) async {
          fetched = true;
          return null;
        });
    expect(course, same(injected));
    expect(fetched, isFalse);
  });
}
