import 'dart:convert';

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
        ..hear(5 * day, 5 * day + wrong, 5 * day + wrong);
      expect(clock.at(5 * day + wrong + 7), 5 * day + 7);
    }
  });

  test('the middle of what a reading allows is used, and a quicker answer '
      'narrows it', () {
    final clock = SettingsClock();
    expect(clock.wide, isTrue);
    // True difference 0. Nine seconds on the way back alone.
    clock.hear(1000000, 1000000, 10000000);
    expect(clock.at(20000000), 15500000,
        reason: 'half the travel time early, not all of it');
    expect(clock.wide, isTrue, reason: 'and worth reading again');
    clock.hear(20000000, 19990000, 20010000);
    expect(clock.at(30000000), 29995000);
    expect(clock.wide, isFalse);
    clock.hear(40000000, 39000000, 45000000);
    expect(clock.at(50000000), 49995000,
        reason: 'a slower one does not widen it again');
  });

  test('what one run knew is where the next starts, until it has heard for '
      'itself', () {
    final before = SettingsClock()..hear(1000000, 900000, 1100000);
    final kept = jsonDecode(jsonEncode(before.state)) as Map<String, dynamic>;
    final clock = SettingsClock()
      ..restore(null)
      ..restore({'least': 'x', 'most': 1, 'heard': 1});
    expect(clock.state, isNull);
    clock.restore(kept);
    expect(clock.at(5000000), before.at(5000000));
    clock.restore({'least': 7, 'most': 7, 'heard': 7});
    expect(clock.state, before.state);
  });

  test('a clock moved forward or back is followed from the next answer', () {
    final clock = SettingsClock()
      ..hear(1000000, 1000000, 1000000)
      ..hear(2000000, 62000000, 62000000);
    expect(clock.at(63000000), 3000000);
    clock.hear(4000000, 4000000, 4000000);
    expect(clock.at(5000000), 5000000);
  });

  test('an answer without a usable reading changes nothing', () {
    final clock = SettingsClock()
      ..hear(null, 1, 2)
      ..hear(double.nan, 1, 2)
      ..hear(1000000, 2, 1);
    expect(clock.at(1), isNull);
  });
}
