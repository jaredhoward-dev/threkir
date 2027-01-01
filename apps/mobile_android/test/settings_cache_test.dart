import 'package:api_client/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/settings_cache.dart';

/// Tests for [SharedPrefsSettingsCache] — the on-disk implementation
/// that backs the offline-bag-prefs flow on mobile. Pins both the
/// round-trip JSON shape (so a future package upgrade can't quietly
/// drop the queue) AND the per-user scoping rules (so a sign-out
/// followed by a sign-in as a different user on the same device can't
/// surface another user's settings).
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('read* returns null on cache miss', () async {
    final sp = await SharedPreferences.getInstance();
    final cache = SharedPrefsSettingsCache(sp);
    expect(cache.readUniversal('u1'), isNull);
    expect(cache.readDevice('u1', 'd1'), isNull);
  });

  test('write + read round-trip preserves nested values', () async {
    final sp = await SharedPreferences.getInstance();
    final cache = SharedPrefsSettingsCache(sp);
    await cache.writeUniversal('u1', {
      'hr_zones': {'z1': 130, 'z2': 145, 'z3': 160, 'z4': 175, 'z5': 190},
      'date_of_birth': '1990-01-15',
    });
    final round = cache.readUniversal('u1')!;
    expect(round['hr_zones'], isA<Map>());
    expect((round['hr_zones'] as Map)['z3'], 160);
    expect(round['date_of_birth'], '1990-01-15');
  });

  test('device cache scopes by (userId, deviceId)', () async {
    final sp = await SharedPreferences.getInstance();
    final cache = SharedPrefsSettingsCache(sp);
    await cache.writeDevice('u1', 'phone', {'keep_screen_on': true});
    await cache.writeDevice('u1', 'watch', {'keep_screen_on': false});
    expect(cache.readDevice('u1', 'phone'), {'keep_screen_on': true});
    expect(cache.readDevice('u1', 'watch'), {'keep_screen_on': false});
  });

  test('pending queue round-trips multiple writes in order', () async {
    final sp = await SharedPreferences.getInstance();
    final cache = SharedPrefsSettingsCache(sp);
    await cache.appendPending('u1', 'd1',
        PendingSettingsChange(isDevice: false, changes: {'a': 1}));
    await cache.appendPending('u1', 'd1',
        PendingSettingsChange(isDevice: true, changes: {'b': 2}));
    final q = cache.readPending('u1', 'd1');
    expect(q, hasLength(2));
    expect(q[0].changes['a'], 1);
    expect(q[1].isDevice, isTrue);
  });

  test('replacePending stores the whole queue in one write, in order',
      () async {
    final sp = await SharedPreferences.getInstance();
    final cache = SharedPrefsSettingsCache(sp);
    await cache.appendPending('u1', 'd1',
        PendingSettingsChange(isDevice: false, changes: {'a': 1}));
    await cache.appendPending('u2', 'd1',
        PendingSettingsChange(isDevice: false, changes: {'z': 9}));
    await cache.replacePending('u1', 'd1', [
      PendingSettingsChange(isDevice: true, changes: {'b': 2}),
      PendingSettingsChange(isDevice: false, changes: {'c': 3}),
    ]);
    final q = cache.readPending('u1', 'd1');
    expect(q.map((c) => c.changes), [
      {'b': 2},
      {'c': 3},
    ]);
    expect(q.first.isDevice, isTrue);
    expect(cache.readPending('u2', 'd1').single.changes, {'z': 9});
    await cache.replacePending('u1', 'd1', const []);
    expect(cache.readPending('u1', 'd1'), isEmpty);
  });

  test('clearPending empties queue but leaves cached bags alive', () async {
    final sp = await SharedPreferences.getInstance();
    final cache = SharedPrefsSettingsCache(sp);
    await cache.writeUniversal('u1', {'preferred_unit': 'mi'});
    await cache.appendPending('u1', 'd1',
        PendingSettingsChange(isDevice: false, changes: {'a': 1}));
    await cache.clearPending('u1', 'd1');
    expect(cache.readPending('u1', 'd1'), isEmpty);
    expect(cache.readUniversal('u1'), {'preferred_unit': 'mi'},
        reason:
            'clearPending must scope to the queue only — not the cached bag.');
  });

  test('dropUser drops universal + device + pending for that user only',
      () async {
    final sp = await SharedPreferences.getInstance();
    final cache = SharedPrefsSettingsCache(sp);
    await cache.writeUniversal('u1', {'a': 1});
    await cache.writeUniversal('u2', {'a': 2});
    await cache.writeDevice('u1', 'd1', {'k': 'v'});
    await cache.appendPending('u1', 'd1',
        PendingSettingsChange(isDevice: false, changes: {'a': 1}));
    await cache.writeLine('u1', 'd1', (line: 'l', n: 7));
    await cache.writeLine('u12', 'd1', (line: 'm', n: 8));
    await cache.writeClock('u1', {'least': 1, 'most': 2, 'heard': 3});
    await cache.writeClock('u12', {'least': 4, 'most': 5, 'heard': 6});
    expect(cache.readLine('u1', 'd1'), (line: 'l', n: 7));
    expect(cache.readClock('u1'), {'least': 1, 'most': 2, 'heard': 3});
    await cache.dropUser('u1');
    expect(cache.readLine('u1', 'd1'), isNull);
    expect(cache.readClock('u1'), isNull);
    expect(cache.readLine('u12', 'd1'), (line: 'm', n: 8));
    expect(cache.readClock('u12'), {'least': 4, 'most': 5, 'heard': 6});
    expect(cache.readUniversal('u1'), isNull);
    expect(cache.readDevice('u1', 'd1'), isNull);
    expect(cache.readPending('u1', 'd1'), isEmpty);
    expect(cache.readUniversal('u2'), {'a': 2},
        reason: 'dropUser must not touch other users\' rows.');
  });

  test('dropUser does not sweep a sibling whose id is a prefix', () async {
    final sp = await SharedPreferences.getInstance();
    final cache = SharedPrefsSettingsCache(sp);
    await cache.writeUniversal('u1', {'a': 1});
    await cache.writeUniversal('u12', {'a': 12});
    await cache.writeDevice('u1', 'd1', {'k': 'v'});
    await cache.writeDevice('u12', 'd1', {'k': 'w'});
    await cache.dropUser('u1');
    expect(cache.readUniversal('u1'), isNull);
    expect(cache.readDevice('u1', 'd1'), isNull);
    expect(cache.readUniversal('u12'), {'a': 12},
        reason: 'u12 is not u1; its universal bag must survive.');
    expect(cache.readDevice('u12', 'd1'), {'k': 'w'},
        reason: 'u12 device bag must survive dropUser(u1).');
  });

  test('corrupt JSON in storage is dropped silently (returns null/empty)',
      () async {
    SharedPreferences.setMockInitialValues({
      'settings_cache_universal_u1': '{not valid json',
      'settings_cache_pending_u1_d1': '[also not valid',
    });
    final sp = await SharedPreferences.getInstance();
    final cache = SharedPrefsSettingsCache(sp);
    expect(cache.readUniversal('u1'), isNull);
    expect(cache.readPending('u1', 'd1'), isEmpty);
  });
}
