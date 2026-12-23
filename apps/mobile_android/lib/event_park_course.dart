/// The park course an event says it runs (issue #1627), and the course times
/// set at one occurrence of it. Dart twin of web's
/// `apps/web/src/lib/social/event_park_course.ts`; keep the two in lockstep.
///
/// Web carries instants as ISO strings and compares them through
/// `Date.parse`; here they are `DateTime`s, so a time whose start does not
/// parse is dropped with the other malformed rows. Web's
/// `eventParkCourseHref` has no twin: the phone opens the course screen by
/// the course's id. `eventCourseClosure` returns the reopening day as a
/// calendar day, which the screen formats.

import 'recurrence.dart';

class EventParkCourse {
  final String id;
  final String slug;
  final String name;
  final String status;

  /// A park-local calendar day, as the column spells it (`YYYY-MM-DD`).
  final String? seasonReopensOn;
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
/// result.
const String eventParkCourseEmbed =
    'park_course:park_courses(id, slug, status, season_reopens_on, '
    'global_segments(name, distance_m), parks(name, slug, region_code))';

Map<String, dynamic>? _one(Object? value) {
  final v = value is List ? (value.isEmpty ? null : value.first) : value;
  return v is Map ? v.cast<String, dynamic>() : null;
}

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;

double? _number(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value.trim());
  return null;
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
  final distance = _number(segment?['distance_m']);
  return EventParkCourse(
    id: id,
    slug: slug,
    name: name,
    status: _text(course['status']) ?? 'open',
    seasonReopensOn: _text(course['season_reopens_on']),
    distanceM:
        distance != null && distance.isFinite && distance > 0 ? distance : null,
    parkName: parkName,
    parkSlug: parkSlug,
    regionCode: regionCode,
  );
}

enum EventCourseClosureKind { closed, seasonal }

class EventCourseClosure {
  final EventCourseClosureKind kind;

  /// The reopening day of a seasonal closure, at local midnight so no zone
  /// shift moves it; null when the course gives none that reads.
  final DateTime? reopens;

  const EventCourseClosure(this.kind, [this.reopens]);
}

final _isoDay = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

DateTime? _calendarDay(String? value) {
  final m = value == null ? null : _isoDay.firstMatch(value);
  if (m == null) return null;
  final y = int.parse(m[1]!);
  final mo = int.parse(m[2]!);
  final d = int.parse(m[3]!);
  final day = DateTime(y, mo, d);
  return day.year == y && day.month == mo && day.day == d ? day : null;
}

/// What the event says about its course's status: nothing while it is open,
/// the closure otherwise.
EventCourseClosure? eventCourseClosure({
  required String status,
  required String? seasonReopensOn,
}) {
  if (status == 'closed') {
    return const EventCourseClosure(EventCourseClosureKind.closed);
  }
  if (status != 'seasonal') return null;
  return EventCourseClosure(
      EventCourseClosureKind.seasonal, _calendarDay(seasonReopensOn));
}

/// The course's length, shown only when the event gives no distance of its
/// own: [derived] is `event_distance_m`, which answers the event's own
/// distance when it has one.
double? eventCourseDistanceM(double? ownDistanceM, Object? derived) {
  if (ownDistanceM != null) return null;
  final metres = _number(derived);
  return metres != null && metres.isFinite && metres > 0 ? metres : null;
}

class EventCourseTime {
  final String effortId;
  final String runId;
  final String userId;
  final DateTime startedAt;
  final double seconds;

  const EventCourseTime({
    required this.effortId,
    required this.runId,
    required this.userId,
    required this.startedAt,
    required this.seconds,
  });
}

/// `event_course_times` rows as the list shows them: fastest first, the
/// earlier start first on a tie, one line per runner, malformed rows dropped.
List<EventCourseTime> eventCourseTimesFromRows(Iterable<Object?>? rows) {
  final out = <EventCourseTime>[];
  for (final raw in rows ?? const <Object?>[]) {
    final row = _one(raw);
    if (row == null) continue;
    final effortId = _text(row['effort_id']);
    final runId = _text(row['run_id']);
    final userId = _text(row['user_id']);
    final started = _text(row['started_at']);
    final startedAt = started == null ? null : DateTime.tryParse(started);
    final seconds = _number(row['time_seconds']);
    if (effortId == null ||
        runId == null ||
        userId == null ||
        startedAt == null) {
      continue;
    }
    if (seconds == null || !seconds.isFinite || seconds <= 0) continue;
    out.add(EventCourseTime(
      effortId: effortId,
      runId: runId,
      userId: userId,
      startedAt: startedAt,
      seconds: seconds,
    ));
  }
  final indexed = [for (var i = 0; i < out.length; i++) (i, out[i])];
  indexed.sort((a, b) {
    final bySeconds = a.$2.seconds.compareTo(b.$2.seconds);
    if (bySeconds != 0) return bySeconds;
    final byStart = a.$2.startedAt.compareTo(b.$2.startedAt);
    return byStart != 0 ? byStart : a.$1.compareTo(b.$1);
  });
  final seen = <String>{};
  return [
    for (final (_, t) in indexed)
      if (seen.add(t.userId)) t,
  ];
}

/// How long after an occurrence starts a page with no occurrence picker
/// keeps showing its course times.
const Duration courseTimesRecent = Duration(hours: 24);

/// The occurrence whose course times a page with no occurrence picker shows:
/// the one that started in the last day, so the times from this morning's run
/// are not replaced by next week's empty list the moment it starts; else the
/// next one ([nextInstanceStart], null when none is left); else, for a run
/// that has ended, its last.
DateTime courseTimesOccurrence(
  EventRecurrence event,
  DateTime? nextInstanceStart,
  DateTime now,
) {
  final recent = expandInstances(event, now.subtract(courseTimesRecent), now);
  if (recent.isNotEmpty) return recent.last;
  if (nextInstanceStart != null) return nextInstanceStart;
  final past = expandInstances(event, event.startsAt, now, max: 5000);
  return past.isNotEmpty ? past.last : event.startsAt;
}

/// The occurrence whose course times a page with an occurrence picker shows.
/// The picker offers only occurrences still ahead, so until the reader picks
/// one that is not the next, the page falls back to [courseTimesOccurrence].
DateTime courseTimesPickedOccurrence(
  EventRecurrence event,
  DateTime? nextInstanceStart,
  DateTime? picked,
  DateTime now,
) {
  final isNext = picked != null &&
      nextInstanceStart != null &&
      picked.isAtSameMomentAs(nextInstanceStart);
  return picked == null || isNext
      ? courseTimesOccurrence(event, nextInstanceStart, now)
      : picked;
}
