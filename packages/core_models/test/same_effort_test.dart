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

  test('a start in another zone is the same instant', () {
    expect(isSameEffort(seven, 5000, seven.toLocal(), 5000), isTrue);
  });

  test('a deleted run is known by its second, or by its start and distance',
      () {
    bool deleted(Duration later, double? metres) => isDeletedEffort(
        seven, 5000, (startedAt: seven.add(later), distanceMetres: metres));
    expect(deleted(const Duration(milliseconds: 900), 9000), isTrue);
    expect(deleted(const Duration(milliseconds: 900), null), isTrue);
    expect(deleted(const Duration(seconds: 1), null), isFalse);
    expect(deleted(const Duration(seconds: 180), 5200), isTrue);
    expect(deleted(const Duration(seconds: 180), 5300), isFalse);
    expect(deleted(const Duration(seconds: 181), 5000), isFalse);
    expect(
        isDeletedEffort(seven, 5000, (startedAt: null, distanceMetres: 5000)),
        isFalse);
  });
}
