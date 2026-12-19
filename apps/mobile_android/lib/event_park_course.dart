/// The park course an event says it runs (issue #1627), as the event reads
/// embed it. Mirrors web `social/event_park_course.ts` (`parseEventParkCourse`,
/// `eventCourseClosure`, `eventCourseDistanceM`).
class EventParkCourse {
  final String id;
  final String slug;
  final String name;
  final String status;

  /// A park-local calendar day, kept as its parts so no zone shift moves it.
  final DateTime? seasonReopensOn;
  final double? distanceM;
  final String parkName;
  final String parkSlug;
  final String regionCode;

  const EventParkCourse({
    required this.id,
    required this.slug,
    required this.name,
    required this.status,
    required this.seasonReopensOn,
    required this.distanceM,
    required this.parkName,
    required this.parkSlug,
    required this.regionCode,
  });
}

/// The embed every event read asks for; [parseEventParkCourse] reads its
/// result. The same string as web's `EVENT_PARK_COURSE_EMBED`.
const String eventParkCourseEmbed =
    'park_course:park_courses(id, slug, status, season_reopens_on, global_segments(name, distance_m), parks(name, slug, region_code))';

Map<String, dynamic>? _one(Object? value) {
  final v = value is List ? (value.isEmpty ? null : value.first) : value;
  return v is Map ? v.cast<String, dynamic>() : null;
}

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;

DateTime? _calendarDay(Object? value) {
  final s = _text(value);
  if (s == null) return null;
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(s);
  if (m == null) return null;
  final y = int.parse(m.group(1)!);
  final mo = int.parse(m.group(2)!);
  final d = int.parse(m.group(3)!);
  final day = DateTime(y, mo, d);
  if (day.year != y || day.month != mo || day.day != d) return null;
  return day;
}

/// Null for an event naming no course, and for one whose course, segment or
/// park the reader's row security hides: half a link is no link.
EventParkCourse? parseEventParkCourse(Object? raw) {
  final course = _one(raw);
  if (course == null) return null;
  final segment = _one(course['global_segments']);
  final park = _one(course['parks']);
  final id = _text(course['id']);
  final slug = _text(course['slug']);
  final name = _text(segment?['name']);
  final parkName = _text(park?['name']);
  final parkSlug = _text(park?['slug']);
  final regionCode = _text(park?['region_code']);
  if (id == null ||
      slug == null ||
      name == null ||
      parkName == null ||
      parkSlug == null ||
      regionCode == null) {
    return null;
  }
  final rawDistance = segment?['distance_m'];
  final distance = rawDistance is num
      ? rawDistance.toDouble()
      : (rawDistance is String ? double.tryParse(rawDistance) : null);
  return EventParkCourse(
    id: id,
    slug: slug,
    name: name,
    status: _text(course['status']) ?? 'open',
    seasonReopensOn: _calendarDay(course['season_reopens_on']),
    distanceM: distance != null && distance.isFinite && distance > 0
        ? distance
        : null,
    parkName: parkName,
    parkSlug: parkSlug,
    regionCode: regionCode,
  );
}

sealed class EventCourseClosure {
  const EventCourseClosure();
}

class EventCourseClosed extends EventCourseClosure {
  const EventCourseClosed();
}

class EventCourseSeasonal extends EventCourseClosure {
  /// Null when the course gives no usable reopening day.
  final DateTime? reopens;
  const EventCourseSeasonal(this.reopens);
}

/// What the event says about its course's status: nothing while it is open,
/// the closure otherwise.
EventCourseClosure? eventCourseClosure(EventParkCourse course) {
  if (course.status == 'closed') return const EventCourseClosed();
  if (course.status != 'seasonal') return null;
  return EventCourseSeasonal(course.seasonReopensOn);
}

/// The course's length, shown only when the event gives no distance of its
/// own: [derived] is `event_distance_m` or the course's own length, either of
/// which answers the event's own distance when it has one.
double? eventCourseDistanceM(double? ownDistanceM, Object? derived) {
  if (ownDistanceM != null) return null;
  final metres = derived is num
      ? derived.toDouble()
      : (derived is String ? double.tryParse(derived) : null);
  return metres != null && metres.isFinite && metres > 0 ? metres : null;
}
