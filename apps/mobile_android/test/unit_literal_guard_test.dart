// Source-scan guard: a distance, climb, height or speed on a screen follows
// the runner's km / miles setting, so its unit comes from `UnitFormat`,
// `HeightFormat` or a string with a {unit} placeholder. The route builder's
// pill, the Routes distance filter, the roadbook's leg climb and the live
// treadmill speed each printed a fixed metric unit for a runner on miles.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Files that may spell a unit out, and why.
const _allowed = <String, String>{
  'lib/screens/plan_new_screen.dart': 'race names: 50 km, 100 mi',
  'lib/screens/progress_screen.dart': 'record distances by name',
  'lib/screens/run_detail_screen.dart': 'record distances by name',
  'lib/screens/routine_detail_screen.dart': 'gym machine distance, in metres',
  'lib/screens/routine_public_library_screen.dart':
      'gym machine distance, in metres',
  'lib/screens/settings_preferences_screen.dart':
      'split interval, with a list per unit',
  'lib/screens/settings_body_metrics_screen.dart':
      'height field suffixes, one set per unit',
  'lib/screens/sim_watch_screen.dart': 'local-backend debug screen',
  'lib/widgets/race_predictor_card.dart': 'fallback name for a race distance',
  'lib/widgets/workout_execution_band.dart': 'branches on the unit itself',
  'lib/widgets/elevation_chart.dart': 'measures label height, never drawn',
};

/// Catalogue strings whose unit is fixed on purpose.
const _allowedKeys = <String>{
  'gymVolumeShort',
  'gymDistanceValue',
  'privacyZonesRadiusMeters',
  'privacyZonesRaisedToFloor',
  'segmentsPanelRouteHint',
};

/// A unit written after a number or an interpolation, or opening a literal
/// that follows one, inside single quotes.
final _literal = RegExp(
    r"'[^'\n]*(?:\}|\$\w+|\d)[\s ]?(?:km/h|km|mi|cm|mph|m)(?![\w/])[^'\n]*'");

/// A duration such as `'${h}h ${m}m'` writes minutes, not metres.
final _minutes = RegExp(r"\$\{\w+\}h|\$\{m\}m|\$\{\w*[mM]in\}m|\$mm-");

void main() {
  test('screens take distance, climb and speed units from UnitFormat', () {
    final found = <String>[];
    final stale = {..._allowed.keys};
    for (final dir in ['lib/screens', 'lib/widgets']) {
      for (final f in Directory(dir).listSync(recursive: true)) {
        if (f is! File || !f.path.endsWith('.dart')) continue;
        final lines = f.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (line.trimLeft().startsWith('//')) continue;
          if (!_literal.hasMatch(line) || _minutes.hasMatch(line)) continue;
          if (_allowed.containsKey(f.path)) {
            stale.remove(f.path);
          } else {
            found.add('${f.path}:${i + 1}: ${line.trim()}');
          }
        }
      }
    }
    expect(found, isEmpty,
        reason: 'Format it with UnitFormat or HeightFormat so a runner on '
            'miles sees their own unit.');
    stale.remove('lib/screens/settings_body_metrics_screen.dart');
    expect(stale, isEmpty, reason: 'These no longer need the exemption.');
  });

  test('no catalogue string puts a fixed unit after a value', () {
    final arb = jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync())
        as Map<String, dynamic>;
    final unit = RegExp(r'\}\s?(?:km/h|km|mi|cm|ft|mph|m|kg|lbs)\b(?! ago)');
    final found = [
      for (final e in arb.entries)
        if (!e.key.startsWith('@') &&
            !_allowedKeys.contains(e.key) &&
            unit.hasMatch(e.value as String))
          '${e.key}: ${e.value}',
    ];
    expect(found, isEmpty,
        reason: 'Pass the value already formatted, or take a {unit}.');
  });
}
