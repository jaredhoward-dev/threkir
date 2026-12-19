// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter_test/flutter_test.dart';

import '../lib/event_park_course.dart';
import '../lib/recurrence.dart';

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

  group('eventCourseTimesFromRows', () {
    Map<String, dynamic> row(Map<String, dynamic> over) => {
          'effort_id': 'e1',
          'run_id': 'r1',
          'user_id': 'u1',
          'started_at': '2027-03-06T08:01:00+00:00',
          'time_seconds': 1500,
          ...over,
        };

    test('orders fastest first, earlier start first on a tie', () {
      final times = eventCourseTimesFromRows([
        row({'effort_id': 'e1', 'user_id': 'u1', 'time_seconds': 1500}),
        row({'effort_id': 'e2', 'user_id': 'u2', 'time_seconds': 1320.5}),
        row({
          'effort_id': 'e3',
          'user_id': 'u3',
          'time_seconds': 1500,
          'started_at': '2027-03-06T07:59:00+00:00',
        }),
      ]);
      expect([for (final t in times) t.effortId], ['e2', 'e3', 'e1']);
      expect(times.first.runId, 'r1');
      expect(times.first.userId, 'u2');
      expect(times.first.startedAt, DateTime.utc(2027, 3, 6, 8, 1));
      expect(times.first.seconds, 1320.5);
    });

    test('keeps one line per runner, the fastest', () {
      final times = eventCourseTimesFromRows([
        row({'effort_id': 'slow', 'time_seconds': 1600}),
        row({'effort_id': 'fast', 'time_seconds': 1400}),
      ]);
      expect([for (final t in times) t.effortId], ['fast']);
    });

    test('drops malformed rows', () {
      expect(
          eventCourseTimesFromRows([
            null,
            row({'run_id': null}),
            row({'time_seconds': null}),
            row({'time_seconds': 0}),
            row({'time_seconds': 'abc'}),
            row({'user_id': ''}),
          ]),
          isEmpty);
    });

    test('is empty for no rows', () {
      expect(eventCourseTimesFromRows(null), isEmpty);
      expect(eventCourseTimesFromRows(const []), isEmpty);
    });
  });

  group('courseTimesOccurrence', () {
    EventRecurrence event({RecurrenceFreq? freq, int? count}) =>
        EventRecurrence(
          startsAt: DateTime.utc(2027, 3, 6, 8),
          freq: freq,
          byday: freq == null ? null : const [Weekday.sa],
          count: count,
          timezone: 'UTC',
        );

    test('is the next occurrence before the run', () {
      expect(
          courseTimesOccurrence(event(), DateTime.utc(2027, 3, 6, 8),
              DateTime.utc(2027, 3, 5, 12)),
          DateTime.utc(2027, 3, 6, 8));
    });

    test('is the one-off that started today, though nothing is next', () {
      expect(
          courseTimesOccurrence(event(), null, DateTime.utc(2027, 3, 6, 10))
              .toUtc(),
          DateTime.utc(2027, 3, 6, 8));
    });

    test('stays on a one-off long after it', () {
      expect(
          courseTimesOccurrence(event(), null, DateTime.utc(2027, 6, 1, 10))
              .toUtc(),
          DateTime.utc(2027, 3, 6, 8));
    });

    test('keeps this week on a series for a day, then moves to next week', () {
      final weekly = event(freq: RecurrenceFreq.weekly);
      final next = DateTime.utc(2027, 3, 13, 8);
      expect(
          courseTimesOccurrence(weekly, next, DateTime.utc(2027, 3, 6, 9, 30))
              .toUtc(),
          DateTime.utc(2027, 3, 6, 8));
      expect(
          courseTimesOccurrence(weekly, next, DateTime.utc(2027, 3, 7, 9, 30))
              .toUtc(),
          next);
    });

    test('is the last occurrence of a series that has ended', () {
      final ended = event(freq: RecurrenceFreq.weekly, count: 2);
      expect(
          courseTimesOccurrence(ended, null, DateTime.utc(2027, 5, 1, 9, 30))
              .toUtc(),
          DateTime.utc(2027, 3, 13, 8));
    });
  });

  group('courseTimesPickedOccurrence', () {
    final weekly = EventRecurrence(
      startsAt: DateTime.utc(2027, 3, 6, 8),
      freq: RecurrenceFreq.weekly,
      byday: const [Weekday.sa],
      timezone: 'UTC',
    );
    final next = DateTime.utc(2027, 3, 13, 8);
    final afterTheRun = DateTime.utc(2027, 3, 6, 9, 30);

    test("shows this morning's run when nothing is picked", () {
      expect(
          courseTimesPickedOccurrence(weekly, next, null, afterTheRun).toUtc(),
          DateTime.utc(2027, 3, 6, 8));
    });

    test("shows this morning's run while the pick is still the next "
        'occurrence, however it is spelled', () {
      expect(
          courseTimesPickedOccurrence(
                  weekly, next, next.toLocal(), afterTheRun)
              .toUtc(),
          DateTime.utc(2027, 3, 6, 8));
    });

    test('keeps an occurrence the reader picked', () {
      expect(
          courseTimesPickedOccurrence(
              weekly, next, DateTime.utc(2027, 3, 20, 8), afterTheRun),
          DateTime.utc(2027, 3, 20, 8));
    });

    test('is the next occurrence a day after the run', () {
      expect(
          courseTimesPickedOccurrence(
              weekly, next, null, DateTime.utc(2027, 3, 7, 9, 30)),
          next);
    });
  });
}
