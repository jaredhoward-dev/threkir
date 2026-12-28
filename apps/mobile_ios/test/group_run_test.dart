// Mirror of apps/web/src/lib/social/group_run.test.ts (the `group_run` parity
// pair): the same cases, in the same order.
import 'package:flutter_test/flutter_test.dart';

import '../lib/group_run.dart';

GroupRunDraft _draft({
  String title = 'Tuesday 5k',
  String weekday = 'TU',
  String time = '18:30',
  String place = 'Park gates',
  double? lat = 37.55,
  double? lng = -77.45,
  String? distance,
  String? paceMin,
  String? paceSec,
  bool ack = true,
}) =>
    GroupRunDraft(
      title: title,
      weekday: weekday,
      time: time,
      cadence: GroupRunCadence.weekly,
      place: place,
      lat: lat,
      lng: lng,
      distance: distance,
      paceMin: paceMin,
      paceSec: paceSec,
      ack: ack,
    );

void main() {
  test('eventPath — a posted run and an unknown club open the stable-id page; a club event its club page', () {
    expect(eventPath('e1', slug: 'host-abc', kind: 'host'), '/events/e1');
    expect(eventPath('e1', slug: 'host-abc', hostRun: true), '/events/e1');
    expect(eventPath('e1'), '/events/e1');
    expect(eventPath('e1', kind: 'club'), '/events/e1');
    expect(eventPath('e1', slug: 'rva-runners', kind: 'club'),
        '/clubs/rva-runners/events/e1');
    expect(eventPath('e1', slug: 'rva-runners'), '/clubs/rva-runners/events/e1');
  });

  test('groupRunCadence — a missing or unknown recurrence is a one-off', () {
    expect(groupRunCadence('weekly'), GroupRunCadence.weekly);
    expect(groupRunCadence('biweekly'), GroupRunCadence.biweekly);
    expect(groupRunCadence(null), GroupRunCadence.once);
    expect(groupRunCadence('monthly'), GroupRunCadence.once);
  });

  test('groupRunRefusal — every refusal the posting RPC and the run triggers raise has its own sentence', () {
    expect(groupRunRefusal(code: 'P0001', message: 'group_runs_disabled'),
        GroupRunRefusal.disabled);
    expect(groupRunRefusal(code: 'P0001', message: 'public_place_ack_required'),
        GroupRunRefusal.ack);
    expect(groupRunRefusal(code: 'P0001', message: 'group_run_limit_reached'),
        GroupRunRefusal.limit);
    expect(groupRunRefusal(code: '42501', message: 'host_run_public'),
        GroupRunRefusal.staysPublic);
    expect(
        groupRunRefusal(
            code: '22023', message: 'host_run_meeting_point_required'),
        GroupRunRefusal.placeRequired);
    expect(
        groupRunRefusal(
            code: '22023', message: 'post_group_run: display name required'),
        GroupRunRefusal.displayName);
    expect(
        groupRunRefusal(
            code: '22023', message: 'post_group_run: invalid weekday XX'),
        GroupRunRefusal.invalid);
    expect(groupRunRefusal(code: 'P0001', message: 'group_run_limit_reached'),
        GroupRunRefusal.limit);
  });

  test('groupRunRefusal — anything else is left to the generic copy, and a code inside a longer word is not a match', () {
    expect(groupRunRefusal(message: 'Failed host lookup'), isNull);
    expect(groupRunRefusal(code: '42501', message: 'permission denied'), isNull);
    expect(groupRunRefusal(code: 'P0001', message: 'host_run_public_extra'),
        isNull);
    expect(groupRunRefusal(code: '22023', message: 'invalid input'), isNull);
    expect(groupRunRefusal(), isNull);
  });

  test('groupRunDistanceMetres — converts the reader unit, blank is null, garbage is NaN', () {
    expect(groupRunDistanceMetres('5', 'km'), 5000);
    expect(groupRunDistanceMetres('3.1', 'mi'), (3.1 * 1609.344).roundToDouble());
    expect(groupRunDistanceMetres('5,5', 'km'), 5500);
    expect(groupRunDistanceMetres('', 'km'), isNull);
    expect(groupRunDistanceMetres(null, 'km'), isNull);
    expect(groupRunDistanceMetres('far', 'km')!.isNaN, isTrue);
  });

  test('groupRunPaceSecPerKm — stores seconds per kilometre whatever the reader unit', () {
    expect(groupRunPaceSecPerKm('6', '0', 'km'), 360);
    expect(groupRunPaceSecPerKm('5', '30', 'km'), 330);
    expect(groupRunPaceSecPerKm('9', '39', 'mi'), 359.77);
    expect(groupRunPaceSecPerKm(null, null, 'km'), isNull);
    expect(groupRunPaceSecPerKm('6', null, 'km'), 360);
    expect(groupRunPaceSecPerKm('6', '75', 'km')!.isNaN, isTrue);
    expect(groupRunPaceSecPerKm('0', '0', 'km')!.isNaN, isTrue);
    expect(groupRunPaceSecPerKm('5.5', '0', 'km')!.isNaN, isTrue);
  });

  test('groupRunFieldsFrom — an edit opens with the stored distance and pace in the reader unit', () {
    expect(groupRunFieldsFrom(5000, 360, 'km'),
        (distance: '5', paceMin: '6', paceSec: '0'));
    expect(groupRunFieldsFrom(4989, 300, 'mi'),
        (distance: '3.1', paceMin: '8', paceSec: '3'));
    expect(groupRunFieldsFrom(10000, null, 'mi'),
        (distance: '6.21', paceMin: null, paceSec: null));
    expect(groupRunFieldsFrom(null, null, 'km'),
        (distance: null, paceMin: null, paceSec: null));
    expect(groupRunFieldsFrom(null, 0, 'km'),
        (distance: null, paceMin: null, paceSec: null));
  });

  test('groupRunPaceSecPerKm — a pace typed per mile reads back as typed', () {
    expect(groupRunPaceSecPerKm('9', '0', 'mi'), 335.54);
    expect(groupRunFieldsFrom(null, groupRunPaceSecPerKm('9', '0', 'mi'), 'mi'),
        (distance: null, paceMin: '9', paceSec: '0'));
    expect(groupRunPaceSecPerKm('8', '2', 'mi'), 299.5);
    expect(groupRunFieldsFrom(null, groupRunPaceSecPerKm('8', '2', 'mi'), 'mi'),
        (distance: null, paceMin: '8', paceSec: '2'));
  });

  test('groupRunProblems — a complete draft has none', () {
    expect(groupRunProblems(_draft(), 'km'), isEmpty);
    expect(
        groupRunProblems(
            _draft(distance: '5', paceMin: '6', paceSec: '15'), 'km'),
        isEmpty);
  });

  test('groupRunProblems — names each missing or out-of-range field, in form order', () {
    expect(
      groupRunProblems(
          _draft(
              title: ' ',
              weekday: '',
              time: '25:00',
              place: '',
              lat: null,
              distance: '-1',
              paceSec: '90',
              ack: false),
          'km'),
      [
        GroupRunProblem.title,
        GroupRunProblem.weekday,
        GroupRunProblem.time,
        GroupRunProblem.place,
        GroupRunProblem.point,
        GroupRunProblem.distance,
        GroupRunProblem.pace,
        GroupRunProblem.ack,
      ],
    );
    expect(groupRunProblems(_draft(title: 'x' * 121), 'km'),
        [GroupRunProblem.title]);
    expect(groupRunProblems(_draft(place: 'x' * 81), 'km'),
        [GroupRunProblem.place]);
    expect(groupRunProblems(_draft(lat: 91), 'km'), [GroupRunProblem.point]);
    expect(groupRunProblems(_draft(distance: '600'), 'km'),
        [GroupRunProblem.distance]);
  });

  test('groupRunProblems — title and place are counted in code points', () {
    final runner = String.fromCharCode(0x1f3c3);
    expect(
        groupRunProblems(
            _draft(title: runner * 120, place: runner * 80), 'km'),
        isEmpty);
    expect(
        groupRunProblems(
            _draft(title: runner * 121, place: runner * 81), 'km'),
        [GroupRunProblem.title, GroupRunProblem.place]);
  });

  test('groupRunProblems — the edit form needs no tick', () {
    expect(groupRunProblems(_draft(ack: false), 'km', needAck: false), isEmpty);
  });

  test('nextGroupRunStart — the weekday ahead in the run zone, today when the time is still to come', () {
    // 2026-12-15 is a Tuesday. 12:00Z is 07:00 in New York.
    final now = DateTime.utc(2026, 12, 15, 12);
    expect(
        nextGroupRunStart('TU', '18:30', 'America/New_York', now: now)
            .toUtc()
            .toIso8601String(),
        '2026-12-15T23:30:00.000Z');
    expect(
        nextGroupRunStart('TU', '06:00', 'America/New_York', now: now)
            .toUtc()
            .toIso8601String(),
        '2026-12-22T11:00:00.000Z');
    expect(
        nextGroupRunStart('SA', '08:00', 'America/New_York', now: now)
            .toUtc()
            .toIso8601String(),
        '2026-12-19T13:00:00.000Z');
    expect(
        nextGroupRunStart('MO', '08:00', 'Europe/London', now: now)
            .toUtc()
            .toIso8601String(),
        '2026-12-21T08:00:00.000Z');
  });

  test('nextGroupRunStart — the day is the run zone day, not the UTC one', () {
    // 03:00Z on Wednesday is still Tuesday evening in Los Angeles.
    final now = DateTime.utc(2026, 12, 16, 3);
    expect(
        nextGroupRunStart('TU', '20:00', 'America/Los_Angeles', now: now)
            .toUtc()
            .toIso8601String(),
        '2026-12-16T04:00:00.000Z');
  });

  test('nextGroupRunStart — a time the spring-forward gap skips moves forward by the gap', () {
    // 2026-03-08 02:30 never happens in New York: clocks go 01:59 EST to 03:00 EDT.
    final now = DateTime.utc(2026, 3, 7, 12);
    expect(
        nextGroupRunStart('SU', '02:30', 'America/New_York', now: now)
            .toUtc()
            .toIso8601String(),
        '2026-03-08T07:30:00.000Z');
  });

  test('nextGroupRunStart — a time the fall-back overlap repeats takes the earlier instant', () {
    // 2026-11-01 01:30 happens twice in New York: 05:30Z (EDT), then 06:30Z (EST).
    final now = DateTime.utc(2026, 10, 31, 12);
    expect(
        nextGroupRunStart('SU', '01:30', 'America/New_York', now: now)
            .toUtc()
            .toIso8601String(),
        '2026-11-01T05:30:00.000Z');
  });

  test('groupRunWeekdayTime — reads the start on the run clock', () {
    final ny = groupRunWeekdayTime(
        DateTime.utc(2026, 12, 15, 23, 30), 'America/New_York');
    expect((ny.weekday, ny.time), ('TU', '18:30'));
    final la = groupRunWeekdayTime(
        DateTime.utc(2026, 12, 16, 4), 'America/Los_Angeles');
    expect((la.weekday, la.time), ('TU', '20:00'));
  });
}
