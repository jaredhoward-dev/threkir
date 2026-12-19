import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

final _fixture = jsonDecode(
        File('../../fixtures/strava_export_cases.json').readAsStringSync())
    as Map<String, dynamic>;

List<Map<String, dynamic>> _cases(String key) =>
    (_fixture[key] as List).cast<Map<String, dynamic>>();

List<List<String>> _rows(Map<String, dynamic> c) =>
    [for (final r in c['rows'] as List) (r as List).cast<String>()];

void main() {
  test('every header is found, and its rows read the same on web and the phone',
      () {
    expect(_cases('headers').length, greaterThan(10));
    for (final c in _cases('headers')) {
      final key = c['key'] as String;
      final rows = _rows(c);
      final header =
          readStravaExportHeader((c['header'] as List).cast<String>(), rows);
      expect(header.missing, c['missing'] ?? isEmpty, reason: key);
      final layout = header.layout;
      expect(layout == null, c['missing'] != null, reason: key);
      if (layout == null) continue;
      final expected = (c['expected'] as List).cast<Map<String, dynamic>>();
      for (var i = 0; i < rows.length; i++) {
        final r = readStravaExportRow(rows[i], layout);
        expect({
          'id': r.id,
          'started_at': r.startedAt?.toIso8601String(),
          'name': r.name,
          'type': r.type,
          'description': r.description,
          'private_note': r.privateNote,
          'gear': r.gear,
          'filename': r.filename,
          'media': r.media,
          'duration_s': r.durationS,
          'elapsed_s': r.elapsedS,
          'distance_m': r.distanceM,
          'elevation_gain_m': r.elevationGainM,
          'average_cadence': r.averageCadence,
          'average_heart_rate': r.averageHeartRate,
          'max_heart_rate': r.maxHeartRate,
        }, expected[i], reason: key);
      }
    }
  });

  test('every date shape reads as UTC, in any zone this runs in', () {
    for (final c in _cases('dates')) {
      final got = parseStravaExportDate(c['raw'] as String);
      expect(got?.toIso8601String(), c['utc'], reason: c['raw'] as String);
      expect(got?.isUtc ?? true, isTrue);
    }
  });

  test('every number reads the same, and what is not a number is null', () {
    for (final c in _cases('numbers')) {
      expect(
        parseStravaNumber(c['raw'] as String,
            decimalComma: c['decimal_comma'] as bool),
        c['value'],
        reason: c['raw'] as String,
      );
    }
  });

  test('a row keeps the text of a date it could not read, for the report', () {
    final header = readStravaExportHeader(const [
      'Activity ID',
      'Activity Date',
      'Activity Type',
      'Moving Time',
      'Distance',
      'Filename',
    ], const []);
    final row = readStravaExportRow(
        const ['1', 'yesterday', 'Run', '60', '1', ''], header.layout!);
    expect(row.rawDate, 'yesterday');
  });
}
