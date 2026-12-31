// The phone's copy of the last parks and courses viewed, so a park or course
// page opens with no signal and Run this course loads (#1584).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/park_course_cache.dart';

ParkCourseListing _course(String id, {String? routeId}) => ParkCourseListing(
  course: ParkCourseRow(
    id: id,
    parkId: 'p1',
    globalSegmentId: 'seg-$id',
    slug: 'course-$id',
    courseShape: 'loop',
    status: 'open',
    geometrySource: 'osm',
    checkpoints: const [],
    routeId: routeId,
    createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
    seasonalClosures: const [],
    seasonOpenEnded: false,
    trailNames: const [],
  ),
  segment: GlobalSegmentRow(
    id: 'seg-$id',
    name: 'Course $id',
    distanceM: 5000,
    surface: 'trail',
    isActive: true,
    waypoints: const [
      {'lat': 37.0, 'lng': -77.0},
      {'lat': 37.01, 'lng': -77.0},
    ],
    createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
  ),
);

void main() {
  late Directory dir;
  late ParkCourseCache cache;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('park_course_cache_test');
    cache = ParkCourseCache(directory: () async => dir);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  test('a park, a course and a route come back as they were saved', () async {
    final saved = DateTime.utc(2026, 11, 2, 9);
    await cache.saveParkCourses('p1', [
      _course('c1'),
      _course('c2'),
    ], now: saved);
    await cache.saveCourse(_course('c1', routeId: 'r1'), now: saved);
    await cache.saveRoute(
      const Route(
        id: 'r1',
        name: 'Course c1',
        waypoints: [Waypoint(lat: 1, lng: 2)],
        distanceMetres: 5000,
      ),
      const [Waypoint(lat: 37, lng: -77), Waypoint(lat: 37.01, lng: -77)],
    );

    final park = await cache.readParkCourses('p1');
    expect(park?.value.map((c) => c.course.id), ['c1', 'c2']);
    expect(park?.savedAt, saved);
    expect(park?.value.first.segment.waypoints, hasLength(2));

    final course = await cache.readCourse('c1');
    expect(course?.value.course.routeId, 'r1');
    expect(course?.value.segment.name, 'Course c1');

    final route = await cache.readRoute('r1');
    expect(route?.route.distanceMetres, 5000);
    // The waypoints the viewer may run against, not the row's own line.
    expect(route?.waypoints.map((w) => w.lat), [37, 37.01]);
  });

  test('a copy saved before a list column existed still opens', () async {
    await cache.saveCourse(_course('c1'));
    final file = dir.listSync(recursive: true).whereType<File>().single;
    final all = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    var stripped = 0;
    void strip(Object? node) {
      if (node is Map) {
        if (node.containsKey('trail_names')) stripped++;
        node.remove('trail_names');
        node.values.forEach(strip);
      } else if (node is List) {
        node.forEach(strip);
      }
    }

    strip(all);
    expect(stripped, 1);
    file.writeAsStringSync(jsonEncode(all));

    final reopened = ParkCourseCache(directory: () async => dir);
    final course = await reopened.readCourse('c1');
    expect(course?.value.segment.name, 'Course c1');
    expect(course?.value.course.trailNames, isEmpty);
  });

  test('nothing saved reads as no copy', () async {
    expect(await cache.readParkCourses('p1'), isNull);
    expect(await cache.readCourse('c1'), isNull);
    expect(await cache.readRoute('r1'), isNull);
  });

  test(
    'each kind keeps only the most recently used, so the file stays small',
    () async {
      for (var i = 0; i < ParkCourseCache.maxCourses; i++) {
        await cache.saveCourse(_course('c$i'));
      }
      // Reading the oldest makes it the newest, so the next save drops c1.
      expect(await cache.readCourse('c0'), isNotNull);
      await cache.saveCourse(_course('new'));
      expect(await cache.readCourse('c0'), isNotNull);
      expect(await cache.readCourse('c1'), isNull);
      expect(await cache.readCourse('new'), isNotNull);

      for (var i = 0; i < ParkCourseCache.maxParks + 3; i++) {
        await cache.saveParkCourses('p$i', [_course('c$i')]);
      }
      expect(await cache.readParkCourses('p0'), isNull);
      expect(
        await cache.readParkCourses('p${ParkCourseCache.maxParks + 2}'),
        isNotNull,
      );
    },
  );

  test('saving a course again replaces it rather than keeping two', () async {
    await cache.saveCourse(_course('c1'));
    await cache.saveCourse(_course('c1', routeId: 'r2'));
    expect((await cache.readCourse('c1'))?.value.course.routeId, 'r2');
    final raw = File(
      '${dir.path}/${ParkCourseCache.fileName}',
    ).readAsStringSync();
    expect('"slug":"course-c1"'.allMatches(raw), hasLength(1));
  });

  test(
    'a damaged file reads as no copy, and the next save starts it again',
    () async {
      File(
        '${dir.path}/${ParkCourseCache.fileName}',
      ).writeAsStringSync('{not json');
      expect(await cache.readCourse('c1'), isNull);
      await cache.saveCourse(_course('c1'));
      expect(await cache.readCourse('c1'), isNotNull);
    },
  );

  test('a cache made, and a save left unfinished, in a zone that stopped '
      'turning do not hold up the next read', () async {
    final folder = Completer<Directory>();
    final stopped = Zone.current.fork(
      specification: ZoneSpecification(
        scheduleMicrotask: (self, parent, zone, f) {},
      ),
    );
    final shared = stopped.run(
      () => ParkCourseCache(directory: () => folder.future),
    );
    stopped.run(() => unawaited(shared.saveCourse(_course('c1'))));
    await Future<void>.delayed(Duration.zero);
    folder.complete(dir);
    final read = await shared
        .readCourse('c1')
        .timeout(const Duration(seconds: 5), onTimeout: () => null);
    expect(read, isNotNull,
        reason: 'the read waited behind a save its dead zone never finished');
  });

  test('a phone with no storage keeps nothing and throws nothing', () async {
    final broken = ParkCourseCache(
      directory: () async => throw const FileSystemException('no storage'),
    );
    await broken.saveCourse(_course('c1'));
    expect(await broken.readCourse('c1'), isNull);
  });
}
