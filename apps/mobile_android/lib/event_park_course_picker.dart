// The pure half of the "Runs a park course" picker (issue #1627): what a
// search may send, how the two result sets become one list, and how the
// server's refusal of a course that is not live is recognised. The reads are
// `SocialService.searchParkCoursesForEvent` / `fetchParkCourseOption`.
// Mirrors web `social/event_park_course_picker.ts`.

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'event_category.dart' show isAthleticEventCategory;

class ParkCourseOption {
  final String id;
  final String name;
  final String parkName;
  final double distanceM;
  final String status;

  const ParkCourseOption({
    required this.id,
    required this.name,
    required this.parkName,
    required this.distanceM,
    required this.status,
  });
}

/// The columns both reads ask for. The same string as web's `OPTION_COLS`.
const String parkCourseOptionCols =
    'id, status, parks!inner(name), global_segments!inner(name, distance_m)';

const int parkCourseSearchMinChars = 2;
const int parkCourseSearchLimit = 20;

/// Each read takes more than the list shows: the rows come back unordered and
/// the ranking happens after, so a cut at the shown length could drop the
/// course whose name starts with the query.
const int parkCourseSearchFetch = 200;

/// What the host typed, trimmed, or null when it is too short to search on.
String? parkCourseSearchTerm(String query) {
  final q = query.trim();
  return q.length < parkCourseSearchMinChars ? null : q;
}

Map<String, dynamic>? _one(Object? v) {
  final x = v is List ? (v.isEmpty ? null : v.first) : v;
  return x is Map ? x.cast<String, dynamic>() : null;
}

/// Null for a course whose park or segment the reader cannot see: RLS hides
/// a staged park and a pulled segment, and such a course is not live.
ParkCourseOption? parkCourseOptionFromRow(Map<String, dynamic> row) {
  final park = _one(row['parks']);
  final segment = _one(row['global_segments']);
  if (park == null || segment == null) return null;
  return ParkCourseOption(
    id: row['id'] as String,
    name: segment['name'] as String,
    parkName: park['name'] as String,
    distanceM: (segment['distance_m'] as num).toDouble(),
    status: row['status'] as String,
  );
}

/// A course the picker may offer: the client's copy of the trigger's rule for
/// the one part a reader can see (`events_park_course_live`).
bool parkCourseIsPickable(ParkCourseOption option) => option.status != 'closed';

int _rank(ParkCourseOption option, String needle) {
  final name = option.name.toLowerCase();
  if (name.startsWith(needle)) return 0;
  if (name.contains(needle)) return 1;
  return 2;
}

int _compareText(String a, String b) {
  final c = a.toLowerCase().compareTo(b.toLowerCase());
  return c != 0 ? c : a.compareTo(b);
}

/// One list from the courses matched by name and the courses matched by
/// park: each course once, closed ones dropped, a name that starts with the
/// query first, then a name that contains it, then the park matches; by name
/// within each.
List<ParkCourseOption> mergeParkCourseOptions(
  List<ParkCourseOption> byCourse,
  List<ParkCourseOption> byPark,
  String query, {
  int limit = parkCourseSearchLimit,
}) {
  final needle = query.trim().toLowerCase();
  final seen = <String, ParkCourseOption>{};
  for (final o in [...byCourse, ...byPark]) {
    if (parkCourseIsPickable(o)) seen.putIfAbsent(o.id, () => o);
  }
  final out = seen.values.toList()
    ..sort((a, b) {
      final r = _rank(a, needle) - _rank(b, needle);
      if (r != 0) return r;
      final n = _compareText(a.name, b.name);
      if (n != 0) return n;
      final p = _compareText(a.parkName, b.parkName);
      if (p != 0) return p;
      return a.id.compareTo(b.id);
    });
  return out.take(limit).toList();
}

/// The `park_course_id` a save writes: the picked course on an athletic
/// event, null otherwise, so a course picked before the category changed is
/// not kept.
String? parkCourseIdForSave(String category, String pickedId) =>
    isAthleticEventCategory(category) && pickedId.isNotEmpty ? pickedId : null;

/// Whether a failed event write is the trigger refusing a course that is not
/// live (SQLSTATE 23514, message `event_park_course_not_live`). The code alone
/// is not enough: every CHECK on `events` raises 23514 too.
bool isParkCourseNotLiveError(Object? e) =>
    e is PostgrestException &&
    e.code == '23514' &&
    e.message.contains('event_park_course_not_live');
