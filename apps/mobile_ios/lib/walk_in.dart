// The walk from where a runner arrives to a park course's start line, read
// from `park_courses.walk_in` (issue #1584). Pure.
//
// Parity pair with apps/web/src/lib/parks/walk_in.ts.

import 'dart:math' as math;

import 'course_jump.dart' show JumpBounds;

class CourseWalkIn {
  const CourseWalkIn({
    required this.line,
    required this.distanceM,
    required this.carPark,
    required this.arriveAt,
  });

  /// From where the runner arrives to the start line.
  final List<({double lat, double lng})> line;
  final double distanceM;

  /// The public car park the walk begins at, when one is known.
  final ({double lat, double lng})? carPark;

  /// Where directions should end: the car park, else where the trail begins.
  final ({double lat, double lng}) arriveAt;
}

bool _isNumber(Object? v) => v is num && v.isFinite;
bool _inRange(Object? lat, Object? lng) =>
    lat is num &&
    lng is num &&
    lat.isFinite &&
    lng.isFinite &&
    lat.abs() <= 90 &&
    lng.abs() <= 180;

/// The stored walk, or null when the course has none or the value is not one:
/// a page that cannot read the walk shows the course as it did before. The
/// stored line is `[lng, lat]` pairs.
CourseWalkIn? parseWalkIn(Object? raw) {
  if (raw is! Map) return null;
  final line = raw['line'];
  final distanceM = raw['distance_m'];
  final lot = raw['car_park'];
  if (line is! List || line.length < 2) return null;
  if (!line.every((p) => p is List && p.length == 2 && _inRange(p[1], p[0]))) {
    return null;
  }
  if (!_isNumber(distanceM) || (distanceM as num) <= 0) return null;
  final points = [
    for (final p in line)
      (
        lat: ((p as List)[1] as num).toDouble(),
        lng: (p[0] as num).toDouble(),
      ),
  ];
  ({double lat, double lng})? carPark;
  if (lot != null) {
    if (lot is! Map) return null;
    final lat = lot['lat'];
    final lng = lot['lng'];
    if (!_inRange(lat, lng)) return null;
    carPark = (lat: (lat as num).toDouble(), lng: (lng as num).toDouble());
  }
  return CourseWalkIn(
    line: points,
    distanceM: distanceM.toDouble(),
    carPark: carPark,
    arriveAt: carPark ?? points.first,
  );
}

enum DirectionsEnd { start, carPark, trail }

/// Where directions to a course end and which label says so, for every button
/// that offers them: the start line for a course with no walk, else where the
/// walk begins. [start] is the caller's to withhold (a closed course).
({({double lat, double lng}) to, DirectionsEnd end}) courseDirections(
  ({double lat, double lng}) start,
  CourseWalkIn? walkIn,
) {
  if (walkIn == null) return (to: start, end: DirectionsEnd.start);
  return (
    to: walkIn.arriveAt,
    end: walkIn.carPark != null ? DirectionsEnd.carPark : DirectionsEnd.trail,
  );
}

/// [bounds] grown to hold the walk, so a whole-course view shows the way in
/// too.
JumpBounds boundsWithWalk(
  JumpBounds bounds,
  List<({double lat, double lng})> line,
) =>
    line.fold(
      bounds,
      (b, p) => JumpBounds(
        south: math.min(b.south, p.lat),
        west: math.min(b.west, p.lng),
        north: math.max(b.north, p.lat),
        east: math.max(b.east, p.lng),
      ),
    );
