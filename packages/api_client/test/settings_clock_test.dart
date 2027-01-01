import 'package:api_client/api_client.dart';
import 'package:test/test.dart';

/// Mirrors `apps/web/src/lib/settings/settings_clock.test.ts`.
void main() {
  test('knows nothing before the server has answered', () {
    expect(SettingsClock().at(1000), isNull);
  });

  test('a phone a day ahead and one a day behind date the same moment alike',
      () {
    const day = 86400000000;
    for (final wrong in [day, -day]) {
      final clock = SettingsClock()
        ..heard(5 * day, 5 * day + wrong, 5 * day + wrong);
      expect(clock.at(5 * day + wrong + 7), 5 * day + 7);
    }
  });

  test('a change is never dated later than it was made, and a quicker answer '
      'narrows it', () {
    final clock = SettingsClock()..heard(1000000, 900000, 1400000);
    expect(clock.at(2000000), 1600000);
    clock.heard(3000000, 2990000, 3010000);
    expect(clock.at(4000000), 3990000);
    clock.heard(5000000, 4900000, 5400000);
    expect(clock.at(6000000), 5990000,
        reason: 'a slower one does not widen it again');
  });

  test('a clock moved forward or back is followed from the next answer', () {
    final clock = SettingsClock()
      ..heard(1000000, 1000000, 1000000)
      ..heard(2000000, 62000000, 62000000);
    expect(clock.at(63000000), 3000000);
    clock.heard(4000000, 4000000, 4000000);
    expect(clock.at(5000000), 5000000);
  });

  test('an answer without a usable reading changes nothing', () {
    final clock = SettingsClock()
      ..heard(null, 1, 2)
      ..heard(double.nan, 1, 2)
      ..heard(1000000, 2, 1);
    expect(clock.at(1), isNull);
  });
}
