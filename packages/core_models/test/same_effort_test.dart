import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

void main() {
  final seven = DateTime.utc(2026, 4, 9, 7);
  bool same(Duration later, double metres, {double held = 5000}) =>
      isSameEffort(seven, held, seven.add(later), metres);

  test('180 seconds apart is one effort, 181 is not', () {
    expect(same(const Duration(seconds: 180), 5000), isTrue);
    expect(same(const Duration(seconds: -180), 5000), isTrue);
    expect(same(const Duration(seconds: 181), 5000), isFalse);
  });

  test('5% is taken of the longer of the two', () {
    expect(same(Duration.zero, 9500, held: 10000), isTrue);
    expect(same(Duration.zero, 9499, held: 10000), isFalse);
    expect(same(Duration.zero, 10000, held: 9500), isTrue);
  });

  test('a run with no distance matches nothing', () {
    expect(same(Duration.zero, 0, held: 0), isFalse);
    expect(same(Duration.zero, 5000, held: 0), isFalse);
  });

  test('answers the case table web and the servers replay', () {
    final cases = (jsonDecode(
            File('../../fixtures/strava_other_upload_cases.json')
                .readAsStringSync())
        as Map<String, dynamic>)['cross_provider_cases'] as List;
    expect(cases.length, greaterThanOrEqualTo(14));
    DateTime at(dynamic r) => seven.add(Duration(seconds: r['start_s'] as int));
    double metres(dynamic r) => (r['distance_m'] as num).toDouble();
    for (final c in cases) {
      final candidate = c['candidate'];
      expect(
          (c['held'] as List).any((h) =>
              isSameEffort(at(h), metres(h), at(candidate), metres(candidate))),
          c['same_run'],
          reason: c['name'] as String);
    }
  });

  test('isStoredCopy answers the case table web and the servers replay', () {
    final cases = (jsonDecode(
            File('../../fixtures/strava_other_upload_cases.json')
                .readAsStringSync())
        as Map<String, dynamic>)['stored_copy_cases'] as List;
    expect(cases.length, greaterThanOrEqualTo(23));
    TimedEffort effort(dynamic r) => (
          startedAt: seven.add(Duration(seconds: r['start_s'] as int)),
          distanceMetres: (r['distance_m'] as num).toDouble(),
          duration: Duration(seconds: r['duration_s'] as int),
        );
    for (final c in cases) {
      expect(
          (c['held'] as List)
              .any((h) => isStoredCopy(effort(c['candidate']), effort(h))),
          c['stored_copy'],
          reason: c['name'] as String);
    }
  });

  test('a start in another zone is the same instant', () {
    expect(isSameEffort(seven, 5000, seven.toLocal(), 5000), isTrue);
  });

  test('a deleted run is known by its second, or by its start and distance',
      () {
    const lasted = Duration(minutes: 30);
    final run = (startedAt: seven, distanceMetres: 5000.0, duration: lasted);
    bool deleted(Duration later, double? metres) => isDeletedEffort(run, (
          startedAt: seven.add(later),
          distanceMetres: metres,
          duration: lasted,
        ));
    expect(deleted(const Duration(milliseconds: 900), 9000), isTrue);
    expect(deleted(const Duration(milliseconds: 900), null), isTrue);
    expect(deleted(const Duration(seconds: 1), null), isFalse);
    expect(deleted(const Duration(seconds: 180), 5200), isTrue);
    expect(deleted(const Duration(seconds: 180), 5300), isFalse);
    expect(deleted(const Duration(seconds: 181), 5000), isFalse);
    expect(
        isDeletedEffort(
            run, (startedAt: null, distanceMetres: 5000, duration: lasted)),
        isFalse);
  });

  test('isDeletedEffort answers the case table web replays', () {
    final cases = (jsonDecode(
            File('../../fixtures/strava_other_upload_cases.json')
                .readAsStringSync())
        as Map<String, dynamic>)['deleted_run_cases'] as List;
    expect(cases.length, greaterThanOrEqualTo(15));
    DateTime at(dynamic r) => seven.add(Duration(seconds: r['start_s'] as int));
    for (final c in cases) {
      final run = c['candidate'];
      final deleted = c['deleted'];
      final lasted = deleted['duration_s'] as int?;
      expect(
          isDeletedEffort((
            startedAt: at(run),
            distanceMetres: (run['distance_m'] as num).toDouble(),
            duration: Duration(seconds: run['duration_s'] as int),
          ), (
            startedAt: at(deleted),
            distanceMetres: (deleted['distance_m'] as num?)?.toDouble(),
            duration: lasted == null ? null : Duration(seconds: lasted),
          )),
          c['deleted_run'],
          reason: c['name'] as String);
    }
  });
}
