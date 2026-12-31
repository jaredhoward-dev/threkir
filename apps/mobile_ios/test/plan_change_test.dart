// ignore_for_file: avoid_relative_lib_imports
// Mirrors apps/web/src/lib/training/plan_change.test.ts case-for-case.
import 'package:flutter_test/flutter_test.dart';

import '../lib/plan_app_change.dart';
import '../lib/plan_change.dart';

const _rows = [
  PlanChangeWorkoutRow(
    id: 'w2',
    scheduledDate: '2027-11-17',
    kind: 'tempo',
    targetDistanceM: 8000,
    targetDurationSeconds: null,
    skipped: false,
  ),
  PlanChangeWorkoutRow(
    id: 'w1',
    scheduledDate: '2027-11-16',
    kind: 'easy',
    targetDistanceM: 10000,
    targetDurationSeconds: 3600,
    skipped: false,
  ),
  PlanChangeWorkoutRow(
    id: 'w3',
    scheduledDate: '2027-11-18',
    kind: 'rest',
    targetDistanceM: null,
    targetDurationSeconds: null,
    skipped: false,
  ),
];
const _weeks = [
  PlanChangeWeekRow(id: 'k1', weekIndex: 1, targetVolumeM: 30000),
  PlanChangeWeekRow(id: 'k0', weekIndex: 0, targetVolumeM: 28000),
];

