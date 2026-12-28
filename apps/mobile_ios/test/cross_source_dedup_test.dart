// Persona-hunt Round 2 finding Intermediate #3 — fuzzy time +
// distance dedup at import time so a Garmin run that syncs into
// both Strava AND Health Connect doesn't land as two rows.

import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/cross_source_dedup.dart';

Run _run({
  required RunSource source,
  required DateTime startedAt,
  required double distanceM,
}) =>
    Run(
      id: 'r-${source.name}-${startedAt.toIso8601String()}',
      startedAt: startedAt,
      duration: const Duration(minutes: 30),
      distanceMetres: distanceM,
      track: const [],
      source: source,
    );

void main() {
  group('isCrossSourceDuplicate', () {
    final existing = [
      _run(
        source: RunSource.strava,
        startedAt: DateTime.utc(2026, 4, 15, 7),
        distanceM: 10000,
      ),
    ];

    test('exact same time + distance from a different source → duplicate', () {
      final hc = _run(
        source: RunSource.healthconnect,
        startedAt: DateTime.utc(2026, 4, 15, 7),
        distanceM: 10000,
      );
      expect(isCrossSourceDuplicate(hc, existing), isTrue);
    });

    test('±2 min start time + ±2% distance → still duplicate', () {
      final hc = _run(
        source: RunSource.healthconnect,
        startedAt: DateTime.utc(2026, 4, 15, 7, 2),
        distanceM: 10200,
      );
      expect(isCrossSourceDuplicate(hc, existing), isTrue);
    });

    test('±10 min start time → NOT a duplicate (outside window)', () {
      final hc = _run(
        source: RunSource.healthconnect,
        startedAt: DateTime.utc(2026, 4, 15, 7, 10),
        distanceM: 10000,
      );
      expect(isCrossSourceDuplicate(hc, existing), isFalse);
    });

    test('start within the 180 s canonical window → duplicate', () {
      // 2 min 59 s — inside the 180 s twin tolerance.
      final hc = _run(
        source: RunSource.healthconnect,
        startedAt: DateTime.utc(2026, 4, 15, 7, 2, 59),
        distanceM: 10000,
      );
      expect(isCrossSourceDuplicate(hc, existing), isTrue);
    });

    test('start beyond the 180 s window → NOT a duplicate (twin parity)', () {
      // 4 min — beyond the 180 s tolerance; the old 5-min window would have
      // wrongly deduped it. Pins lockstep with the web / Go / Deno twins.
      final hc = _run(
        source: RunSource.healthconnect,
        startedAt: DateTime.utc(2026, 4, 15, 7, 4),
        distanceM: 10000,
      );
      expect(isCrossSourceDuplicate(hc, existing), isFalse);
    });

    test('distance fraction is against the LARGER of the two (twin parity)', () {
      // Candidate is 4% longer than the existing run: |Δ|/max = 400/10400 ≈
      // 3.85% ≤ 5% → duplicate (the canonical max-denominator rule).
      final hc = _run(
        source: RunSource.healthconnect,
        startedAt: DateTime.utc(2026, 4, 15, 7),
        distanceM: 10400,
      );
      expect(isCrossSourceDuplicate(hc, existing), isTrue);
    });

    test('±10% distance → NOT a duplicate (outside fraction)', () {
      final hc = _run(
        source: RunSource.healthconnect,
        startedAt: DateTime.utc(2026, 4, 15, 7),
        distanceM: 11000,
      );
      expect(isCrossSourceDuplicate(hc, existing), isFalse);
    });

    test('two Health Connect rows for the same run ARE compared', () {
      // Health Connect is an aggregator: Garmin Connect and Samsung Health can
      // each write the same physical run into it. Both arrive tagged
      // `healthconnect` with DIFFERENT record uuids, so the external_id index
      // never sees them as the same row — skipping the comparison doubled the
      // runner's mileage, PRs and heatmap.
      final fromHealthConnect = [
        _run(
          source: RunSource.healthconnect,
          startedAt: DateTime.utc(2026, 4, 15, 7),
          distanceM: 10000,
        ),
      ];
      final secondWriter = _run(
        source: RunSource.healthconnect,
        startedAt: DateTime.utc(2026, 4, 15, 7, 0, 30),
        distanceM: 10120,
      );
      expect(isCrossSourceDuplicate(secondWriter, fromHealthConnect), isTrue);
    });

    test('HealthKit is an aggregator too', () {
      final fromHealthKit = [
        _run(
          source: RunSource.healthkit,
          startedAt: DateTime.utc(2026, 4, 15, 7),
          distanceM: 10000,
        ),
      ];
      final other = _run(
        source: RunSource.healthkit,
        startedAt: DateTime.utc(2026, 4, 15, 7, 1),
        distanceM: 10100,
      );
      expect(isCrossSourceDuplicate(other, fromHealthKit), isTrue);
    });

    test('two genuinely separate aggregator runs are still both kept', () {
      // Widening the comparison must not suppress a real second run: these
      // are two hours apart, so neither axis matches.
      final morning = [
        _run(
          source: RunSource.healthconnect,
          startedAt: DateTime.utc(2026, 4, 15, 7),
          distanceM: 10000,
        ),
      ];
      final evening = _run(
        source: RunSource.healthconnect,
        startedAt: DateTime.utc(2026, 4, 15, 18),
        distanceM: 10000,
      );
      expect(isCrossSourceDuplicate(evening, morning), isFalse);
    });

    test('same source → NEVER a cross-source duplicate (DB unique guards it)',
        () {
      final dupStrava = _run(
        source: RunSource.strava,
        startedAt: DateTime.utc(2026, 4, 15, 7),
        distanceM: 10000,
      );
      expect(isCrossSourceDuplicate(dupStrava, existing), isFalse,
          reason: 'same-source dedup is the per-source external_id ' +
              'partial unique index, not this helper');
    });

    test('zero-distance existing run is ignored to avoid false matches', () {
      final zero = [
        _run(
          source: RunSource.strava,
          startedAt: DateTime.utc(2026, 4, 15, 7),
          distanceM: 0,
        ),
      ];
      final hc = _run(
        source: RunSource.healthconnect,
        startedAt: DateTime.utc(2026, 4, 15, 7),
        distanceM: 10000,
      );
      expect(isCrossSourceDuplicate(hc, zero), isFalse);
    });

    group('short laps', () {
      final seven = DateTime.utc(2026, 4, 15, 7);
      Run lap(RunSource source, int startS, int seconds) => Run(
            id: '$source-$startS',
            startedAt: seven.add(Duration(seconds: startS)),
            duration: Duration(seconds: seconds),
            distanceMetres: 300,
            track: const [],
            source: source,
          );

      for (final (held, incoming) in [
        (RunSource.strava, RunSource.healthconnect),
        (RunSource.strava, RunSource.healthkit),
        (RunSource.garmin, RunSource.app),
        (RunSource.healthconnect, RunSource.healthconnect),
      ]) {
        test('$incoming against $held: the next lap is a run of its own, a '
            'copy is not', () {
          for (final (startS, seconds, heldSeconds, same) in [
            (90, 60, 60, false),
            (-90, 60, 60, false),
            (60, 60, 60, false),
            (59, 60, 60, true),
            (5, 58, 60, true),
            // Neither start and distance nor an unknown end tells them apart.
            (90, 60, 0, true),
            (-90, 0, 60, true),
          ]) {
            expect(
                isCrossSourceDuplicate(lap(incoming, startS, seconds),
                    [lap(held, 0, heldSeconds)]),
                same,
                reason: '$startS s, $seconds s against $heldSeconds s');
          }
        });
      }

      test('the second distance does not bring a finished lap back', () {
        expect(
            isCrossSourceDuplicate(
                lap(RunSource.healthconnect, 90, 60), [
              lap(RunSource.strava, 0, 60),
            ],
                alsoDistanceMetres: 301),
            isFalse);
      });
    });

    test('empty existing → never a duplicate', () {
      final hc = _run(
        source: RunSource.healthconnect,
        startedAt: DateTime.utc(2026, 4, 15, 7),
        distanceM: 10000,
      );
      expect(isCrossSourceDuplicate(hc, const []), isFalse);
    });
  });

  group('withoutAggregatorCopies', () {
    Run health(String id, DateTime startedAt, double metres,
            {List<Waypoint> track = const [],
            RunSource source = RunSource.healthconnect}) =>
        Run(
          id: id,
          startedAt: startedAt,
          duration: const Duration(minutes: 30),
          distanceMetres: metres,
          track: track,
          source: source,
        );
    final seven = DateTime.utc(2026, 4, 15, 7);

    test('two copies of one run in the same read leave one', () {
      final out = withoutAggregatorCopies([
        health('a', seven, 10000),
        health('b', seven.add(const Duration(seconds: 30)), 10120),
      ]);
      expect([for (final r in out.kept) r.id], ['a']);
      expect(out.dropped, 1);
      expect(out.hadCopies, {'a'});
    });

    test('the copy with a map is the one kept, in the first one\'s place', () {
      final out = withoutAggregatorCopies([
        health('bare', seven, 10000),
        health('other', seven.add(const Duration(days: 1)), 5000),
        health('mapped', seven.add(const Duration(seconds: 5)), 10050,
            track: [Waypoint(lat: 1, lng: 1), Waypoint(lat: 1, lng: 1.001)]),
      ]);
      expect([for (final r in out.kept) r.id], ['mapped', 'other']);
      expect(out.dropped, 1);
      expect(out.hadCopies, {'mapped'});
    });

    test('with no map on either, the copy whose route is withheld is kept',
        () {
      for (final rows in [
        [
          health('bare', seven, 10000),
          health('withheld', seven.add(const Duration(seconds: 5)), 10050),
        ],
        [
          health('withheld', seven, 10050),
          health('bare', seven.add(const Duration(seconds: 5)), 10000),
        ],
      ]) {
        final out = withoutAggregatorCopies(rows,
            routeWithheld: (run) => run.id == 'withheld');
        expect([for (final r in out.kept) r.id], ['withheld']);
        expect(out.dropped, 1);
      }
    });

    test('a map already read beats a route still withheld', () {
      final out = withoutAggregatorCopies([
        health('withheld', seven, 10000),
        health('mapped', seven.add(const Duration(seconds: 5)), 10050,
            track: [Waypoint(lat: 1, lng: 1), Waypoint(lat: 1, lng: 1.001)]),
      ], routeWithheld: (run) => run.id == 'withheld');
      expect([for (final r in out.kept) r.id], ['mapped']);
    });

    test('the kept copy takes the steps of the one left out, never over its own',
        () {
      Run stepped(String id, int? steps, {int second = 0}) => Run(
            id: id,
            startedAt: seven.add(Duration(seconds: second)),
            duration: const Duration(minutes: 30),
            distanceMetres: 10000,
            track: const [],
            source: RunSource.healthconnect,
            metadata: {
              'title': id,
              if (steps != null) MetadataKeys.steps: steps,
            },
          );
      final taken = withoutAggregatorCopies(
          [stepped('a', null), stepped('b', 9000, second: 5)]);
      expect(taken.kept.single.id, 'a');
      expect(taken.kept.single.metadata,
          {'title': 'a', MetadataKeys.steps: 9000});

      final own = withoutAggregatorCopies(
          [stepped('a', 8000), stepped('b', 9000, second: 5)]);
      expect(own.kept.single.metadata?[MetadataKeys.steps], 8000);

      final swapped = withoutAggregatorCopies(
          [stepped('a', 9000), stepped('b', null, second: 5)],
          routeWithheld: (run) => run.id == 'b');
      expect(swapped.kept.single.id, 'b');
      expect(swapped.kept.single.metadata?[MetadataKeys.steps], 9000);
    });

    test('the copy kept takes the average heart rate it lacks, never '
        'replacing its own', () {
      Run hr(String id, double? bpm, {int second = 0}) => Run(
            id: id,
            startedAt: seven.add(Duration(seconds: second)),
            duration: const Duration(minutes: 30),
            distanceMetres: 10000,
            track: const [],
            source: RunSource.healthconnect,
            metadata: {if (bpm != null) MetadataKeys.avgBpm: bpm},
          );
      final taken =
          withoutAggregatorCopies([hr('a', null), hr('b', 151, second: 5)]);
      expect(taken.kept.single.id, 'a');
      expect(taken.kept.single.metadata?[MetadataKeys.avgBpm], 151);

      final own =
          withoutAggregatorCopies([hr('a', 148), hr('b', 151, second: 5)]);
      expect(own.kept.single.metadata?[MetadataKeys.avgBpm], 148);

      final neither =
          withoutAggregatorCopies([hr('a', null), hr('b', null, second: 5)]);
      expect(neither.kept.single.metadata?.containsKey(MetadataKeys.avgBpm),
          isFalse);
    });

    test('two runs on one morning are both kept', () {
      final out = withoutAggregatorCopies([
        health('warm-up', seven, 2000),
        health('race', seven.add(const Duration(minutes: 20)), 10000),
        health('same-start-longer', seven, 3000),
      ]);
      expect(out.kept, hasLength(3));
      expect(out.dropped, 0);
    });

    test('repeats of a track session, each its own row, are all kept', () {
      Run rep(String id, int startSecond) => Run(
            id: id,
            startedAt: seven.add(Duration(seconds: startSecond)),
            duration: const Duration(seconds: 90),
            distanceMetres: 400,
            track: const [],
            source: RunSource.healthconnect,
          );
      final out = withoutAggregatorCopies(
          [rep('rep-1', 0), rep('rep-2', 150), rep('rep-3', 300)]);
      expect(out.kept, hasLength(3));
      expect(out.dropped, 0);
    });

    test('HealthKit copies collapse too, and never across the two stores', () {
      final out = withoutAggregatorCopies([
        health('hk-1', seven, 10000, source: RunSource.healthkit),
        health('hk-2', seven, 10000, source: RunSource.healthkit),
        health('hc-1', seven, 10000),
      ]);
      expect([for (final r in out.kept) r.id], ['hk-1', 'hc-1']);
      expect(out.dropped, 1);
    });

    test('rows from a file or another service pass through untouched', () {
      final rows = [
        health('csv-1', seven, 10000, source: RunSource.app),
        health('csv-2', seven, 10000, source: RunSource.app),
        health('strava-1', seven, 10000, source: RunSource.strava),
        health('strava-2', seven, 10000, source: RunSource.strava),
      ];
      final out = withoutAggregatorCopies(rows);
      expect(out.kept, rows);
      expect(out.dropped, 0);
    });
  });

  group('alsoDistanceMetres', () {
    test('a run stored at its positions before #1387 is still the same run',
        () {
      // A web Garmin TCX import stored the hop-sum of its positions (3944 m
      // on the zig-zag start of the TCX fixture); the same run imported now
      // reads 3714 m, its device total, 5.8 % away.
      final start = DateTime.utc(2026, 4, 9, 11, 30);
      final existing = [
        _run(source: RunSource.garmin, startedAt: start, distanceM: 3944),
      ];
      final candidate =
          _run(source: RunSource.strava, startedAt: start, distanceM: 3714);
      expect(isCrossSourceDuplicate(candidate, existing), isFalse);
      expect(
          isCrossSourceDuplicate(candidate, existing, alsoDistanceMetres: 3944),
          isTrue);
      expect(
          isCrossSourceDuplicate(
              _run(
                  source: RunSource.strava,
                  startedAt: start.add(const Duration(hours: 1)),
                  distanceM: 3714),
              existing,
              alsoDistanceMetres: 3944),
          isFalse);
    });

    test('positionsMetres is the hop-sum of the raw positions', () {
      const mPerDeg = 6371000 * 3.141592653589793 / 180;
      final track = [
        for (var i = 0; i <= 10; i++)
          Waypoint(lat: 0, lng: i * 100 / mPerDeg, smoothedLat: 1, smoothedLng: 1),
      ];
      expect(positionsMetres(track), closeTo(1000, 1e-6));
      expect(positionsMetres(const []), 0);
    });
  });

  group('KnownEfforts', () {
    final seven = DateTime.utc(2026, 4, 15, 7);
    TimedEffort rep(int startSecond, {int seconds = 90, double metres = 400}) =>
        (
          startedAt: seven.add(Duration(seconds: startSecond)),
          distanceMetres: metres,
          duration: Duration(seconds: seconds),
        );

    test('a run from the same provider is the same run only when under way '
        'at the same moment', () {
      final known = KnownEfforts(const [], sameSource: [rep(0)]);
      expect(
          known.contains(rep(150).startedAt, 400,
              duration: const Duration(seconds: 90)),
          isFalse);
      expect(
          known.contains(rep(20).startedAt, 405,
              duration: const Duration(seconds: 90)),
          isTrue);
      // The candidate started first and was still going when the other began.
      expect(
          known.contains(seven.subtract(const Duration(seconds: 30)), 400,
              duration: const Duration(seconds: 90)),
          isTrue);
      // With no duration of its own it overlaps only what started before it.
      expect(known.contains(seven.subtract(const Duration(seconds: 30)), 400),
          isFalse);
    });

    test('a run from another provider with no duration is told by its start '
        'and distance', () {
      final known = KnownEfforts([rep(0, seconds: 0)]);
      expect(
          known.contains(rep(150).startedAt, 400,
              duration: const Duration(seconds: 90)),
          isTrue);
      expect(known.contains(rep(150).startedAt, 800), isFalse);
    });

    test('against another provider, answers the case table every copy of the '
        'rule replays', () {
      final cases = (jsonDecode(
              File('../../fixtures/strava_other_upload_cases.json')
                  .readAsStringSync())
          as Map<String, dynamic>)['stored_copy_cases'] as List;
      expect(cases.length, greaterThanOrEqualTo(23));
      TimedEffort effort(dynamic r) => rep(r['start_s'] as int,
          seconds: r['duration_s'] as int,
          metres: (r['distance_m'] as num).toDouble());
      for (final c in cases) {
        final candidate = effort(c['candidate']);
        expect(
            KnownEfforts((c['held'] as List).map(effort)).contains(
                candidate.startedAt, candidate.distanceMetres,
                duration: candidate.duration),
            c['stored_copy'],
            reason: c['name'] as String);
      }
    });

    test('a run added from the same provider is found across the window '
        'boundary', () {
      final known = KnownEfforts(const []);
      final start = DateTime.utc(2026, 4, 15, 7, 2, 59);
      known.addFromSameSource(
          (startedAt: start, distanceMetres: 5000, duration: const Duration(minutes: 30)));
      expect(
          known.contains(start.add(const Duration(seconds: 5)), 5010,
              duration: const Duration(minutes: 30)),
          isTrue);
    });
  });
}
