/// The park courses starting near a point: the one read the idle Run page's
/// course chip (#1661) and the Look around map (#1630) ask, and what the Run
/// page makes of the answer before Start.
library;

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';

import 'gate_crossing.dart' show Gate, gateUsable;
import 'live_course_timing.dart'
    show
        CourseInStartBox,
        courseApproach,
        courseSearchBox,
        kLiveCourseDetectRadiusM,
        liveCourseGeometry;
import 'park_courses.dart' show courseOffersWayfinding;
import 'run_stats.dart' show haversineMetres;

/// A course is offered before Start when the runner stands in its start box
/// or within this of its start line: close enough that it is the course they
/// came for, and not every course in the park.
const double kPreRunCourseRadiusM = 100;

/// The idle Run page reads again once the runner has moved this far from
/// where it last read. The read covers [kLiveCourseDetectRadiusM], so every
/// start within [kPreRunCourseRadiusM] of anywhere inside this is already
/// held.
const double kPreRunCourseRereadM = 200;

/// A failed read is tried again after this long, for a runner standing still.
const Duration kPreRunCourseRetry = Duration(seconds: 30);

/// Reads the courses whose start lies near ([lat], [lng]); throws on a
/// failed read.
typedef NearbyCourseRead = Future<List<ParkCourseListing>> Function(
    double lat, double lng);

/// The nearby-course read: the courses starting inside [courseSearchBox]
/// around the point. Only that box leaves the phone.
Future<List<ParkCourseListing>> readNearbyCourses(
  ApiClient api,
  double lat,
  double lng, {
  double radiusM = kLiveCourseDetectRadiusM,
}) {
  final box = courseSearchBox(lat, lng, radiusM: radiusM);
  return api.fetchParkCoursesStartingIn(
    minLat: box.minLat,
    minLng: box.minLng,
    maxLat: box.maxLat,
    maxLng: box.maxLng,
  );
}

/// A course the runner could choose from where they stand: its listing and
/// the two boxes it is timed between.
class NearbyCourseStart {
  const NearbyCourseStart({
    required this.listing,
    required this.start,
    required this.finish,
  });

  final ParkCourseListing listing;
  final Gate start;
  final Gate finish;

  String get id => listing.course.id;

  /// The course's short name where the catalogue has one.
  String get name => listing.course.shortName ?? listing.segment.name;
  int? get laps => listing.course.laps;
  double get distanceM => listing.segment.distanceM;
}

/// The courses in [listings] the Run page can attach: open, with a route to
/// follow and the pair of boxes live timing needs. Parsed once per read, so
/// a fix only measures distances.
List<NearbyCourseStart> nearbyCourseStarts(List<ParkCourseListing> listings) {
  final out = <NearbyCourseStart>[];
  final seen = <String>{};
  for (final listing in listings) {
    final course = listing.course;
    if (!courseOffersWayfinding(course.status) || course.routeId == null) {
      continue;
    }
    final geometry = liveCourseGeometry(listing);
    final start = geometry?.startGate;
    final finish = geometry?.endGate;
    if (start == null ||
        finish == null ||
        !gateUsable(start) ||
        !gateUsable(finish)) {
      continue;
    }
    if (!seen.add(course.id)) continue;
    out.add(NearbyCourseStart(listing: listing, start: start, finish: finish));
  }
  return out;
}

/// The courses of [starts] the runner at ([lat], [lng]) stands at the start
/// of, nearest first: in the start box, or within [radiusM] of the start
/// line. The distance is to the start line's centre, as the approach chip
/// measures it once the course is chosen.
List<({NearbyCourseStart course, double distanceM})> coursesStartingAt(
  List<NearbyCourseStart> starts,
  double lat,
  double lng, {
  double radiusM = kPreRunCourseRadiusM,
}) {
  final out = <({NearbyCourseStart course, double distanceM})>[];
  for (final c in starts) {
    final d = haversineMetres(lat, lng, c.start.lat, c.start.lng);
    final inBox =
        courseApproach(c.start, c.finish, lat, lng) is CourseInStartBox;
    if (!inBox && d > radiusM) continue;
    out.add((course: c, distanceM: d));
  }
  out.sort((a, b) {
    final byDistance = a.distanceM.compareTo(b.distanceM);
    return byDistance != 0
        ? byDistance
        : a.course.name.compareTo(b.course.name);
  });
  return out;
}

/// The course of a group run the runner is going to (#1627), offered on the
/// idle Run page wherever they stand.
class GroupRunCourse {
  const GroupRunCourse({
    required this.listing,
    required this.eventTitle,
    required this.startsAt,
  });

  final ParkCourseListing listing;
  final String eventTitle;
  final DateTime startsAt;
}

/// Reads the group run course to offer now, null when there is none; throws
/// on a failed read.
typedef GroupRunCourseRead = Future<GroupRunCourse?> Function();

/// A course the idle Run page offers: one starting where the runner stands
/// ([distanceM] to its start line), or the course of [groupRun], the group
/// run they are going to.
typedef PreRunCourseOffer = ({
  NearbyCourseStart course,
  double? distanceM,
  String? groupRun,
});

/// The offers the chip and its picker share: the group run's course first,
/// then the courses starting here, a course never twice.
List<PreRunCourseOffer> preRunCourseOffers({
  required NearbyCourseStart? groupRunCourse,
  required String? groupRun,
  required List<({NearbyCourseStart course, double distanceM})> nearby,
}) =>
    [
      if (groupRunCourse != null && groupRun != null)
        (course: groupRunCourse, distanceM: null, groupRun: groupRun),
      for (final n in nearby)
        if (n.course.id != groupRunCourse?.id || groupRun == null)
          (course: n.course, distanceM: n.distanceM, groupRun: null),
    ];
