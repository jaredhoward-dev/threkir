import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

Map<String, dynamic> _row([Map<String, dynamic> over = const {}]) => {
      'kind': 'club',
      'id': 'c1',
      'name': 'Richmond Road Runners',
      'lat': 37.5,
      'lng': -77.4,
      'distance_m': 1200.5,
      'starts_at': '2028-02-03T10:00:00Z',
      'details': {'park_region_code': 'us-va'},
      'search_radius_m': 5000.0,
      'widened': false,
      'fallback': false,
      ...over,
    };

void main() {
  group('HappeningNearRow.fromRow', () {
    test('reads every field of a full row', () {
      final r = HappeningNearRow.fromRow(_row());
      expect(r.kind, 'club');
      expect(r.id, 'c1');
      expect(r.name, 'Richmond Road Runners');
      expect(r.lat, 37.5);
      expect(r.lng, -77.4);
      expect(r.distanceM, 1200.5);
      expect(r.startsAt, DateTime.utc(2028, 2, 3, 10));
      expect(r.details, {'park_region_code': 'us-va'});
      expect(r.searchRadiusM, 5000.0);
      expect(r.widened, isFalse);
      expect(r.fallback, isFalse);
    });

    test('marks a fallback row from its kind when the fallback field is absent', () {
      final row = _row({'kind': 'fallback'})..remove('fallback');
      expect(HappeningNearRow.fromRow(row).fallback, isTrue);
    });

    test('marks a row fallback from the field alone when the kind is not fallback', () {
      expect(HappeningNearRow.fromRow(_row({'fallback': true})).fallback, isTrue);
    });

    test('treats an absent fallback field on a real kind as not fallback', () {
      final row = _row()..remove('fallback');
      expect(HappeningNearRow.fromRow(row).fallback, isFalse);
    });

    test('reads a null name as an empty string', () {
      expect(HappeningNearRow.fromRow(_row({'name': null})).name, '');
    });

    test('reads a non-string starts_at as null instead of throwing', () {
      expect(HappeningNearRow.fromRow(_row({'starts_at': 1700000000})).startsAt, isNull);
      expect(HappeningNearRow.fromRow(_row({'starts_at': null})).startsAt, isNull);
    });

    test('reads an unparseable starts_at string as null', () {
      expect(HappeningNearRow.fromRow(_row({'starts_at': 'soon'})).startsAt, isNull);
    });

    test('reads a non-map details as an empty map', () {
      expect(HappeningNearRow.fromRow(_row({'details': 'x'})).details, isEmpty);
      expect(HappeningNearRow.fromRow(_row({'details': <dynamic>[1]})).details, isEmpty);
      expect(HappeningNearRow.fromRow(_row({'details': null})).details, isEmpty);
    });

    test('widens integer distance_m and search_radius_m to doubles', () {
      final r = HappeningNearRow.fromRow(_row({'distance_m': 800, 'search_radius_m': 5000}));
      expect(r.distanceM, 800.0);
      expect(r.distanceM, isA<double>());
      expect(r.searchRadiusM, 5000.0);
      expect(r.searchRadiusM, isA<double>());
    });

    test('keeps null coordinates, distance and id for a fallback row', () {
      final r = HappeningNearRow.fromRow({
        'kind': 'fallback',
        'id': null,
        'name': null,
        'lat': null,
        'lng': null,
        'distance_m': null,
        'starts_at': null,
        'details': <String, dynamic>{},
        'search_radius_m': 50000,
        'widened': true,
      });
      expect(r.id, isNull);
      expect(r.lat, isNull);
      expect(r.distanceM, isNull);
      expect(r.widened, isTrue);
      expect(r.fallback, isTrue);
    });
  });
}
