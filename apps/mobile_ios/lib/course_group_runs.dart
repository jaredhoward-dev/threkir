// Upcoming group runs that name a park course (issue #1627), for the course
// screen and the park screen. A group run is a club event or a runner's posted
// run whose `events.park_course_id` is the course. The read is a plain select
// under the reader's own row security; a series is listed once, as its next
// occurrence not called off (`nextLiveInstance`, the `event_occurrence`
// pair). Mirrors web `parks/course_group_runs.ts`.

import 'package:core_models/core_models.dart' show parseIsoStrictValue;

import 'event_occurrence.dart' show nextLiveInstance;
import 'group_run.dart' show eventPath;
import 'recurrence.dart';

/// A screen lists this many; a busy course stays one short block.
const int courseGroupRunsShown = 5;

/// The columns the read asks for. The same string as web's `GROUP_RUN_COLS`.
const String courseGroupRunCols =
    'id, title, starts_at, timezone, recurrence_freq, recurrence_byday, recurrence_until, recurrence_count, park_course_id, clubs(name, slug, kind, owner_id)';

class CourseGroupRun {
  final String id;
  final String title;

  /// The next occurrence not called off.
  final DateTime next;
  final String? timezone;
  final String courseId;

  /// The club's name, or the host's name for a posted run.
  final String hostName;

  /// A runner's posted run: [hostName] is a person, and the run has no club
  /// page.
  final bool hostRun;

  /// The event's path, as `eventPath` writes it (`event_nav.dart` opens it).
  final String path;

  const CourseGroupRun({
    required this.id,
    required this.title,
    required this.next,
    required this.timezone,
    required this.courseId,
    required this.hostName,
    required this.hostRun,
    required this.path,
  });
}

Map<String, dynamic>? _clubOf(Map<String, dynamic> row) {
  final c = row['clubs'];
  final v = c is List ? (c.isEmpty ? null : c.first) : c;
  return v is Map ? v.cast<String, dynamic>() : null;
}

String? _text(Object? v) => v is String && v.isNotEmpty ? v : null;

/// The rows that still have an occurrence ahead, soonest first (ties by id),
/// capped. A one-off that has started, a series that has ended and a series
/// whose every remaining occurrence is called off are dropped, as is a row
/// with no course or no readable club. A posted run is dropped while
/// [hostRunsShown] is false and when its host is in [blockedHostIds].
List<CourseGroupRun> upcomingCourseGroupRuns(
  List<Map<String, dynamic>> rows,
  DateTime now, {
  Map<String, List<DateTime>> cancelled = const {},
  bool hostRunsShown = true,
  Set<String>? blockedHostIds,
  int limit = courseGroupRunsShown,
}) {
  final runs = <CourseGroupRun>[];
  final seen = <String>{};
  for (final r in rows) {
    final id = _text(r['id']);
    final courseId = _text(r['park_course_id']);
    if (id == null || courseId == null || seen.contains(id)) continue;
    final club = _clubOf(r);
    if (club == null) continue;
    final hostRun = club['kind'] == 'host';
    if (hostRun &&
        (!hostRunsShown || (blockedHostIds?.contains(club['owner_id']) ?? false))) {
      continue;
    }
    final startsAt = parseIsoStrictValue(r['starts_at']);
    if (startsAt == null) continue;
    final byday = r['recurrence_byday'];
    final next = nextLiveInstance(
      EventRecurrence(
        startsAt: startsAt,
        freq: recurrenceFromString(r['recurrence_freq'] as String?),
        byday: byday is List
            ? byday.whereType<String>().map(weekdayFromCode).whereType<Weekday>().toList()
            : null,
        until: parseIsoStrictValue(r['recurrence_until']),
        count: (r['recurrence_count'] as num?)?.toInt(),
        timezone: r['timezone'] as String?,
      ),
      cancelled[id] ?? const [],
      now,
    );
    if (next == null) continue;
    seen.add(id);
    final slug = club['slug'] as String?;
    runs.add(CourseGroupRun(
      id: id,
      title: (r['title'] as String?) ?? '',
      next: next,
      timezone: r['timezone'] as String?,
      courseId: courseId,
      hostName: (club['name'] as String?) ?? '',
      hostRun: hostRun,
      path: eventPath(id, slug: slug, kind: club['kind'] as String?),
    ));
  }
  runs.sort((a, b) {
    final c = a.next.compareTo(b.next);
    return c != 0 ? c : a.id.compareTo(b.id);
  });
  return runs.take(limit < 0 ? 0 : limit).toList();
}
