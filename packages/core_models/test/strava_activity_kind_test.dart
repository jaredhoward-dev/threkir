import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

final _sports = ((jsonDecode(
        File('../../fixtures/strava_export_cases.json').readAsStringSync())
    as Map<String, dynamic>)['sports'] as List)
    .cast<Map<String, dynamic>>();

final _indoor = ((jsonDecode(
        File('../../fixtures/strava_export_cases.json').readAsStringSync())
    as Map<String, dynamic>)['indoor'] as List)
    .cast<Map<String, dynamic>>();

void main() {
  test('an activity is indoor by the shared rule, whichever path brought it',
      () {
    expect(_indoor.length, greaterThan(20));
    for (final c in _indoor) {
      expect(
          stravaActivityIndoor(
              sport: c['sport'] as String,
              fileIndoor: c['file_indoor'] as bool?,
              trainer: c['trainer'] as bool?),
          c['indoor'],
          reason: '$c');
    }
  });

  test('a name that alone makes an activity indoor is a run name', () {
    final byName = _indoor.where((c) =>
        c['indoor'] == true && c['file_indoor'] != true && c['trainer'] != true);
    expect(byName.length, greaterThanOrEqualTo(12));
    for (final c in byName) {
      expect(classifyStravaActivity(c['sport'] as String).activityType, 'run',
          reason: '${c['sport']}');
    }
  });

  test('an absent signal is not indoor', () {
    expect(stravaActivityIndoor(sport: 'Run'), isFalse);
    expect(stravaActivityIndoor(sport: null), isFalse);
    expect(stravaActivityIndoor(sport: null, trainer: true), isTrue);
  });

  test('every Strava sport name, in every language, gets the shared answer',
      () {
    expect(_sports.length, greaterThan(500));
    for (final c in _sports) {
      final got = classifyStravaActivity(c['raw'] as String);
      expect((got.activityType, got.leftOut?.name),
          (c['activity_type'], c['left_out']),
          reason: '"${c['raw']}" (${c['from']})');
    }
  });

  test('the cases cover every kind that is left out', () {
    for (final kind in StravaLeftOutKind.values) {
      expect(_sports.any((c) => c['left_out'] == kind.name), isTrue,
          reason: kind.name);
    }
  });

  test('no type at all is left out, never a run', () {
    final got = classifyStravaActivity(null);
    expect(got.activityType, isNull);
    expect(got.leftOut, StravaLeftOutKind.other);
  });
}
