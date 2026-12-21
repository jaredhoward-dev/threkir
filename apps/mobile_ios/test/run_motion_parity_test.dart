import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/run_stats.dart';

// The job worker stores moving time and splits (decisions § 3123) from the
// web helper's output in this fixture; the phone shows them from its own
// twin, so the twin must agree with the same file.
void main() {
  final fixture = File('../job_worker/internal/testdata/run_motion_parity.json');
  final cases = (jsonDecode(fixture.readAsStringSync())['cases'] as List)
      .cast<Map<String, dynamic>>();

  test('the fixture is there', () => expect(cases.length, greaterThanOrEqualTo(6)));

  for (final c in cases) {
    test('moving time and splits match the stored figures: ${c['name']}', () {
      final track = ApiClient.decodeTrackBlob(
          gzip.encode(utf8.encode(jsonEncode(c['track']))));
      final source = RunSource.values.firstWhere((s) => s.name == c['source']);
      final total = splitAxisTotalMetres(source, (c['distance_m'] as num?)?.toDouble());
      final expected = c['expected'] as Map<String, dynamic>;

      final moving = expected['moving_time_s'] as int?;
      if (moving != null) {
        expect(movingTimeOf(track).inMilliseconds / 1000, closeTo(moving, 0.5));
      }

      for (final (key, tick) in [('splits_km', 1000.0), ('splits_mi', 1609.344)]) {
        // The phone's twin returns whole splits; the run screen adds the
        // part-split after them itself.
        final want = (expected[key] as List)
            .cast<Map<String, dynamic>>()
            .where((s) => s['distance_m'] == tick.round())
            .toList();
        final startedAt = track.firstWhere((w) => w.timestamp != null,
            orElse: () => track.first).timestamp ?? DateTime.utc(2026);
        final got = computeSplitDurations(track, tick, startedAt, totalDistanceMetres: total);
        expect(got.length, want.length, reason: key);
        for (var i = 0; i < got.length; i++) {
          expect(got[i].elevationMetres, want[i]['elevation_m'], reason: '$key ${i + 1} elevation');
          final pace = got[i].duration.inMilliseconds / 1000 / (tick / 1000);
          expect(pace, closeTo((want[i]['pace_s_per_km'] as num).toDouble(), 0.5),
              reason: '$key ${i + 1} pace');
        }
      }
    });
  }
}
