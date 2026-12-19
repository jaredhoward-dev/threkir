import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

final _sports = ((jsonDecode(
        File('../../fixtures/strava_export_cases.json').readAsStringSync())
    as Map<String, dynamic>)['sports'] as List)
    .cast<Map<String, dynamic>>();

void main() {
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
