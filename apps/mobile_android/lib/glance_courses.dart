import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';

import 'l10n/gen/app_localizations.dart';
import 'live_course_timing.dart' show courseSearchBox;
import 'preferences.dart';
import 'run_stats.dart' show haversineMetres;
import 'screen_names.dart';
import 'screens/explore_screen.dart' show ExploreScreen;
import 'screens/park_courses_screen.dart'
    show ParkCourseScreen, loadParkCourseIntoRecorder;
import 'widgets/single_flight.dart';
import 'widgets/top_banner.dart';

/// How far from the runner the Look around map looks for course starts
/// (issue #1630): a course they could jog to and run now, wider than live
/// timing's 400 m start box.
const double kGlanceCourseRadiusM = 3000;

/// How far the runner moves before the Look around map reads again.
const double kGlanceCourseRereadM = 1000;

/// A park course whose start is near the runner, as the Look around map
/// draws and lists it.
class GlanceCourse {
  const GlanceCourse({
    required this.listing,
    required this.lat,
    required this.lng,
    required this.distanceM,
  });

  final ParkCourseListing listing;

  /// The start line's centre.
  final double lat;
  final double lng;

  /// From the runner to the start line.
  final double distanceM;

  String get id => listing.course.id;
  String get name => listing.segment.name;
}

/// The courses in [listings] with a start line within [radiusM] of ([lat],
/// [lng]), nearest first: closed courses and ones with no start line are
/// left out, as live timing leaves them.
List<GlanceCourse> glanceCoursesNear(
  List<ParkCourseListing> listings,
  double lat,
  double lng, {
  double radiusM = kGlanceCourseRadiusM,
}) {
  final out = <GlanceCourse>[];
  final seen = <String>{};
  for (final l in listings) {
    if (l.course.status == 'closed' || !seen.add(l.course.id)) continue;
    final sLat = l.segment.startGateLat;
    final sLng = l.segment.startGateLng;
    if (sLat == null || sLng == null || !sLat.isFinite || !sLng.isFinite) {
      continue;
    }
    final d = haversineMetres(lat, lng, sLat, sLng);
    if (d > radiusM) continue;
    out.add(GlanceCourse(listing: l, lat: sLat, lng: sLng, distanceM: d));
  }
  out.sort((a, b) {
    final byDistance = a.distanceM.compareTo(b.distanceM);
    return byDistance != 0 ? byDistance : a.name.compareTo(b.name);
  });
  return out;
}

/// What the Look around map needs to show nearby courses and act on them.
/// Null on the map leaves it as it was before courses (no sheet, no menu).
class GlanceCourseSource {
  const GlanceCourseSource({
    required this.preferences,
    required this.near,
    required this.run,
    required this.openExplore,
    this.bests,
    this.openCourse,
  });

  /// Reads and acts through the backend: the nearby-course read live timing
  /// uses over a [kGlanceCourseRadiusM] box, the runner's own times, the
  /// course page's Run this course and Explore.
  factory GlanceCourseSource.api(ApiClient api, Preferences preferences) {
    final opening = SingleFlight();
    return GlanceCourseSource(
      preferences: preferences,
      near: (lat, lng) {
        final box = courseSearchBox(lat, lng, radiusM: kGlanceCourseRadiusM);
        return api.fetchParkCoursesStartingIn(
          minLat: box.minLat,
          minLng: box.minLng,
          maxLat: box.maxLat,
          maxLng: box.maxLng,
        );
      },
      bests: api.fetchMyGlobalSegmentBests,
      run: (context, course) async {
        final routeId = course.course.routeId;
        if (routeId == null) return;
        await loadParkCourseIntoRecorder(
          context,
          api: api,
          course: course,
          routeId: routeId,
          busy: (_) {},
        );
      },
      openCourse: (context, course) => opening.openOnce(() async {
        final l10n = AppLocalizations.of(context);
        final navigator = Navigator.of(context);
        ({ParkListing park, ParkCourseListing course})? found;
        try {
          found = await api.fetchParkCourseById(course.course.id);
        } catch (e) {
          debugPrint('look around: park course resolve failed: $e');
        }
        if (!context.mounted) return;
        final hit = found;
        if (hit == null) {
          showTopBanner(context, l10n.runDetailParkCourseOpenFailed);
          return;
        }
        await navigator.push(
          MaterialPageRoute<void>(
            settings: ScreenName.parkCourse.settings,
            builder: (_) => ParkCourseScreen(
              api: api,
              listing: hit.park,
              course: hit.course,
            ),
          ),
        );
      }),
      openExplore: (context) => Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: ScreenName.explore.settings,
          builder: (_) =>
              ExploreScreen(apiClient: api, preferences: preferences),
        ),
      ),
    );
  }

  /// The device's preferences: the distance unit and whether the course
  /// markers show ([Preferences.glanceCourseMarkers]).
  final Preferences preferences;

  /// The courses whose start lies near ([lat], [lng]); throws on a failed
  /// read.
  final Future<List<ParkCourseListing>> Function(double lat, double lng) near;

  /// The runner's fastest standing time per segment id; throws on a failed
  /// read. Null shows no times.
  final Future<Map<String, double>> Function(List<String> segmentIds)? bests;

  /// Run this course: loads it into the recorder and returns to the Run
  /// page, or says why not.
  final Future<void> Function(BuildContext context, ParkCourseListing course)
  run;

  /// Course details; null shows no button.
  final Future<void> Function(BuildContext context, ParkCourseListing course)?
  openCourse;

  final void Function(BuildContext context) openExplore;
}