void main() {
  test('the status vocabulary is the CHECK set, and anything else reads as unknown', () {
    expect(planChangeStatuses,
        ['pending', 'approved', 'declined', 'withdrawn', 'overridden']);
    for (final s in planChangeStatuses) {
      expect(parsePlanChangeStatus(s), s);
    }
    expect(parsePlanChangeStatus('applied'), isNull);
    expect(parsePlanChangeStatus(null), isNull);
  });

  test('only objects with a string id are changes', () {
    expect(parseChangeList(null), isEmpty);
    expect(parseChangeList({'id': 'x'}), isEmpty);
    expect(
      parseChangeList([
        {'id': 'a'},
        {'id': 3},
        null,
        ['id'],
        'id',
        {'id': 'b', 'skip': true},
      ]),
      [
        {'id': 'a'},
        {'id': 'b', 'skip': true},
      ],
    );
  });

  test('ids are listed in stored order', () {
    final ids = planChangeIds([
      {'id': 'w2'},
      {'id': 'w1'},
    ], [
      {'id': 'k0', 'target_volume_m': 1},
    ]);
    expect(ids.workoutIds, ['w2', 'w1']);
    expect(ids.weekIds, ['k0']);
  });

  test('a scaled workout keeps what the change does not name', () {
    final r = planChangeLines([
      {'id': 'w1', 'target_distance_m': 9000},
    ], const [], _rows, _weeks);
    expect(r.workouts, hasLength(1));
    expect(
      r.workouts[0].before,
      const PlanChangeWorkoutState(
        scheduledDate: '2027-11-16',
        kind: 'easy',
        distanceM: 10000,
        durationS: 3600,
        skipped: false,
      ),
    );
    expect(
      r.workouts[0].after,
      const PlanChangeWorkoutState(
        scheduledDate: '2027-11-16',
        kind: 'easy',
        distanceM: 9000,
        durationS: 3600,
        skipped: false,
      ),
    );
  });

  test('an ease to recovery, a move and a skip each land on their own line, sorted by the current day', () {
    final r = planChangeLines([
      {'id': 'w3', 'scheduled_date': '2027-11-19'},
      {
        'id': 'w2',
        'kind': 'recovery',
        'target_distance_m': 5000,
        'target_pace_sec_per_km': null,
      },
      {'id': 'w1', 'skip': true},
    ], const [], _rows, _weeks);
    expect([for (final l in r.workouts) l.workoutId], ['w1', 'w2', 'w3']);
    expect(r.workouts[0].after.skipped, isTrue);
    expect(r.workouts[1].after.kind, 'recovery');
    expect(r.workouts[1].after.distanceM, 5000);
    expect(r.workouts[2].after.scheduledDate, '2027-11-19');
    expect(r.unreadable, 0);
  });

  test('a malformed field keeps the current value rather than inventing one', () {
    final r = planChangeLines([
      {'id': 'w1', 'target_distance_m': 'lots', 'kind': 7, 'skip': 'yes'},
    ], const [], _rows, _weeks);
    expect(r.workouts[0].after, r.workouts[0].before);
  });

  test('an explicit null clears the target', () {
    final r = planChangeLines([
      {'id': 'w1', 'target_duration_seconds': null},
    ], const [], _rows, _weeks);
    expect(r.workouts[0].after.durationS, isNull);
  });

  test('week targets are listed by week, and unreadable rows are counted, not shown', () {
    final r = planChangeLines([
      {'id': 'gone', 'target_distance_m': 1},
    ], [
      {'id': 'k1', 'target_volume_m': 27000},
      {'id': 'k0', 'target_volume_m': 25200},
      {'id': 'k9', 'target_volume_m': 1},
    ], _rows, _weeks);
    expect(r.workouts, isEmpty);
    expect([for (final w in r.weeks) (w.weekId, w.weekIndex, w.beforeM, w.afterM)], [
      ('k0', 0, 28000, 25200),
      ('k1', 1, 30000, 27000),
    ]);
    expect(r.unreadable, 2);
  });

  const raceDay = {
    'scheduled_date': '2027-11-20',
    'kind': 'race',
    'target_distance_m': 5000,
    'target_duration_seconds': 1400,
    'race_name': 'Park 5K',
    'race_priority': 'B',
    'skipped_at': null,
  };

  test('a request with no race has no race lines', () {
    expect(planChangeRaceLines(null), isNull);
  });

  test('a goal time request reads as one goal change, its paces following', () {
    final r = planChangeRaceLines({
      'operation': {'op': 'set_goal_time', 'goal_time_s': 2700},
      'changes': [
        {'id': 'w1', 'before': raceDay, 'after': raceDay},
      ],
      'goal': {
        'distance_m': 10000,
        'recent_5k': false,
        'before': {'goal_time_seconds': 3000},
        'after': {'goal_time_seconds': 2700},
      },
      'fingerprint': 'x',
    })!;
    expect(r.goal!.beforeS, 3000);
    expect(r.goal!.afterS, 2700);
    expect(r.goal!.pacesFollow, isTrue);
    expect(r.lines, isEmpty);
    expect(r.unreadable, 0);
  });

  test('a race request reads as the race before and after, or added', () {
    final changed = planChangeRaceLines({
      'changes': [
        {
          'id': 'w1',
          'before': raceDay,
          'after': {...raceDay, 'race_name': 'Harbour 5K', 'race_priority': 'C'},
        },
      ],
      'goal': null,
    })!;
    expect(changed.unreadable, 0);
    expect(changed.lines.single.kind, PlanAppChangeKind.changed);
    expect(changed.lines.single.after.raceName, 'Harbour 5K');
    expect(changed.lines.single.after.racePriority, 'C');
    final added = planChangeRaceLines({
      'changes': [
        {'id': 'new:1', 'before': null, 'after': raceDay},
      ],
      'goal': null,
    })!;
    expect(added.lines.single.kind, PlanAppChangeKind.added);
  });

  test('a race request this version cannot read counts as unreadable', () {
    expect(planChangeRaceLines(<String, dynamic>{})!.unreadable, 1);
    expect(planChangeRaceLines('later')!.unreadable, 1);
    expect(
      planChangeRaceLines({
        'changes': <Object?>[],
        'goal': {'to': 2700},
      })!.unreadable,
      1,
    );
    expect(
      planChangeRaceLines({
        'changes': [
          {'id': 'w1', 'before': null, 'after': <String, dynamic>{}},
        ],
        'goal': null,
      })!.unreadable,
      1,
    );
  });

  test('each warning is read by its code and its days', () {
    final r = planChangeWarnings({
      'checked': true,
      'reasons': [
        {'code': 'week_load_high', 'week_start': '2027-11-15'},
        {'code': 'week_load_elevated', 'week_start': '2027-11-22'},
        {'code': 'race_week_load', 'week_start': '2027-11-29'},
        {'code': 'more_near_race', 'date': '2027-12-01'},
        {
          'code': 'hard_days_adjacent',
          'dates': ['2027-11-17', '2027-11-18'],
        },
        {'code': 'history_too_short'},
      ],
    });
    expect(r.checked, isTrue);
    expect(r.warnings, const [
      PlanChangeWarning('week_high', date: '2027-11-15'),
      PlanChangeWarning('week_elevated', date: '2027-11-22'),
      PlanChangeWarning('race_week', date: '2027-11-29'),
      PlanChangeWarning('near_race', date: '2027-12-01'),
      PlanChangeWarning('hard_days', date: '2027-11-17', second: '2027-11-18'),
      PlanChangeWarning('history_short'),
    ]);
  });

  test('a check with nothing to say is not the same as no check', () {
    final none = planChangeWarnings({'checked': true, 'reasons': <Object?>[]});
    expect(none.checked, isTrue);
    expect(none.warnings, isEmpty);
    for (final raw in [
      null,
      'x',
      <Object?>[],
      <String, dynamic>{},
      {'checked': false, 'reasons': <Object?>[]},
      {'checked': true},
      {'reasons': <Object?>[]},
    ]) {
      final r = planChangeWarnings(raw);
      expect(r.checked, isFalse);
      expect(r.warnings, isEmpty);
    }
  });

  test('a warning with no words here is still shown, once and last', () {
    final r = planChangeWarnings({
      'checked': true,
      'reasons': [
        {'code': 'new_one'},
        {'code': 'week_load_high'},
        null,
        {
          'code': 'hard_days_adjacent',
          'dates': ['2027-11-17'],
        },
        {'code': 'history_too_short'},
      ],
    });
    expect(r.checked, isTrue);
    expect(r.warnings, const [
      PlanChangeWarning('history_short'),
      PlanChangeWarning('other'),
    ]);
  });

  test('a check that left out done or past days says so', () {
    final r = planChangeWarnings(
        {'checked': true, 'left_out': true, 'reasons': <Object?>[]});
    expect((r.checked, r.leftOut, r.warnings.length), (true, true, 0));
    expect(
        planChangeWarnings(
            {'checked': false, 'left_out': true, 'reasons': <Object?>[]}).leftOut,
        isFalse);
  });
}
