import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/water_move.dart';

Future<SharedPreferences> _prefs(Map<String, Object> init) {
  SharedPreferences.setMockInitialValues(init);
  return SharedPreferences.getInstance();
}

void main() {
  group('water_move (web twin water_move.ts)', () {
    test("deviceWaterFor reads only this account's counts and pads their days", () {
      final got = deviceWaterFor('u1', {
        'water_ml_u1_2026-1-5': 750,
        'water_ml_u1_2026-12-21': 2000,
        'water_ml_u2_2026-1-5': 500,
        'water_ml_anon_2026-1-5': 250,
        'theme': 'dark',
      });
      expect(got.days, {'2026-01-05': 750, '2026-12-21': 2000});
      expect(got.keys, ['water_ml_u1_2026-1-5', 'water_ml_u1_2026-12-21']);
    });

    test('deviceWaterFor drops zero, unreadable and impossible days but still clears their keys', () {
      final got = deviceWaterFor('u1', {
        'water_ml_u1_2026-1-6': 0,
        'water_ml_u1_2026-1-7': double.nan,
        'water_ml_u1_2026-2-30': 500,
        'water_ml_u1_2026-1-8': null,
        'water_ml_u1_2026-1-9': 99999,
      });
      expect(got.days, {'2026-01-09': 20000});
      expect(got.keys, hasLength(5));
    });

    test('counts an older build writes after the first move are moved too', () async {
      final prefs = await _prefs({'water_ml_u1_2026-12-20': 500, 'water_moved_u1': true, 'theme': 'dark'});
      final sent = <Map<String, int>>[];
      Future<void> importDays(Map<String, int> days) async => sent.add(days);
      await moveDeviceWater(prefs, 'u1', importDays);
      await prefs.setInt('water_ml_u1_2026-12-21', 250);
      await moveDeviceWater(prefs, 'u1', importDays);
      await moveDeviceWater(prefs, 'u1', importDays);
      expect(sent, [
        {'2026-12-20': 500},
        {'2026-12-21': 250},
      ]);
      expect(prefs.getKeys(), {'water_moved_u1', 'theme'});
    });

    test('a failed import keeps every count for the next read', () async {
      final prefs = await _prefs({'water_ml_u1_2026-12-20': 500});
      await expectLater(moveDeviceWater(prefs, 'u1', (_) => Future.error(StateError('offline'))), throwsStateError);
      expect(prefs.getInt('water_ml_u1_2026-12-20'), 500);
    });

    test('a count rewritten while the import was out is kept', () async {
      final prefs = await _prefs({'water_ml_u1_2026-12-20': 500, 'water_ml_u1_2026-12-21': 250});
      await moveDeviceWater(prefs, 'u1', (_) => prefs.setInt('water_ml_u1_2026-12-21', 500));
      expect(prefs.getKeys(), {'water_ml_u1_2026-12-21'});
      expect(prefs.getInt('water_ml_u1_2026-12-21'), 500);
    });
  });
}
