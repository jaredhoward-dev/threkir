// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter_test/flutter_test.dart';

import '../lib/event_park_course.dart';

const _embed = <String, dynamic>{
  'id': 'c1',
  'slug': 'lake-loop-5k',
  'status': 'open',
  'season_reopens_on': null,
  'global_segments': {'name': 'Lake Loop 5 km', 'distance_m': 5012.4},
  'parks': {
    'name': 'Pocahontas State Park',
    'slug': 'pocahontas',
    'region_code': 'US-VA',
  },
};

Map<String, dynamic> _with(Map<String, dynamic> over) => {..._embed, ...over};

EventParkCourse _course({String status = 'open', String? reopens}) =>
    parseEventParkCourse(
      _with({'status': status, 'season_reopens_on': reopens}),
    )!;

void main() {
  group('parseEventParkCourse', () {
    test('reads the embed', () {
      final c = parseEventParkCourse(_embed)!;
      expect(c.id, 'c1');
      expect(c.slug, 'lake-loop-5k');
      expect(c.name, 'Lake Loop 5 km');
      expect(c.status, 'open');
      expect(c.seasonReopensOn, isNull);
      expect(c.distanceM, 5012.4);
      expect(c.parkName, 'Pocahontas State Park');
      expect(c.parkSlug, 'pocahontas');
      expect(c.regionCode, 'US-VA');
    });

    test('reads a to-many rendering of the same embed', () {
      final c = parseEventParkCourse([
        _with({
          'global_segments': [_embed['global_segments']],
          'parks': [_embed['parks']],
        }),
      ]);
      expect(c?.name, 'Lake Loop 5 km');
      expect(c?.parkSlug, 'pocahontas');
    });

    test('is null for an event naming no course', () {
      expect(parseEventParkCourse(null), isNull);
      expect(parseEventParkCourse(const <Object>[]), isNull);
    });

    test('is null when row security hides the park or the segment', () {
      expect(parseEventParkCourse(_with({'parks': null})), isNull);
      expect(parseEventParkCourse(_with({'global_segments': null})), isNull);
    });

    test('keeps a course with no usable length', () {
      expect(
        parseEventParkCourse(
          _with({
            'global_segments': {'name': 'Lake Loop 5 km', 'distance_m': null},
          }),
        )?.distanceM,
        isNull,
      );
      expect(
        parseEventParkCourse(
          _with({
            'global_segments': {'name': 'x', 'distance_m': 0},
          }),
        )?.distanceM,
        isNull,
      );
    });

    test('reads the reopening day as a calendar day, and drops a bad one', () {
      expect(
        _course(status: 'seasonal', reopens: '2027-04-01').seasonReopensOn,
        DateTime(2027, 4, 1),
      );
      expect(
        _course(status: 'seasonal', reopens: 'soon').seasonReopensOn,
        isNull,
      );
      expect(
        _course(status: 'seasonal', reopens: '2027-02-30').seasonReopensOn,
        isNull,
      );
    });
  });

  group('eventCourseClosure', () {
    test('says nothing for an open course', () {
      expect(eventCourseClosure(_course()), isNull);
      expect(eventCourseClosure(_course(reopens: '2027-04-01')), isNull);
    });

    test('names a closed course', () {
      expect(
        eventCourseClosure(_course(status: 'closed')),
        isA<EventCourseClosed>(),
      );
    });

    test('names a seasonal closure with its reopening day', () {
      final c = eventCourseClosure(
        _course(status: 'seasonal', reopens: '2027-04-01'),
      );
      expect(c, isA<EventCourseSeasonal>());
      expect((c as EventCourseSeasonal).reopens, DateTime(2027, 4, 1));
    });

    test('names a seasonal closure with no usable day', () {
      final c = eventCourseClosure(_course(status: 'seasonal'));
      expect((c as EventCourseSeasonal).reopens, isNull);
    });
  });

  group('eventCourseDistanceM', () {
    test('is the derived distance when the event gives none', () {
      expect(eventCourseDistanceM(null, 5012.4), 5012.4);
      expect(eventCourseDistanceM(null, '5012.4'), 5012.4);
    });

    test('is null when the event has its own distance', () {
      expect(eventCourseDistanceM(10000, 10000), isNull);
    });

    test('is null when nothing was derived', () {
      expect(eventCourseDistanceM(null, null), isNull);
      expect(eventCourseDistanceM(null, 0), isNull);
      expect(eventCourseDistanceM(null, 'x'), isNull);
    });
  });
}
