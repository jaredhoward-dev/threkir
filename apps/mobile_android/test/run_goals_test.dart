// ignore_for_file: avoid_relative_lib_imports
// Twin of apps/web/src/lib/training/run_goals.test.ts, case for case.
import 'package:api_client/api_client.dart' show SettingsKeys, SettingsService;
import 'package:flutter_test/flutter_test.dart';

import '../lib/goals.dart';
import '../lib/run_goals.dart';

Map<String, dynamic> _apply(
  Map<String, dynamic> bag,
  Map<String, dynamic> changes,
) => SettingsService.applyPrefsChanges(bag, changes);

Map<String, dynamic> _save(Map<String, dynamic> bag, RunGoal g) =>
    _apply(bag, goalSaveChanges(g, 'fresh'));

const _week = GoalPeriod.week;
const _month = GoalPeriod.month;

void main() {
  test('the stored keys', () {
    expect(kRunGoalsKey, 'run_goals');
    expect(kRunGoalsKey, SettingsKeys.runGoals);
    expect(kWeeklyGoalId, 'weekly');
  });

  test('goalsFromBag: the weekly distance goal comes from its one setting', () {
    final g = goalsFromBag({'weekly_mileage_goal_m': 40000}).single;
    expect((g.id, g.period, g.distanceMetres), ('weekly', _week, 40000.0));
    expect(goalsFromBag({}), isEmpty);
    expect(goalsFromBag({'weekly_mileage_goal_m': 0}), isEmpty);
  });

  test('goalsFromBag: the weekly entry adds its other targets and never a '
      'distance', () {
    final bag = <String, dynamic>{
      'weekly_mileage_goal_m': 40000,
      'run_goals': {
        'weekly': {
          'period': 'month',
          'title': 'Base',
          'run_count': 5,
          'distance_m': 99,
        },
      },
    };
    expect(goalsFromBag(bag).single.toJson(), {
      'id': 'weekly',
      'period': 'week',
      'title': 'Base',
      'distance_m': 40000.0,
      'run_count': 5.0,
    });
    expect(goalsFromBag({'run_goals': bag['run_goals']}).single.toJson(), {
      'id': 'weekly',
      'period': 'week',
      'title': 'Base',
      'run_count': 5.0,
    });
  });

  test('goalsFromBag: one order on every device: weekly distance, weeks, '
      'months, by id', () {
    final bag = <String, dynamic>{
      'run_goals': {
        'b': {'period': 'month', 'time_s': 36000},
        'z': {'period': 'week', 'pace_s_per_km': 300},
        'a': {'period': 'month', 'run_count': 12},
      },
      'weekly_mileage_goal_m': 30000,
    };
    expect(goalsFromBag(bag).map((g) => g.id), ['weekly', 'z', 'a', 'b']);
  });

  test('goalFromEntry: anything that is not a goal is skipped', () {
    for (final bad in <Object?>[
      null,
      5,
      <Object>[],
      <String, dynamic>{},
      {'period': 'year', 'run_count': 1},
      {'period': 'week'},
    ]) {
      expect(goalFromEntry('x', bad), isNull);
    }
    expect(
      goalFromEntry('x', {'period': 'week', 'run_count': -1, 'time_s': '60'}),
      isNull,
    );
    expect(
      goalsFromBag({
        'run_goals': ['not a map'],
      }),
      isEmpty,
    );
  });

  test('goalSaveChanges: the first weekly distance becomes the weekly distance '
      'goal', () {
    expect(
      _save(
        {},
        const RunGoal(
          id: 'g1',
          period: _week,
          distanceMetres: 30000.4,
          runCount: 4,
          title: 'Base',
        ),
      ),
      {
        'weekly_mileage_goal_m': 30000,
        'run_goals': {
          'weekly': {'period': 'week', 'title': 'Base', 'run_count': 4},
        },
      },
    );
  });

  test('goalSaveChanges: a second weekly distance is a goal of its own', () {
    expect(
      _save({
        'weekly_mileage_goal_m': 30000,
      }, const RunGoal(id: 'g2', period: _week, distanceMetres: 45000)),
      {
        'weekly_mileage_goal_m': 30000,
        'run_goals': {
          'g2': {'period': 'week', 'distance_m': 45000},
        },
      },
    );
  });

  test('goalSaveChanges: a change names only its own goal', () {
    expect(
      goalSaveChanges(
          const RunGoal(id: 'g2', period: _month, timeSeconds: 7200), 'fresh'),
      {
        'run_goals': {
          'g2': {'period': 'month', 'time_s': 7200},
        },
      },
    );
  });

  test('goalSaveChanges: editing the weekly distance goal writes the one '
      'setting', () {
    expect(
      _save({
        'weekly_mileage_goal_m': 30000,
        'run_goals': {
          'weekly': {'period': 'week', 'run_count': 4},
        },
      }, const RunGoal(id: 'weekly', period: _week, distanceMetres: 35000)),
      {'weekly_mileage_goal_m': 35000, 'run_goals': <String, dynamic>{}},
    );
  });

  test('goalSaveChanges: the weekly distance goal turned into another kind '
      'moves out', () {
    expect(
      _save({
        'weekly_mileage_goal_m': 30000,
      }, const RunGoal(id: 'weekly', period: _month, distanceMetres: 120000)),
      {
        'run_goals': {
          'fresh': {'period': 'month', 'distance_m': 120000},
        },
      },
    );
  });

  test('goalSaveChanges: a new weekly distance keeps the targets a cleared one '
      'left', () {
    expect(
      _save({
        'run_goals': {
          'weekly': {'period': 'week', 'run_count': 4},
        },
      }, const RunGoal(id: 'g1', period: _week, distanceMetres: 20000)),
      {
        'weekly_mileage_goal_m': 20000,
        'run_goals': {
          'fresh': {'period': 'week', 'run_count': 4},
        },
      },
    );
  });

  test("goalSaveChanges: whether a weekly goal is set is the server's call, "
      "not this copy's", () {
    const g = RunGoal(id: 'g1', period: _week, distanceMetres: 30000);
    final changes = goalSaveChanges(g, 'fresh');
    expect(changes.keys, ['new_weekly_goal']);
    expect(_apply({'weekly_mileage_goal_m': 45000}, changes), {
      'weekly_mileage_goal_m': 45000,
      'run_goals': {
        'g1': {'period': 'week', 'distance_m': 30000}
      },
    });
  });

  test('goalSaveChanges: a goal with no target is removed', () {
    expect(
      _save({
        'run_goals': {
          'g': {'period': 'week', 'run_count': 4},
        },
      }, const RunGoal(id: 'g', period: _week)),
      {'run_goals': <String, dynamic>{}},
    );
  });

  test('goalRemoveChanges: the weekly distance goal clears both settings', () {
    expect(
      _apply({
        'weekly_mileage_goal_m': 1,
        'run_goals': {
          'weekly': {'period': 'week', 'run_count': 4},
          'x': 1,
        },
      }, goalRemoveChanges('weekly')),
      {
        'run_goals': {'x': 1},
      },
    );
  });

  test('goalMigrationChanges: an unset weekly goal is filled, the rest keep '
      'their ids', () {
    expect(
      _apply({}, goalMigrationChanges(
        const [
          RunGoal(id: 'a', period: _week, distanceMetres: 30000, runCount: 4),
          RunGoal(id: 'b', period: _month, timeSeconds: 36000),
        ],
        {},
        weeklyIsCopy: true,
      )!),
      {
        'weekly_mileage_goal_m': 30000,
        'run_goals': {
          'weekly': {'period': 'week', 'run_count': 4},
          'b': {'period': 'month', 'time_s': 36000},
        },
      },
    );
  });

  test('goalMigrationChanges: the server figure wins over a stale copy, whose '
      'other targets stay', () {
    final bag = <String, dynamic>{'weekly_mileage_goal_m': 50000};
    expect(
      goalMigrationChanges(
        const [
          RunGoal(id: 'a', period: _week, distanceMetres: 30000, runCount: 4),
        ],
        bag,
        weeklyIsCopy: true,
      ),
      {
        'run_goals': {
          'weekly': {'period': 'week', 'run_count': 4},
        },
      },
    );
    expect(
      goalMigrationChanges(
        const [RunGoal(id: 'a', period: _week, distanceMetres: 30000)],
        bag,
        weeklyIsCopy: true,
      ),
      isNull,
    );
  });

  test('goalMigrationChanges: a figure that was never a copy is kept beside '
      'the server one', () {
    expect(
      goalMigrationChanges(
        const [RunGoal(id: 'a', period: _week, distanceMetres: 30000)],
        {'weekly_mileage_goal_m': 50000},
        weeklyIsCopy: false,
      ),
      {
        'run_goals': {
          'a': {'period': 'week', 'distance_m': 30000},
        },
      },
    );
  });

  test('goalMigrationChanges: a second weekly distance is never mistaken for '
      'the copy', () {
    expect(
      goalMigrationChanges(
        const [
          RunGoal(id: 'a', period: _week, distanceMetres: 50000),
          RunGoal(id: 'b', period: _week, distanceMetres: 70000),
        ],
        {'weekly_mileage_goal_m': 50000},
        weeklyIsCopy: true,
      ),
      {
        'run_goals': {
          'b': {'period': 'week', 'distance_m': 70000},
        },
      },
    );
  });

  test('goalMigrationChanges: a goal the server holds, by id or by targets, is '
      'left alone', () {
    expect(
      goalMigrationChanges(
        const [
          RunGoal(id: 'a', period: _month, runCount: 12),
          RunGoal(id: 'phone', period: _month, timeSeconds: 36000),
          RunGoal(id: 'empty', period: _week),
        ],
        {
          'run_goals': {
            'a': {'period': 'month', 'run_count': 20},
            'web': {'period': 'month', 'time_s': 36000},
          },
        },
        weeklyIsCopy: true,
      ),
      isNull,
    );
  });

  test('goalMigrationChanges: a copy of a figure cleared elsewhere since stays '
      'cleared', () {
    expect(
      goalMigrationChanges(const [
        RunGoal(id: 'a', period: _week, distanceMetres: 30000),
        RunGoal(id: 'b', period: _month, runCount: 12),
      ], {}, weeklyIsCopy: true, weeklyLastSeen: 30000),
      {
        'run_goals': {
          'b': {'period': 'month', 'run_count': 12}
        }
      },
    );
  });
}
