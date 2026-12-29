import 'dart:ui' show Locale;

import 'package:api_client/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/change_request_text.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));

ChangeRequest _edit(Map<String, dynamic> before, Map<String, dynamic>? after,
        {String action = 'edit', String kind = 'gym_workout'}) =>
    ChangeRequest(
      id: 'r',
      itemKind: kind,
      itemId: 'w',
      action: action,
      status: 'waiting',
      before: before,
      after: after,
    );

ChangeText _text(Map<String, dynamic> before, Map<String, dynamic>? after) =>
    changeText(_l10n, 'en', _edit(before, after));

/// `label: before > after`, one per line that differs.
List<String> _lines(ChangeText t) => [
      for (final l in t.lines)
        '${l.label}: ${l.before.join(' + ')} > ${l.after.join(' + ')}',
    ];

Map<String, dynamic> _food(String? id, String name,
        [Map<String, dynamic> more = const {}]) =>
    {'id': id, 'item_name': name, 'calories': 100, 'protein_g': null, ...more};

Map<String, dynamic> _s(String exercise, int? reps, num? kg,
        [Map<String, dynamic> more = const {}]) =>
    {'exercise': exercise, 'reps': reps, 'weight_kg': kg, ...more};

void main() {
  test('only the fields that differ, in words', () {
    final t = _text(
      {'title': 'Leg day', 'notes': null, 'duration_s': 2700},
      {'title': 'Leg day', 'notes': 'Felt good', 'duration_s': 3000},
    );
    expect(_lines(t), ['Length: 45 min > 50 min', 'Notes:  > Felt good']);
    expect(t.partial, isFalse);
  });

  test('a changed set names itself, and the others are left out', () {
    final t = _text(
      {
        'sets': [_s('Squat', 5, 100), _s('Squat', 5, 100), _s('Row', 8, 60)],
      },
      {
        'sets': [_s('Squat', 5, 100), _s('Squat', 6, 100), _s('Row', 8, 60)],
      },
    );
    expect(_lines(t), ['Squat, set 2: 5 × 100.0 kg > 6 × 100.0 kg']);
    expect(t.partial, isFalse);
  });

  test('taking out one set does not change every set after it', () {
    final t = _text(
      {
        'sets': [_s('Squat', 5, 60), _s('Squat', 5, 80), _s('Squat', 5, 100)],
      },
      {
        'sets': [_s('Squat', 5, 80), _s('Squat', 5, 100)],
      },
    );
    expect(_lines(t), ['Squat, set 1: 5 × 60.0 kg > ']);
  });

  test('a new exercise, one taken out, and a new order', () {
    expect(
      _lines(_text(
        {
          'sets': [_s('Squat', 5, 100)],
        },
        {
          'sets': [
            _s('Plank', null, null, {'duration_s': 90, 'rpe': 7.5}),
          ],
        },
      )),
      ['Squat: 5 × 100.0 kg > ', 'Plank:  > 90 s, RPE 7.5'],
    );
    expect(
      _lines(_text(
        {
          'sets': [_s('Squat', 5, 100), _s('Row', 8, 60)],
        },
        {
          'sets': [_s('Row', 8, 60), _s('Squat', 5, 100)],
        },
      )),
      ['Order of exercises: Squat + Row > Row + Squat'],
    );
  });

  test('a corrected run shows its distance, its time and its start', () async {
    await initializeDateFormatting();
    final r = _edit(
      {
        'distance_m': 3000,
        'duration_s': 1200,
        'started_at': '2027-01-05T07:00:00+00:00',
      },
      {
        'distance_m': 8000,
        'duration_s': 2700,
        'started_at': '2027-01-05T08:00:00+00:00',
      },
      kind: 'run',
    );
    final shown = changeText(_l10n, 'en', r);
    expect([for (final l in shown.lines) l.label],
        ['Date and time', 'Length', 'Distance']);
    expect(shown.lines.last.before, [formatDistanceForPref(3000)]);
    expect(shown.lines.last.after, [formatDistanceForPref(8000)]);
    expect(shown.partial, isFalse);
    final close = changeText(
      _l10n,
      'en',
      _edit({'distance_m': 5000}, {'distance_m': 5001}, kind: 'run'),
    );
    expect(close.lines, isEmpty);
    expect(close.partial, isTrue);
  });

  test('loads follow the unit the runner chose', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = Preferences();
    await prefs.init();
    await prefs.setWeightUnit(WeightUnit.lbs);
    registerActivePreferences(prefs);
    addTearDown(() => registerActivePreferences(Preferences()));
    expect(
      _lines(_text(
        {
          'sets': [_s('Squat', 5, 100)],
        },
        {
          'sets': [_s('Squat', 5, 102)],
        },
      )),
      ['Squat, set 1: 5 × 220.5 lbs > 5 × 224.9 lbs'],
    );
  });

  test('a setting shows by its own name with its value before and after', () {
    ChangeText setting(String name, Object? from, Object? to,
            {String? other}) =>
        changeText(
            _l10n,
            'en',
            _edit({'setting': name, 'value': from},
                {'setting': other ?? name, 'value': to},
                kind: 'setting'));
    expect(
        changeRequestKind(_l10n, _edit(const {}, const {}, kind: 'setting')),
        'Setting');
    final week = setting('week_start_day', null, 'sunday');
    expect(_lines(week), ['Week starts on: App default > Sunday']);
    expect(week.partial, isFalse);
    expect(_lines(setting('units_pace_format', 'min_per_km', 'mph')),
        ['Pace format: Minutes per km > mph']);
    expect(_lines(setting('preferred_unit', 'km', 'mi')),
        ['Distance unit: km, m > mi, ft']);
    expect(_lines(setting('weight_unit', 'lbs', null)),
        ['Weight unit: Pounds (lbs) > App default']);
    final unit = changeText(
        _l10n,
        'en',
        _edit({
          'setting': 'preferred_unit',
          'value': 'km',
          'units_pace_format': null
        }, {
          'setting': 'preferred_unit',
          'value': 'mi',
          'units_pace_format': 'min_per_mi'
        }, kind: 'setting'));
    expect(_lines(unit), [
      'Distance unit: km, m > mi, ft',
      'Pace format: App default > Minutes per mile',
    ]);
    expect(unit.partial, isFalse);
    final odd = changeText(
        _l10n,
        'en',
        _edit({
          'setting': 'week_start_day',
          'value': 'monday',
          'units_pace_format': 'kph'
        }, {
          'setting': 'week_start_day',
          'value': 'sunday',
          'units_pace_format': 'furlongs'
        }, kind: 'setting'));
    expect(odd.partial, isTrue,
        reason: 'a second change it cannot word is said to be there');
    for (final t in [
      setting('privacy_default', 'private', 'public'),
      setting('week_start_day', 'monday', 'saturday'),
      setting('week_start_day', 'monday', 7),
      setting('week_start_day', 'monday', 'kg', other: 'weight_unit'),
      setting('map_style', 'dark', 'streets'),
    ]) {
      expect(t.lines, isEmpty);
      expect(t.partial, isTrue, reason: 'what it cannot name is not guessed');
    }
  });

  test('a day of water shows as that day, in litres, and a day with none says so',
      () {
    final r = _edit({'day': '2026-12-22', 'water_ml': null},
        {'day': '2026-12-22', 'water_ml': 1893},
        kind: 'water_day');
    expect(changeRequestName(_l10n, r), 'Water');
    expect(changeRequestDate(r), DateTime(2026, 12, 22));
    expect(_lines(changeText(_l10n, 'en', r)),
        ['Total for the day:  > 1.893 L']);
    expect(_lines(_text({'water_ml': 3500}, {'water_ml': 0})),
        ['Total for the day: 3.5 L > 0 L']);
    expect(changeRequestDate(_edit({'day': 'soon'}, const {})), isNull);
  });

  test('a food entry shows its name, meal and amounts in words', () {
    final r = _edit({
      'item_name': 'Porridge',
      'meal_slot': 'breakfast',
      'calories': 300,
      'protein_g': 10,
      'sodium_mg': null,
      'is_estimate': false,
    }, {
      'item_name': 'Porridge with honey',
      'meal_slot': 'lunch',
      'calories': 420,
      'protein_g': null,
      'sodium_mg': 120,
      'is_estimate': true,
    }, kind: 'food');
    expect(changeRequestKind(_l10n, r), 'Food entry');
    final t = changeText(_l10n, 'en', r);
    expect(_lines(t), [
      'Name: Porridge > Porridge with honey',
      'Meal: Breakfast > Lunch',
      'Calories: 300 kcal > 420 kcal',
      'Protein: 10 g > ',
      'Sodium:  > 120 mg',
      'Estimate: No > Yes',
    ]);
    expect(t.partial, isFalse);
  });

  test('a run edit shows its title, notes, activity and did-not-finish in words',
      () {
    final r = _edit({
      'title': 'Morning run',
      'notes': null,
      'activity_type': 'run',
      'is_dnf': false,
    }, {
      'title': 'River loop',
      'notes': 'Cut short at the bridge',
      'activity_type': 'hike',
      'is_dnf': true,
    }, kind: 'run');
    expect(changeRequestKind(_l10n, r), 'Run');
    final t = changeText(_l10n, 'en', r);
    expect(_lines(t), [
      'Name: Morning run > River loop',
      'Notes:  > Cut short at the bridge',
      'Activity: Run > Trail run',
      'Did not finish: No > Yes',
    ]);
    expect(t.partial, isFalse);
    final only = changeText(
        _l10n,
        'en',
        _edit({'title': 'Same', 'notes': null},
            {'title': 'Same', 'notes': null},
            kind: 'run'));
    expect(_lines(only), ['Name: Same > No change', 'Notes:  > No change'],
        reason: 'a request that changes nothing still shows what was sent');
    expect(only.partial, isFalse);
    expect(
        _lines(changeText(
            _l10n,
            'en',
            _edit({'name': 'Same', 'servings': 1},
                {'name': 'Same', 'servings': 2},
                kind: 'saved_meal'))),
        ['Servings it makes: 1 > 2'],
        reason: 'which is a rule for runs only');
    expect(_lines(_text({'activity_type': 'run'}, {'activity_type': 'swim'})),
        ['Activity: Run > swim']);
    expect(_text({'is_public': false}, {'is_public': true}).partial, isTrue);
  });

  test('a saved meal shows its foods by what they are, a renamed one as one change',
      () {
    final t = _text(
      {
        'name': 'Oats',
        'meal_slot': 'breakfast',
        'per_serving': {'calories': 300, 'protein_g': 10.6, 'fat_g': null},
        'foods': [
          _food('a', 'Rolled oats', {'protein_g': 10.6}),
          _food('b', 'Gel', {'meal_slot': 'snack'}),
          _food('c', 'Honey'),
        ],
      },
      {
        'name': 'Big oats',
        'meal_slot': null,
        'per_serving': {'calories': 420, 'protein_g': 34.6, 'fat_g': null},
        'foods': [
          _food('b', 'Gel', {'meal_slot': 'snack'}),
          _food('a', 'Jumbo oats', {'protein_g': 12}),
          _food(null, 'Whey', {'protein_g': 24}),
        ],
      },
    );
    expect(_lines(t), [
      'Name: Oats > Big oats',
      'Meal: Breakfast > ',
      'One serving: 300 kcal + 10.6 g protein > 420 kcal + 34.6 g protein',
      'Rolled oats: Rolled oats + 100 kcal, 10.6 g protein > Jumbo oats + 100 kcal, 12 g protein',
      'Honey: 100 kcal > ',
      'Whey:  > 100 kcal, 24 g protein',
      'Order of foods: Rolled oats + Gel > Gel + Jumbo oats',
    ]);
    expect(t.partial, isFalse);
    expect(changeRequestKind(_l10n, _edit({}, {}, kind: 'saved_meal')),
        'Saved meal');
  });

  test('a recipe shows its servings and how much of each ingredient goes in',
      () {
    final t = _text(
      {
        'servings': 2,
        'foods': [
          _food('a', 'Mince', {'quantity': 1.5}),
          _food('b', 'Salt', {'quantity': 1, 'calories': null}),
        ],
      },
      {
        'servings': 4,
        'foods': [
          _food('a', 'Mince', {'quantity': 2}),
          _food('b', 'Salt', {'quantity': 3, 'calories': null}),
        ],
      },
    );
    expect(_lines(t), [
      'Servings it makes: 2 > 4',
      'Mince: 1.5 × (100 kcal) > 2 × (100 kcal)',
      'Salt: Nothing entered > 3 × (Nothing entered)',
    ]);
    expect(t.partial, isFalse);
    expect(changeRequestKind(_l10n, _edit({}, {}, kind: 'recipe')), 'Recipe');
    expect(changeRequestKind(_l10n, _edit({}, {}, kind: 'gym_routine')),
        'Gym routine');
  });

  test('what cannot be shown is said, never left out', () {
    final unknown = _text({'rest': 60}, {'rest': 90});
    expect(_lines(unknown), ['Another detail: 60 > 90']);
    expect(unknown.partial, isFalse);
    for (final t in [
      _text({'shape': <String, dynamic>{}}, {'shape': {'a': 1}}),
      _text({'sets': 'odd'}, {'sets': <dynamic>[]}),
      _text(
        {
          'sets': [_s('Squat', 5, 100, {'tempo': 1})],
        },
        {
          'sets': [_s('Squat', 5, 100, {'tempo': 2})],
        },
      ),
      _text({'foods': 'two'}, {'foods': <dynamic>[]}),
      _text({
        'foods': [_food('a', 'Egg', {'fiber_g': 1})],
      }, {
        'foods': [_food('a', 'Eggs')],
      }),
      _text({
        'foods': [_food('a', 'Egg', {'calories': 100.001})],
      }, {
        'foods': [_food('a', 'Egg', {'calories': 100.002})],
      }),
      _text({'per_serving': {'fiber_g': 1}}, {'per_serving': <String, dynamic>{}}),
      _text({'title': 'a'}, null),
      _text(const {}, const {}),
      changeText(_l10n, 'en', _edit({'title': 'a'}, {'title': 'b'}, action: 'merge')),
    ]) {
      expect(t.partial, isTrue);
    }
  });

  Map<String, dynamic> routineSet(int? reps, num? kg,
          [Map<String, dynamic> more = const {}]) =>
      {
        'set_type': 'working',
        'target_reps_min': reps,
        'target_reps_max': reps,
        'target_weight_kg': kg,
        'target_percent_1rm': null,
        'target_rpe': null,
        'rest_s': null,
        'target_duration_s': null,
        'target_distance_m': null,
        ...more,
      };
  Map<String, dynamic> exercise(String name, List<Map<String, dynamic>> sets,
          {String? notes, String modality = 'weight_reps'}) =>
      {'exercise_name': name, 'modality': modality, 'notes': notes, 'sets': sets};

  test('a routine request shows a changed load and a removed exercise', () {
    final plank = exercise('Plank', [
      routineSet(null, null, {'target_duration_s': 60})
    ], modality: 'time');
    final t = changeText(
        _l10n,
        'en',
        _edit({
          'exercises': [
            exercise('Back squat', [routineSet(5, 80), routineSet(5, 85)]),
            exercise('Row', [routineSet(8, 40)]),
            plank,
          ]
        }, {
          'exercises': [
            exercise('Back squat', [routineSet(5, 80), routineSet(5, 90)]),
            plank,
          ]
        }, kind: 'gym_routine'));
    expect(_lines(t), [
      'Back squat, set 2: 5 × 85.0 kg > 5 × 90.0 kg',
      'Row: 8 × 40.0 kg > ',
    ]);
    expect(t.partial, isFalse);
  });

  test('an exercise a routine request adds shows its notes', () {
    final t = changeText(
        _l10n,
        'en',
        _edit({
          'exercises': [
            exercise('Row', [routineSet(8, 40)])
          ]
        }, {
          'exercises': [
            exercise('Row', [routineSet(8, 40)]),
            exercise('Push-up', [routineSet(10, null)],
                notes: 'Chest to the floor', modality: 'bodyweight_reps'),
          ]
        }, kind: 'gym_routine'));
    expect(_lines(t), [
      'Push-up:  > 10 reps',
      'Push-up, Notes:  > Chest to the floor',
    ]);
    expect(t.partial, isFalse);
  });

  test('a routine made in the app, with no top to a rep target, loses one set',
      () {
    Map<String, dynamic> typed(int reps, num kg) =>
        routineSet(reps, kg, {'target_reps_max': null});
    final t = changeText(
        _l10n,
        'en',
        _edit({
          'exercises': [
            exercise('Back squat', [typed(5, 80), typed(5, 85), typed(5, 90)])
          ]
        }, {
          'exercises': [
            exercise('Back squat', [routineSet(5, 80), routineSet(5, 90)])
          ]
        }, kind: 'gym_routine'));
    expect(_lines(t), ['Back squat, set 2: 5 × 85.0 kg > ']);
    expect(t.partial, isFalse);
  });

  test('a routine set says its range, percent, rest and a changed note', () {
    final t = changeText(
        _l10n,
        'en',
        _edit({
          'exercises': [
            exercise('Bench press', [routineSet(5, 60)],
                notes: 'Pause on the chest'),
          ]
        }, {
          'exercises': [
            exercise('Bench press', [
              routineSet(6, null, {
                'target_reps_max': 8,
                'target_percent_1rm': 80,
                'target_rpe': 8,
                'rest_s': 120,
                'set_type': 'amrap',
              })
            ], notes: 'Touch and go'),
            exercise('Sled push', [
              routineSet(null, null, {'target_distance_m': 40})
            ], modality: 'distance'),
            exercise('Push-up', [
              routineSet(6, null, {'target_reps_max': 10})
            ], modality: 'bodyweight_reps'),
          ]
        }, kind: 'gym_routine'));
    expect(_lines(t), [
      'Bench press, set 1: 5 × 60.0 kg > 6–8 × 80 % of 1RM, RPE 8, Rest (s) 120, AMRAP',
      'Sled push:  > 40 m',
      'Push-up:  > Target reps 6–10',
      'Bench press, Notes: Pause on the chest > Touch and go',
    ]);
    expect(t.partial, isFalse);
    final unknown = changeText(
        _l10n,
        'en',
        _edit({
          'exercises': [
            exercise('Row', [
              routineSet(8, 40, {'grip': 'wide'})
            ])
          ]
        }, {
          'exercises': [
            exercise('Row', [routineSet(8, 45)])
          ]
        }, kind: 'gym_routine'));
    expect(unknown.partial, isTrue);
    expect(
        changeText(_l10n, 'en',
                _edit({'exercises': 'x'}, {'exercises': []}, kind: 'gym_routine'))
            .partial,
        isTrue);
  });

  test('a routine request says a tempo and what an exercise is measured by',
      () {
    ChangeText routine(List<Map<String, dynamic>> before,
            List<Map<String, dynamic>> after) =>
        changeText(
            _l10n,
            'en',
            _edit({'exercises': before}, {'exercises': after},
                kind: 'gym_routine'));
    final tempo = routine([
      exercise('Row', [
        routineSet(8, 40, {'tempo': '3110'})
      ])
    ], [
      exercise('Row', [routineSet(8, 40)])
    ]);
    expect(_lines(tempo),
        ['Row, set 1: 8 × 40.0 kg, Tempo 3110 > 8 × 40.0 kg']);
    expect(tempo.partial, isFalse);
    final dip = exercise('Dip', [routineSet(8, null)]);
    final bodyweight =
        exercise('Dip', [routineSet(8, null)], modality: 'bodyweight_reps');
    final kind = routine([dip], [bodyweight]);
    expect(_lines(kind),
        ['Dip, Measured by: Weight × reps > Bodyweight reps']);
    expect(kind.partial, isFalse);
    final recased = routine([
      dip
    ], [
      exercise('dip', [routineSet(8, null)], modality: 'bodyweight_reps')
    ]);
    expect(_lines(recased).last,
        'Dip, Measured by: Weight × reps > Bodyweight reps',
        reason: 'the same lift spelled in another case is still that lift');
    final both = routine([
      exercise('Dip', [routineSet(8, 10)])
    ], [
      bodyweight
    ]);
    expect([for (final l in both.lines) l.label],
        ['Dip, set 1', 'Dip, Measured by']);
    final emptied = routine([dip, exercise('Row', [])], [bodyweight]);
    expect(emptied.partial, isTrue,
        reason: 'an exercise with no sets that goes away is not on any line');
    final more = exercise('Dip', [routineSet(10, null)]);
    expect(routine([dip, exercise('Row', [])], [more]).partial, isTrue,
        reason: 'nor when another exercise has a line of its own');
    expect(routine([dip], [more, exercise('Row', [])]).partial, isTrue,
        reason: 'nor one that is added');
  });

  test('a routine delete says how many logged workouts are kept', () {
    final held = deleteFacts(
        _l10n,
        'en',
        _edit({'title': 'Leg day', 'exercise_count': 4, 'workouts_kept': 3},
            null,
            action: 'delete', kind: 'gym_routine'));
    expect([for (final f in held.facts) '${f.label} ${f.value}'],
        ['Exercises 4', 'Logged workouts that are kept 3']);
    expect(held.partial, isFalse);
  });

  test(
      'a saved meal or recipe delete says its usual meal, its servings and the whole of one serving',
      () {
    const perServing = {
      'calories': 403.5,
      'protein_g': 10.6,
      'carbs_g': 79,
      'fat_g': null,
    };
    final meal = _edit({'meal_slot': 'breakfast', 'per_serving': perServing},
        null,
        action: 'delete', kind: 'saved_meal');
    final held = deleteFacts(_l10n, 'en', meal);
    expect([
      for (final f in held.facts) '${f.label}: ${f.value}'
    ], [
      'Meal: Breakfast',
      'One serving: 403.5 kcal, 10.6 g protein, 79 g carbs',
    ]);
    expect(held.partial, isFalse);
    expect(changeRequestKind(_l10n, meal), 'Saved meal');
    expect(changeRequestDate(meal), isNull);
    final recipe = deleteFacts(
        _l10n,
        'en',
        _edit({'meal_slot': null, 'servings': 2, 'per_serving': perServing},
            null,
            action: 'delete', kind: 'recipe'));
    expect([for (final f in recipe.facts) f.label],
        ['Servings it makes', 'One serving']);
    expect(recipe.partial, isFalse);
    expect(
        deleteFacts(
                _l10n,
                'en',
                _edit({'meal_slot': null, 'foods': <dynamic>[]}, null,
                    action: 'delete', kind: 'saved_meal'))
            .partial,
        isTrue);
  });

  test('a deleted item says what it held', () {
    final r = _edit({
      'title': 'Leg day',
      'started_at': '2027-01-05T08:00:00+00:00',
      'duration_s': 2700,
      'exercise_count': 4,
      'set_count': 12,
    }, null, action: 'delete');
    final held = deleteFacts(_l10n, 'en', r);
    expect([for (final f in held.facts) '${f.label} ${f.value}'],
        ['Length 45 min', 'Exercises 4', 'Sets 12']);
    expect(held.partial, isFalse);
    expect(changeRequestName(_l10n, r), 'Leg day');
    expect(changeRequestDate(r)!.toUtc(), DateTime.utc(2027, 1, 5, 8));
    expect(deleteFacts(_l10n, 'en', _edit(const {}, null)).partial, isTrue);
  });

  test('a run delete says how far it was and what goes with it', () {
    final r = _edit({
      'title': null,
      'started_at': '2027-01-05T08:00:00+00:00',
      'duration_s': 1800,
      'distance_m': 5000,
      'activity_type': 'run',
      'photo_count': 2,
      'comment_count': 1,
      'kudos_count': 3,
    }, null, action: 'delete', kind: 'run');
    final held = deleteFacts(_l10n, 'en', r);
    expect([
      for (final f in held.facts) '${f.label} ${f.value}'
    ], [
      'Length 30 min',
      'Distance ${formatDistanceForPref(5000)}',
      'Activity Run',
      'Photos 2',
      'Comments 1',
      'Kudos 3',
    ]);
    expect(held.partial, isFalse);
    final bare = deleteFacts(
        _l10n,
        'en',
        _edit({'title': null, 'duration_s': 1800, 'distance_m': 5000}, null,
            action: 'delete', kind: 'run'));
    expect([for (final f in bare.facts) f.label], ['Length', 'Distance']);
  });

  group('ending a plan', () {
    const days = {
      'status': 'active',
      'start_date': '2026-09-07',
      'end_date': '2026-11-29',
    };
    ChangeRequest end(Map<String, dynamic>? after,
            {String action = 'end', String kind = 'training_plan'}) =>
        _edit(days, after, action: action, kind: kind);

    test('is a training plan with its two days and how it would end', () {
      final r = end({'status': 'abandoned'});
      expect(changeRequestKind(_l10n, r), 'Training plan');
      final said = planEndText(r);
      expect(said.ending, 'abandoned');
      // zone-verbatim: a plan's day belongs to no zone.
      expect(said.start, DateTime(2026, 9, 7));
      expect(said.end, DateTime(2026, 11, 29));
      expect(planEndText(end({'status': 'completed'})).ending, 'completed');
      expect(changeRequestDate(r), isNull);
    });

    test('Approve is offered only when the row says how the plan would end',
        () {
      expect(canApproveChangeRequest(end({'status': 'abandoned'})), isTrue);
      for (final after in <Map<String, dynamic>?>[
        null,
        {},
        {'status': 'deleted'},
        {'status': null},
      ]) {
        expect(planEndText(end(after)).ending, isNull, reason: '$after');
        expect(canApproveChangeRequest(end(after)), isFalse, reason: '$after');
      }
      expect(planEndText(end({'status': 'abandoned'}, kind: 'run')).ending,
          isNull,
          reason: 'only a plan is ended');
      expect(
          planEndText(end({'status': 'abandoned'}, action: 'edit')).ending,
          isNull,
          reason: 'and only by an end');
      expect(canApproveChangeRequest(_edit({'title': 'a'}, {'title': 'b'})),
          isTrue);
      expect(
          canApproveChangeRequest(_edit({'title': 'a'}, null, action: 'delete')),
          isTrue);
    });
  });
}
