// ignore_for_file: avoid_relative_lib_imports
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/any_time_courses.dart';

// Mirrors apps/web/src/lib/parks/any_time_courses.test.ts case for case.
AnyTimeCourseKey course(
  String slug, {
  String regionCode = 'US-VA',
  String parkName = 'Pocahontas',
  String? courseName,
  double distanceM = 5000,
  String status = 'open',
  ({double lat, double lng})? start,
}) =>
    AnyTimeCourseKey(
      regionCode: regionCode,
      parkName: parkName,
      courseName: courseName ?? slug,
      slug: slug,
      distanceM: distanceM,
      status: status,
      start: start,
    );

List<String> slugs(List<OrderedCourse<AnyTimeCourseKey>> rows) =>
    [for (final r in rows) r.course.slug];

AnyTimeCourseKey id(AnyTimeCourseKey c) => c;

/// The Dart reader of `fixtures/park_search_cases.json`, the case table this
/// pair shares with web's `any_time_courses.test.ts`.
final List<Map<String, dynamic>> _parkSearchCases = ((jsonDecode(
            File('../../fixtures/park_search_cases.json').readAsStringSync())
        as Map<String, dynamic>)['cases'] as List)
    .cast<Map<String, dynamic>>();

/// The Dart reader of `fixtures/course_filter_cases.json`, the case table
/// this pair shares with web's `any_time_courses.test.ts`.
final Map<String, dynamic> _courseFilterCases = jsonDecode(
        File('../../fixtures/course_filter_cases.json').readAsStringSync())
    as Map<String, dynamic>;

CourseFilters _filtersOf(Map<String, dynamic> f) => CourseFilters(
      distance: f['distance'] as String?,
      surface: f['surface'] as String?,
      shape: f['shape'] as String?,
      hideClosed: f['hideClosed'] as bool,
    );

