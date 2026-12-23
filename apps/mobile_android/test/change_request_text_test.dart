import 'dart:ui' show Locale;

import 'package:api_client/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/change_request_text.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));

ChangeRequest _edit(Map<String, dynamic> before, Map<String, dynamic>? after,
        {String action = 'edit'}) =>
    ChangeRequest(
      id: 'r',
      itemKind: 'gym_workout',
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
      _text({'title': 'a'}, null),
      _text(const {}, const {}),
      changeText(_l10n, 'en', _edit({'title': 'a'}, {'title': 'b'}, action: 'merge')),
    ]) {
      expect(t.partial, isTrue);
    }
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
}
