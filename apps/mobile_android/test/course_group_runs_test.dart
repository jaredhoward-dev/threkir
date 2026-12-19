// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter_test/flutter_test.dart';

import '../lib/course_group_runs.dart';

final _now = DateTime.utc(2026, 12, 12, 12); // a Saturday

Map<String, dynamic> _row(Map<String, dynamic> over) => {
      'id': 'e1',
      'title': 'Saturday loop',
      'starts_at': '2026-12-14T18:00:00Z',
      'timezone': 'UTC',
      'recurrence_freq': null,
      'recurrence_byday': null,
      'recurrence_until': null,
      'recurrence_count': null,
      'park_course_id': 'course-a',
      'clubs': {
        'name': 'Riverside',
        'slug': 'riverside',
        'kind': 'club',
        'owner_id': 'owner-1',
      },
      ...over,
    };

const _host = {
  'name': 'Sam',
  'slug': 'host-abc123',
  'kind': 'host',
  'owner_id': 'sam',
};

void main() {
  test('lists runs soonest first, ties by id, across courses', () {
    final runs = upcomingCourseGroupRuns([
      _row({'id': 'late', 'starts_at': '2026-12-20T09:00:00Z'}),
      _row({
        'id': 'b',
        'starts_at': '2026-12-13T09:00:00Z',
        'park_course_id': 'course-b',
      }),
      _row({'id': 'a', 'starts_at': '2026-12-13T09:00:00Z'}),
    ], _now);
    expect([for (final r in runs) '${r.id}:${r.courseId}'],
        ['a:course-a', 'b:course-b', 'late:course-a']);
  });

  test('a one-off that has started is dropped; one starting now is kept', () {
    final runs = upcomingCourseGroupRuns([
      _row({'id': 'past', 'starts_at': '2026-12-12T11:59:59Z'}),
      _row({'id': 'now', 'starts_at': _now.toIso8601String()}),
    ], _now);
    expect([for (final r in runs) r.id], ['now']);
  });

  test('a weekly series is one row at its next occurrence', () {
    final runs = upcomingCourseGroupRuns([
      _row({
        'id': 'sat',
        'starts_at': '2025-12-06T13:00:00Z', // Saturday 08:00 New York
        'timezone': 'America/New_York',
        'recurrence_freq': 'weekly',
        'recurrence_byday': ['SA'],
      }),
    ], _now);
    expect(runs, hasLength(1));
    expect(runs.single.next.toUtc(), DateTime.utc(2026, 12, 12, 13));
    expect(runs.single.timezone, 'America/New_York');
  });

  test('a called-off occurrence is skipped', () {
    final runs = upcomingCourseGroupRuns([
      _row({
        'id': 'sat',
        'starts_at': '2025-12-06T13:00:00Z',
        'timezone': 'America/New_York',
        'recurrence_freq': 'weekly',
        'recurrence_byday': ['SA'],
      }),
    ], _now, cancelled: {
      'sat': [DateTime.utc(2026, 12, 12, 13)],
    });
    expect(runs.single.next.toUtc(), DateTime.utc(2026, 12, 19, 13));
  });

  test('a series past its until-date, and a called-off one-off, are dropped',
      () {
    final runs = upcomingCourseGroupRuns([
      _row({
        'id': 'ended',
        'starts_at': '2025-12-06T13:00:00Z',
        'recurrence_freq': 'weekly',
        'recurrence_byday': ['SA'],
        'recurrence_until': '2026-12-01T00:00:00Z',
      }),
      _row({'id': 'off', 'starts_at': '2026-12-14T18:00:00Z'}),
    ], _now, cancelled: {
      'off': [DateTime.utc(2026, 12, 14, 18)],
    });
    expect(runs, isEmpty);
  });

  test('a club event links its club page and names the club', () {
    final run = upcomingCourseGroupRuns([_row({'id': 'e9'})], _now).single;
    expect(run.path, '/clubs/riverside/events/e9');
    expect(run.hostName, 'Riverside');
    expect(run.hostRun, isFalse);
  });

  test('a posted run links its own page and names its host', () {
    final run = upcomingCourseGroupRuns([
      _row({
        'id': 'e9',
        'clubs': [_host],
      }),
    ], _now).single;
    expect(run.path, '/events/e9');
    expect(run.hostName, 'Sam');
    expect(run.hostRun, isTrue);
  });

  test('posted runs leave the list while the flag is off; club events stay',
      () {
    final runs = upcomingCourseGroupRuns([
      _row({'id': 'posted', 'clubs': _host}),
      _row({'id': 'club'}),
    ], _now, hostRunsShown: false);
    expect([for (final r in runs) r.id], ['club']);
  });

  test(
      'a posted run by a host the reader blocked is left out; a club event by '
      'the same owner is not', () {
    final runs = upcomingCourseGroupRuns([
      _row({'id': 'posted', 'clubs': _host}),
      _row({
        'id': 'club',
        'clubs': {
          'name': 'Hills',
          'slug': 'hills',
          'kind': 'club',
          'owner_id': 'sam',
        },
      }),
    ], _now, blockedHostIds: {'sam'});
    expect([for (final r in runs) r.id], ['club']);
  });

  test('a row with no course, no readable club, or a repeated id is dropped',
      () {
    final runs = upcomingCourseGroupRuns([
      _row({'id': 'nocourse', 'park_course_id': null}),
      _row({'id': 'noclub', 'clubs': null}),
      _row({'id': 'ok'}),
      _row({'id': 'ok'}),
    ], _now);
    expect([for (final r in runs) r.id], ['ok']);
  });

  test('the list is capped after sorting, so the cap keeps the soonest', () {
    final rows = [
      for (var i = 0; i < courseGroupRunsShown + 3; i++)
        _row({
          'id': 'e$i',
          'starts_at':
              _now.add(Duration(hours: 20 - i)).toIso8601String(),
        }),
    ];
    final runs = upcomingCourseGroupRuns(rows, _now);
    expect(runs, hasLength(courseGroupRunsShown));
    expect(runs.first.id, 'e${courseGroupRunsShown + 2}');
    expect(upcomingCourseGroupRuns(rows, _now, limit: 2), hasLength(2));
  });
}
