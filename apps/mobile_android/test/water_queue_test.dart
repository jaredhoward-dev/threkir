import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/water_queue.dart';

/// The Dart reader of `fixtures/water_queue_cases.json`; web's
/// `water_queue.test.ts` reads the same file.
void main() {
  final fixture = jsonDecode(
          File('../../fixtures/water_queue_cases.json').readAsStringSync())
      as Map<String, dynamic>;
  List<Map<String, dynamic>> cases(String group) =>
      (fixture[group] as List).cast<Map<String, dynamic>>();
  List<WaterTap> queue(Object? raw) => [
        for (final t in (raw as List).cast<Map<String, dynamic>>())
          WaterTap(
            id: t['id'] as String,
            day: t['day'] as String,
            deltaMl: t['delta_ml'] as int,
            at: t['at'] as String,
          ),
      ];
  List<Object?> json(List<WaterTap> q) => jsonDecode(jsonEncode(q)) as List;

  for (final c in cases('parse')) {
    test('parse: ${c['name']}', () {
      expect(json(parseWaterQueue(c['raw'] as String?)), c['queue']);
    });
  }
  for (final c in cases('remove')) {
    test('remove: ${c['name']}', () {
      expect(json(removeTap(queue(c['queue']), c['id'] as String)), c['left']);
    });
  }
  for (final c in cases('stale')) {
    test('stale: ${c['name']}', () {
      expect(json(dropStaleTaps(queue(c['queue']), c['now'] as String)),
          c['left']);
    });
  }
  for (final c in cases('shown')) {
    test('shown: ${c['name']}', () {
      expect(
          shownWaterMl(
              c['saved'] as int?, queue(c['queue']), c['day'] as String),
          c['ml']);
    });
  }
  for (final c in cases('refused')) {
    test('refused: ${c['code']}', () {
      expect(waterTapRefused(c['code'] as String?), c['refused']);
    });
  }
}