void main() {
  test('without an origin, region then park then distance then name', () {
    final rows = orderAnyTimeCourses(
      [
        course('wv', regionCode: 'US-WV'),
        course('swift-10k', parkName: 'Swift Creek', distanceM: 10000),
        course('swift-5k', parkName: 'Swift Creek', distanceM: 5000),
        course('poca-b', courseName: 'B loop'),
        course('poca-a', courseName: 'A loop'),
      ],
      id,
      null,
    );
    expect(slugs(rows), ['poca-a', 'poca-b', 'swift-5k', 'swift-10k', 'wv']);
    expect(rows.every((r) => r.awayM == null), isTrue);
  });

  test('with an origin, nearest start first, with its distance', () {
    final rows = orderAnyTimeCourses(
      [
        course('far', start: (lat: 38.5, lng: -77.5)),
        course('near', start: (lat: 37.51, lng: -77.5)),
        course('mid', start: (lat: 37.6, lng: -77.5)),
      ],
      id,
      (lat: 37.5, lng: -77.5),
    );
    expect(slugs(rows), ['near', 'mid', 'far']);
    // 0.01 degrees of latitude is about 1.11 km.
    expect(rows[0].awayM, closeTo(1112, 5));
  });

  test('a course with no start follows every measured one, in stable order',
      () {
    final rows = orderAnyTimeCourses(
      [
        course('unknown-b', courseName: 'B'),
        course('measured', start: (lat: 40, lng: -77)),
        course('unknown-a', courseName: 'A'),
      ],
      id,
      (lat: 37, lng: -77),
    );
    expect(slugs(rows), ['measured', 'unknown-a', 'unknown-b']);
    expect(rows[1].awayM, isNull);
  });

  test('a closed course sinks below every runnable one, with or without an '
      'origin', () {
    final courses = [
      course('closed-near',
          status: 'closed', start: (lat: 37.5, lng: -77.5), courseName: 'A'),
      course('seasonal-far',
          status: 'seasonal', start: (lat: 39, lng: -77.5), courseName: 'B'),
      course('open-far', start: (lat: 40, lng: -77.5), courseName: 'C'),
    ];
    expect(slugs(orderAnyTimeCourses(courses, id, (lat: 37.5, lng: -77.5))),
        ['seasonal-far', 'open-far', 'closed-near']);
    expect(slugs(orderAnyTimeCourses(courses, id, null)),
        ['seasonal-far', 'open-far', 'closed-near']);
  });

  test('does not reorder its input', () {
    final input = [course('b', courseName: 'B'), course('a', courseName: 'A')];
    orderAnyTimeCourses(input, id, null);
    expect([for (final c in input) c.slug], ['b', 'a']);
  });
  test('parkSearchTerms: folded words, blanks dropped', () {
    expect(parkSearchTerms('  Swift   CRÉEK '), ['swift', 'creek']);
    expect(parkSearchTerms(''), isEmpty);
    expect(parkSearchTerms('   '), isEmpty);
  });

  test('parkSearchMatches: every word in the course, its park or its place',
      () {
    bool matches(String q) => parkSearchMatches(
          parkSearchTerms(q),
          courseName: 'Beaver Lake Trail',
          parkName: 'Pocahontas',
          regionCode: 'US-VA',
        );
    expect(matches('pocahontas beaver'), isTrue);
    expect(matches('Virginia lake'), isTrue);
    expect(matches('us-va'), isTrue);
    expect(matches('beaver swift'), isFalse);
    expect(matches('maryland'), isFalse);
  });

  test(
      'parkSearchMatches: each word starts a word of the name or place '
      '(shared fixture)', () {
    expect(_parkSearchCases, isNotEmpty);
    for (final c in _parkSearchCases) {
      final t = c['target'] as Map<String, dynamic>;
      expect(
        parkSearchMatches(
          parkSearchTerms(c['query'] as String),
          courseName: t['courseName'] as String? ?? '',
          parkName: t['parkName'] as String,
          regionCode: t['regionCode'] as String,
        ),
        c['expected'] as bool,
        reason: jsonEncode(c),
      );
    }
  });

  test(
      'parkSearchMatches: no words match everything; a park alone is asked '
      'by its name and place', () {
    bool matches(List<String> terms) =>
        parkSearchMatches(terms, parkName: 'Pocahontas', regionCode: 'US-VA');
    expect(matches(const []), isTrue);
    expect(matches(parkSearchTerms('poca')), isTrue);
    expect(matches(parkSearchTerms('virginia')), isTrue);
    expect(matches(parkSearchTerms('beaver')), isFalse);
  });

  group('parks', () {
    AnyTimeParkKey park(
      String slug, {
      String regionCode = 'US-VA',
      String? parkName,
      bool allClosed = false,
      List<({double lat, double lng})> starts = const [],
      ({double lat, double lng})? location,
    }) =>
        AnyTimeParkKey(
          regionCode: regionCode,
          parkName: parkName ?? slug,
          slug: slug,
          allClosed: allClosed,
          starts: starts,
          location: location,
        );
    List<String> parkSlugs(List<OrderedPark<AnyTimeParkKey>> rows) =>
        [for (final r in rows) r.park.slug];
    AnyTimeParkKey pid(AnyTimeParkKey p) => p;

    test('without an origin, region then name', () {
      final rows = orderAnyTimeParks(
        [
          park('wv', regionCode: 'US-WV', parkName: 'A'),
          park('swift', parkName: 'Swift Creek'),
          park('poca', parkName: 'Pocahontas'),
        ],
        pid,
        null,
      );
      expect(parkSlugs(rows), ['poca', 'swift', 'wv']);
      expect(rows.every((r) => r.awayM == null), isTrue);
    });

    test(
        'with an origin, by the nearest course start, falling back to the '
        'park location', () {
      final rows = orderAnyTimeParks(
        [
          park('far-starts',
              starts: [(lat: 38.5, lng: -77.5), (lat: 39.0, lng: -77.5)]),
          park('one-near-start',
              starts: [(lat: 40.0, lng: -77.5), (lat: 37.51, lng: -77.5)]),
          park('located', location: (lat: 37.6, lng: -77.5)),
          park('nowhere'),
        ],
        pid,
        (lat: 37.5, lng: -77.5),
      );
      expect(parkSlugs(rows),
          ['one-near-start', 'located', 'far-starts', 'nowhere']);
      expect(rows[0].awayM, closeTo(1112, 5));
      expect(rows[3].awayM, isNull);
    });

    test('a course start outranks the park location', () {
      final rows = orderAnyTimeParks(
        [
          park('p',
              location: (lat: 37.5, lng: -77.5),
              starts: [(lat: 38.5, lng: -77.5)]),
        ],
        pid,
        (lat: 37.5, lng: -77.5),
      );
      expect(rows[0].awayM, greaterThan(100000));
    });

    test('a park with every course closed sinks, with or without an origin',
        () {
      final parks = [
        park('closed-near',
            parkName: 'A', allClosed: true, starts: [(lat: 37.5, lng: -77.5)]),
        park('open-far', parkName: 'B', starts: [(lat: 40.0, lng: -77.5)]),
      ];
      expect(parkSlugs(orderAnyTimeParks(parks, pid, (lat: 37.5, lng: -77.5))),
          ['open-far', 'closed-near']);
      expect(parkSlugs(orderAnyTimeParks(parks, pid, null)),
          ['open-far', 'closed-near']);
    });
  });

  group('search hits', () {
    const courses = [
      AnyTimeSearchView(
          parkId: 'poca',
          courseName: 'Beaver Lake Trail',
          parkName: 'Pocahontas',
          regionCode: 'US-VA'),
      AnyTimeSearchView(
          parkId: 'poca',
          courseName: 'Lake Trail 5k',
          parkName: 'Pocahontas',
          regionCode: 'US-VA'),
      AnyTimeSearchView(
          parkId: 'swift',
          courseName: 'Creekside Loop',
          parkName: 'Swift Creek',
          regionCode: 'US-VA'),
    ];
    AnyTimeSearchView view(AnyTimeSearchView c) => c;
    List<String> names(AnyTimeHits<AnyTimeSearchView> h) =>
        [for (final c in h.courses) c.courseName];

    test('no words lists every park once and no course on its own', () {
      final hits = anyTimeSearchHits(courses, view, const []);
      expect(hits.parkIds, ['poca', 'swift']);
      expect(hits.courses, isEmpty);
    });

    test('a park matched by name or place lists the park, not its courses',
        () {
      final poca = anyTimeSearchHits(courses, view, parkSearchTerms('pocahontas'));
      expect(poca.parkIds, ['poca']);
      expect(poca.courses, isEmpty);
      final va = anyTimeSearchHits(courses, view, parkSearchTerms('virginia'));
      expect(va.parkIds, ['poca', 'swift']);
      expect(va.courses, isEmpty);
    });

    test('a course matched by its own name is listed on its own', () {
      final hits = anyTimeSearchHits(courses, view, parkSearchTerms('beaver'));
      expect(hits.parkIds, isEmpty);
      expect(names(hits), ['Beaver Lake Trail']);
      final lake =
          anyTimeSearchHits(courses, view, parkSearchTerms('pocahontas lake'));
      expect(names(lake), ['Beaver Lake Trail', 'Lake Trail 5k']);
      // "creek" names the Swift Creek park, so its loop is not listed again.
      final creek = anyTimeSearchHits(courses, view, parkSearchTerms('creek'));
      expect(creek.parkIds, ['swift']);
      expect(creek.courses, isEmpty);
    });
  });

  test(
      'courseDistanceBand: contiguous bands cut at the race bands upper '
      'tolerances (shared fixture)', () {
    final bands =
        (_courseFilterCases['bands'] as List).cast<Map<String, dynamic>>();
    expect(bands, isNotEmpty);
    for (final c in bands) {
      expect(courseDistanceBand((c['distanceM'] as num).toDouble()),
          c['band'] as String?,
          reason: jsonEncode(c));
    }
    expect(courseDistanceBand(double.nan), isNull);
    expect(courseDistanceBand(double.infinity), isNull);
  });

  test('courseDistanceBand: every readable distance lands in an offered band',
      () {
    for (final m in [
      0.0, 1.0, 5499.9, 5500.0, 10999.9, 11000.0, 21999.9, 22000.0, 1e6, //
    ]) {
      final band = courseDistanceBand(m);
      expect(band != null && courseDistanceBands.contains(band), isTrue,
          reason: '$m');
    }
  });

  test('courseMatchesFilters: every set facet holds (shared fixture)', () {
    final cases =
        (_courseFilterCases['cases'] as List).cast<Map<String, dynamic>>();
    expect(cases, isNotEmpty);
    for (final c in cases) {
      final course = c['course'] as Map<String, dynamic>;
      expect(
        courseMatchesFilters(
          CourseFacets(
            distanceM: (course['distanceM'] as num).toDouble(),
            surface: course['surface'] as String?,
            shape: course['shape'] as String,
            status: course['status'] as String,
          ),
          _filtersOf(c['filters'] as Map<String, dynamic>),
        ),
        c['expected'] as bool,
        reason: jsonEncode(c),
      );
    }
  });

  test('courseMatchesFilters: an unreadable distance fails a distance filter, '
      'passes none', () {
    const course = CourseFacets(
        distanceM: double.nan, surface: 'trail', shape: 'loop', status: 'open');
    expect(courseMatchesFilters(course, CourseFilters.none), isTrue);
    expect(
        courseMatchesFilters(course, const CourseFilters(distance: 'upTo5k')),
        isFalse);
  });

  test('courseFilterCount: one per set facet (shared fixture)', () {
    final counts =
        (_courseFilterCases['counts'] as List).cast<Map<String, dynamic>>();
    for (final c in counts) {
      expect(courseFilterCount(_filtersOf(c['filters'] as Map<String, dynamic>)),
          c['count'] as int,
          reason: jsonEncode(c));
    }
    expect(courseFilterCount(CourseFilters.none), 0);
  });

  test('anyTimeWindow: the first page of 20, then 20 more per Load more '
      'until the list ends', () {
    expect(coursesPageSize, 20);
    expect(anyTimeWindow(131, 0, 20), (parks: 20, courses: 0, more: 20));
    expect(anyTimeWindow(131, 0, 120), (parks: 120, courses: 0, more: 11));
    expect(anyTimeWindow(131, 0, 140), (parks: 131, courses: 0, more: 0));
    expect(anyTimeWindow(25, 0, 20), (parks: 20, courses: 0, more: 5));
    expect(anyTimeWindow(20, 0, 20), (parks: 20, courses: 0, more: 0));
    expect(anyTimeWindow(0, 0, 20), (parks: 0, courses: 0, more: 0));
  });

  test('anyTimeWindow: parks fill the window first, then the courses found '
      'by name', () {
    expect(anyTimeWindow(15, 10, 20), (parks: 15, courses: 5, more: 5));
    expect(anyTimeWindow(15, 10, 40), (parks: 15, courses: 10, more: 0));
    expect(anyTimeWindow(0, 30, 20), (parks: 0, courses: 20, more: 10));
    expect(anyTimeWindow(30, 3, 20), (parks: 20, courses: 0, more: 13));
  });

  test('anyTimeWindow: fewer than a page revealed is the first page', () {
    const first = (parks: 20, courses: 0, more: 20);
    expect(anyTimeWindow(131, 0, 0), first);
    expect(anyTimeWindow(131, 0, -3), first);
    expect(anyTimeWindow(131, 0, 7), first);
    expect(anyTimeWindow(131, 0, 45), (parks: 45, courses: 0, more: 20));
  });
}
