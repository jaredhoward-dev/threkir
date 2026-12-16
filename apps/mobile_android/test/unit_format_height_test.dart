import 'package:core_models/core_models.dart' show DistanceUnit;
import 'package:flutter_test/flutter_test.dart';
import '../lib/column_limits.dart';
import '../lib/preferences.dart';

void main() {
  const key = 'user_profiles.height_cm';

  test('height reads in cm beside km, and in feet and inches beside miles', () {
    expect(HeightFormat.format(178, DistanceUnit.km), '178 cm');
    expect(HeightFormat.format(178, DistanceUnit.mi), '5 ft 10 in');
    // 182.8 cm is 71.97 in: the inches carry rather than reading "5 ft 12 in".
    expect(HeightFormat.format(182.8, DistanceUnit.mi), '6 ft 0 in');
  });

  test('every height inside the stated range is one the column takes', () {
    final b = HeightFormat.boundsIn(DistanceUnit.mi);
    expect(b, (min: '1 ft 8 in', max: '9 ft 10 in'));
    expect(withinColumnLimit(key, HeightFormat.toCm(1, 8)), isTrue);
    expect(withinColumnLimit(key, HeightFormat.toCm(9, 10)), isTrue);
    expect(withinColumnLimit(key, HeightFormat.toCm(1, 7)), isFalse);
    expect(withinColumnLimit(key, HeightFormat.toCm(9, 11)), isFalse);
  });

  test('a belt speed and a typed distance convert with the unit', () {
    expect(UnitFormat.speedFromKmh(9.5, DistanceUnit.km), '9.5 km/h');
    expect(UnitFormat.speedFromKmh(9.5, DistanceUnit.mi), '5.9 mph');
    expect(UnitFormat.distanceToMetres(10, DistanceUnit.km), 10000);
    expect(UnitFormat.distanceToMetres(13.1, DistanceUnit.mi).round(), 21082);
  });
}
