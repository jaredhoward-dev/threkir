// Upcoming group runs that name a park course (issue #1627), for the course
// screen and the park screen. A group run is a club event or a runner's posted
// run whose `events.park_course_id` is the course. The read is the
// `park_course_group_runs` RPC, under the reader's own row security, which
// leaves a posted run out while posted runs are off and when the reader and
// its host are blocked either way; a series is listed once, as its next
// occurrence not called off (`nextLiveInstance`, the `event_occurrence`
// pair). Mirrors web `parks/course_group_runs.ts`.

import 'package:core_models/core_models.dart' show parseIsoStrictValue;

import 'event_occurrence.dart' show nextLiveInstance;
import 'group_run.dart' show eventPath;
import 'recurrence.dart';

/// A screen lists this many at first; a busy course stays one short block.
const int courseGroupRunsShown = 5;

/// Each "Show more" press reveals up to this many.
const int courseGroupRunsPage = 10;

/// The most rows, and the most courses, one `park_course_group_runs` call
/// covers.
const int courseGroupRunsReadMax = 100;

/// How many runs the next "Show more" press adds; 0 when nothing is left to
/// show.
int courseGroupRunsMore(int total, int shown) =>
    (total - shown).clamp(0, courseGroupRunsPage);

/// Whether a read met either server bound, so runs it does not hold may exist.
bool courseGroupRunsCapped(int rowCount, int courseCount) =>
    rowCount >= courseGroupRunsReadMax || courseCount > courseGroupRunsReadMax;

/// Every upcoming run a read holds, soonest first; [capped] when the server's
/// bound was met and there may be runs beyond these.
typedef CourseGroupRunList = ({List<CourseGroupRun> runs, bool capped});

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

/// The rows that still have an occurrence ahead, soonest first (ties by id).
/// A one-off that has started, a series that has ended and a series
/// whose every remaining occurrence is called off are dropped, as is a row
/// with no course or no readable club.
List<CourseGroupRun> upcomingCourseGroupRuns(
  List<Map<String, dynamic>> rows,
  DateTime now, {
  Map<String, List<DateTime>> cancelled = const {},
}) {
  final runs = <CourseGroupRun>[];
  final seen = <String>{};
  for (final r in rows) {
    final id = _text(r['id']);
    final courseId = _text(r['park_course_id']);
    if (id == null || courseId == null || seen.contains(id)) continue;
    final club = _clubOf(r);
    if (club == null) continue;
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
      hostRun: club['kind'] == 'host',
      path: eventPath(id, slug: slug, kind: club['kind'] as String?),
    ));
  }
  runs.sort((a, b) {
    final c = a.next.compareTo(b.next);
    return c != 0 ? c : a.id.compareTo(b.id);
  });
  return runs;
}
