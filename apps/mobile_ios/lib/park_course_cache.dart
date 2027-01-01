import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// A copy read from [ParkCourseCache], with when it was saved, so the page
/// can say how old the copy it shows is.
typedef SavedCopy<T> = ({T value, DateTime savedAt});

/// The last park pages and course pages this phone loaded, kept on disk so a
/// park or a course viewed before opens with no signal (issue #1584), and the
/// course's runnable route, so Run this course loads with none either.
///
/// Public catalogue data only: a park's course list, a course with its
/// segment, and the official route as a non-owner reads it (already clipped
/// by `clipRouteForViewer`). Nothing about the reader is stored. Each kind is
/// bounded and evicts the least recently saved or read entry, so the file
/// stays small however many parks are browsed.
///
/// Best effort throughout: a failed read is no copy, a failed write keeps the
/// previous file. The copy is only ever a fallback for a failed read.
class ParkCourseCache {
  ParkCourseCache({Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationSupportDirectory;

  /// The phone's one cache. Settable so a widget test can hold it in memory.
  static ParkCourseCache instance = ParkCourseCache();

  static const int maxParks = 8;
  static const int maxCourses = 16;
  static const int maxRoutes = 16;
  static const String fileName = 'park_course_cache_v1.json';

  final Future<Directory> Function() _directory;

  /// Every read and write runs in order on this chain, so a save racing a
  /// read never sees half a file and two saves never drop each other.
  ///
  /// The chain lives in the root zone, not the caller's: the one cache
  /// outlives any zone that calls it, and a link parked in a zone that has
  /// stopped turning (a finished widget test's fake clock) would hold every
  /// later read behind it for good.
  Future<void> _queue = Zone.root.run(Future<void>.value);

  Future<T> _serial<T>(Future<T> Function() op) {
    return Zone.root.run(() {
      final next = _queue.then((_) => op());
      _queue = next.then((_) {}, onError: (_) {});
      return next;
    });
  }

  Future<File> _file() async => File('${(await _directory()).path}/$fileName');

  Future<Map<String, dynamic>> _readAll() async {
    try {
      final f = await _file();
      if (!await f.exists()) return _empty();
      final j = jsonDecode(await f.readAsString());
      if (j is! Map<String, dynamic>) return _empty();
      for (final k in const ['parks', 'courses', 'routes']) {
        if (j[k] is! List) j[k] = <dynamic>[];
      }
      return j;
    } catch (e) {
      debugPrint('park course cache read failed: $e');
      return _empty();
    }
  }

  static Map<String, dynamic> _empty() => {
    'parks': <dynamic>[],
    'courses': <dynamic>[],
    'routes': <dynamic>[],
  };

  Future<void> _writeAll(Map<String, dynamic> all) async {
    final f = await _file();
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(all), flush: true);
    await tmp.rename(f.path);
  }

  /// Puts [entry] first under [kind], replacing any entry with its id, and
  /// drops the oldest past [max].
  static void _put(
    Map<String, dynamic> all,
    String kind,
    Map<String, dynamic> entry,
    int max,
  ) {
    final list = (all[kind] as List)
        .whereType<Map<String, dynamic>>()
        .where((e) => e['id'] != entry['id'])
        .toList();
    list.insert(0, entry);
    all[kind] = list.take(max).toList();
  }

  Future<void> _save(String kind, Map<String, dynamic> entry, int max) =>
      _serial(() async {
        try {
          final all = await _readAll();
          _put(all, kind, entry, max);
          await _writeAll(all);
        } catch (e) {
          debugPrint('park course cache write failed: $e');
        }
      });

  /// The entry under [kind] with [id], moved to the front so it is the last
  /// to go; null when there is none.
  Future<Map<String, dynamic>?> _read(String kind, String id, int max) =>
      _serial(() async {
        final all = await _readAll();
        final found = (all[kind] as List)
            .whereType<Map<String, dynamic>>()
            .where((e) => e['id'] == id)
            .firstOrNull;
        if (found == null) return null;
        try {
          _put(all, kind, found, max);
          await _writeAll(all);
        } catch (e) {
          debugPrint('park course cache touch failed: $e');
        }
        return found;
      });

  static Map<String, dynamic> _listingJson(cm.ParkCourseListing c) => {
    'course': c.course.toJson(),
    'segment': c.segment.toJson(),
  };

  static cm.ParkCourseListing _listingFrom(Map<String, dynamic> j) =>
      cm.ParkCourseListing(
        course: cm.ParkCourseRow.fromJson(j['course'] as Map<String, dynamic>),
        segment: cm.GlobalSegmentRow.fromJson(
          j['segment'] as Map<String, dynamic>,
        ),
      );

  static Map<String, dynamic> _roundTrip(Map<String, dynamic> j) =>
      jsonDecode(jsonEncode(j)) as Map<String, dynamic>;

  static DateTime _savedAt(Map<String, dynamic> e) =>
      DateTime.tryParse('${e['saved_at']}') ?? DateTime.now();

  /// Keeps the course list a park page last loaded for [parkId].
  Future<void> saveParkCourses(
    String parkId,
    List<cm.ParkCourseListing> courses, {
    DateTime? now,
  }) => _save(
    'parks',
    _roundTrip({
      'id': parkId,
      'saved_at': (now ?? DateTime.now()).toUtc().toIso8601String(),
      'courses': [for (final c in courses) _listingJson(c)],
    }),
    maxParks,
  );

  Future<SavedCopy<List<cm.ParkCourseListing>>?> readParkCourses(
    String parkId,
  ) async {
    try {
      final e = await _read('parks', parkId, maxParks);
      if (e == null) return null;
      return (
        value: [
          for (final c in (e['courses'] as List).cast<Map<String, dynamic>>())
            _listingFrom(c),
        ],
        savedAt: _savedAt(e),
      );
    } catch (e) {
      debugPrint('park course cache: park copy unreadable: $e');
      return null;
    }
  }

  /// Keeps a course page's course, by its `park_courses.id`.
  Future<void> saveCourse(cm.ParkCourseListing course, {DateTime? now}) =>
      _save(
        'courses',
        _roundTrip({
          'id': course.course.id,
          'saved_at': (now ?? DateTime.now()).toUtc().toIso8601String(),
          ..._listingJson(course),
        }),
        maxCourses,
      );

  Future<SavedCopy<cm.ParkCourseListing>?> readCourse(String courseId) async {
    try {
      final e = await _read('courses', courseId, maxCourses);
      if (e == null) return null;
      return (value: _listingFrom(e), savedAt: _savedAt(e));
    } catch (e) {
      debugPrint('park course cache: course copy unreadable: $e');
      return null;
    }
  }

  /// Keeps a course's official route as Run this course loads it: the row and
  /// the waypoints the viewer may run against.
  Future<void> saveRoute(
    cm.Route route,
    List<cm.Waypoint> waypoints, {
    DateTime? now,
  }) => _save(
    'routes',
    _roundTrip({
      'id': route.id,
      'saved_at': (now ?? DateTime.now()).toUtc().toIso8601String(),
      'route': route.toJson(),
      'waypoints': [for (final w in waypoints) w.toJson()],
    }),
    maxRoutes,
  );

  Future<({cm.Route route, List<cm.Waypoint> waypoints})?> readRoute(
    String routeId,
  ) async {
    try {
      final e = await _read('routes', routeId, maxRoutes);
      if (e == null) return null;
      return (
        route: cm.Route.fromJson(e['route'] as Map<String, dynamic>),
        waypoints: [
          for (final w in (e['waypoints'] as List).cast<Map<String, dynamic>>())
            cm.Waypoint.fromJson(w),
        ],
      );
    } catch (e) {
      debugPrint('park course cache: route copy unreadable: $e');
      return null;
    }
  }
}
