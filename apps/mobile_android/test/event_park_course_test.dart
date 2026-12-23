import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_android/event_park_course.dart';
import 'package:mobile_android/recurrence.dart';

const _segment = {'name': 'Lake Loop 5 km', 'distance_m': 5012.4};
const _park = {
  'name': 'Pocahontas State Park',
  'slug': 'pocahontas',
  'region_code': 'US-VA',
};
const _embed = <String, dynamic>{
  'id': 'c1',
  'slug': 'lake-loop-5k',
  'status': 'open',
  'season_reopens_on': null,
  'global_segments': _segment,
  'parks': _park,
};

Map<String, dynamic> _row(Map<String, dynamic> over) => {
      'effort_id': 'e1',
      'run_id': 'r1',
      'user_id': 'u1',
      'started_at': '2027-03-06T08:01:00+00:00',
      'time_seconds': 1500,
      ...over,
    };

EventRecurrence _event({
  RecurrenceFreq? freq,
  List<Weekday>? byday,
  int? count,
}) =>
    EventRecurrence(
      startsAt: DateTime.utc(2027, 3, 6, 8),
      timezone: 'UTC',
      freq: freq,
      byday: byday,
      count: count,
    );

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
        {
          ..._embed,
          'global_segments': [_segment],
          'parks': [_park],
        }
      ]);
      expect(c?.name, 'Lake Loop 5 km');
      expect(c?.parkSlug, 'pocahontas');
    });

    test('is null for an event naming no course', () {
      expect(parseEventParkCourse(null), isNull);
      expect(parseEventParkCourse(const <Object?>[]), isNull);
    });

    test('is null when row security hides the park or the segment', () {
      expect(parseEventParkCourse({..._embed, 'parks': null}), isNull);
      expect(parseEventParkCourse({..._embed, 'global_segments': null}), isNull);
    });

    test('keeps a course with no usable length', () {
      final c = parseEventParkCourse({
        ..._embed,
        'global_segments': {'name': 'Lake Loop 5 km', 'distance_m': null},
      });
      expect(c, isNotNull);
      expect(c!.distanceM, isNull);
      expect(
        parseEventParkCourse({
          ..._embed,
          'global_segments': {'name': 'x', 'distance_m': 0},
        })!
            .distanceM,
        isNull,
      );
    });
  });

  group('eventCourseClosure', () {
    test('says nothing for an open course', () {
      expect(eventCourseClosure(status: 'open', seasonReopensOn: null), isNull);
      expect(
          eventCourseClosure(status: 'open', seasonReopensOn: '2027-04-01'),
          isNull);
    });

    test('names a closed course', () {
      final c = eventCourseClosure(status: 'closed', seasonReopensOn: null)!;
      expect(c.kind, EventCourseClosureKind.closed);
      expect(c.reopens, isNull);
    });

    test('names a seasonal closure with its reopening day', () {
      final c =
          eventCourseClosure(status: 'seasonal', seasonReopensOn: '2027-04-01')!;
      expect(c.kind, EventCourseClosureKind.seasonal);
      expect(c.reopens, DateTime(2027, 4, 1));
    });

    test('names a seasonal closure with no usable day', () {
      final none = eventCourseClosure(status: 'seasonal', seasonReopensOn: null)!;
      expect(none.kind, EventCourseClosureKind.seasonal);
      expect(none.reopens, isNull);
      final soon =
          eventCourseClosure(status: 'seasonal', seasonReopensOn: 'soon')!;
      expect(soon.kind, EventCourseClosureKind.seasonal);
      expect(soon.reopens, isNull);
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
    test('orders fastest first, earlier start first on a tie', () {
      final times = eventCourseTimesFromRows([
        _row({'effort_id': 'e1', 'user_id': 'u1', 'time_seconds': 1500}),
        _row({'effort_id': 'e2', 'user_id': 'u2', 'time_seconds': 1320.5}),
        _row({
          'effort_id': 'e3',
          'user_id': 'u3',
          'time_seconds': 1500,
          'started_at': '2027-03-06T07:59:00+00:00',
        }),
      ]);
      expect([for (final t in times) t.effortId], ['e2', 'e3', 'e1']);
      final first = times.first;
      expect(first.runId, 'r1');
      expect(first.userId, 'u2');
      expect(first.startedAt.isAtSameMomentAs(DateTime.utc(2027, 3, 6, 8, 1)),
          isTrue);
      expect(first.seconds, 1320.5);
    });

    test('keeps one line per runner, the fastest', () {
      final times = eventCourseTimesFromRows([
        _row({'effort_id': 'slow', 'time_seconds': 1600}),
        _row({'effort_id': 'fast', 'time_seconds': 1400}),
      ]);
      expect([for (final t in times) t.effortId], ['fast']);
    });

    test('drops malformed rows', () {
      expect(
        eventCourseTimesFromRows([
          null,
          _row({'run_id': null}),
          _row({'time_seconds': null}),
          _row({'time_seconds': 0}),
          _row({'time_seconds': 'abc'}),
          _row({'user_id': ''}),
        ]),
        isEmpty,
      );
    });

    test('is empty for no rows', () {
      expect(eventCourseTimesFromRows(null), isEmpty);
      expect(eventCourseTimesFromRows(const []), isEmpty);
    });
  });

  group('courseTimesOccurrence', () {
    final start = DateTime.utc(2027, 3, 6, 8);

    test('is the next occurrence before the run', () {
      expect(
        courseTimesOccurrence(_event(), start, DateTime.utc(2027, 3, 5, 12))
            .isAtSameMomentAs(start),
        isTrue,
      );
    });

    test('is the one-off that started today, though nothing is next', () {
      expect(
        courseTimesOccurrence(_event(), null, DateTime.utc(2027, 3, 6, 10))
            .isAtSameMomentAs(start),
        isTrue,
      );
    });

    test('stays on a one-off long after it', () {
      expect(
        courseTimesOccurrence(_event(), null, DateTime.utc(2027, 6, 1, 10))
            .isAtSameMomentAs(start),
        isTrue,
      );
    });

    test('keeps this week on a series for a day, then moves to next week', () {
      final weekly =
          _event(freq: RecurrenceFreq.weekly, byday: const [Weekday.sa]);
      final next = DateTime.utc(2027, 3, 13, 8);
      expect(
        courseTimesOccurrence(weekly, next, DateTime.utc(2027, 3, 6, 9, 30))
            .isAtSameMomentAs(start),
        isTrue,
      );
      expect(
        courseTimesOccurrence(weekly, next, DateTime.utc(2027, 3, 7, 9, 30))
            .isAtSameMomentAs(next),
        isTrue,
      );
    });

    test('is the last occurrence of a series that has ended', () {
      final ended = _event(
          freq: RecurrenceFreq.weekly, byday: const [Weekday.sa], count: 2);
      expect(
        courseTimesOccurrence(ended, null, DateTime.utc(2027, 5, 1, 9, 30))
            .isAtSameMomentAs(DateTime.utc(2027, 3, 13, 8)),
        isTrue,
      );
    });
  });

  group('courseTimesPickedOccurrence', () {
    final weekly =
        _event(freq: RecurrenceFreq.weekly, byday: const [Weekday.sa]);
    final thisMorning = DateTime.utc(2027, 3, 6, 8);
    final next = DateTime.utc(2027, 3, 13, 8);
    final afterTheRun = DateTime.utc(2027, 3, 6, 9, 30);

    test("shows this morning's run when nothing is picked", () {
      expect(
        courseTimesPickedOccurrence(weekly, next, null, afterTheRun)
            .isAtSameMomentAs(thisMorning),
        isTrue,
      );
    });

    test(
        "shows this morning's run while the pick is still the next occurrence, however it is spelled",
        () {
      expect(
        courseTimesPickedOccurrence(
                weekly, next, DateTime.parse('2027-03-13T09:00:00+01:00'), afterTheRun)
            .isAtSameMomentAs(thisMorning),
        isTrue,
      );
    });

    test('keeps an occurrence the reader picked', () {
      final picked = DateTime.utc(2027, 3, 20, 8);
      expect(
        courseTimesPickedOccurrence(weekly, next, picked, afterTheRun)
            .isAtSameMomentAs(picked),
        isTrue,
      );
    });

    test('is the next occurrence a day after the run', () {
      expect(
        courseTimesPickedOccurrence(
                weekly, next, null, DateTime.utc(2027, 3, 7, 9, 30))
            .isAtSameMomentAs(next),
        isTrue,
      );
    });
  });
}
