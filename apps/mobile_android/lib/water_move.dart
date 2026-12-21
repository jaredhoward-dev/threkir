/// The water counts this phone kept before water moved to the account
/// (decisions § 3121), read so they can be sent to import_device_water. Keys
/// are `water_ml_<userId>_<waterDayKey>`; another account's keys, the
/// signed-out `anon` ones, zero counts and unreadable days are left out.
///
/// Web twin: `apps/web/src/lib/nutrition/water_move.ts`.
library;

import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import 'diary_day.dart';

class DeviceWater {
  const DeviceWater(this.days, this.keys);

  /// Padded `YYYY-MM-DD` day to millilitres.
  final Map<String, int> days;

  /// Every key of this account's to remove once the account holds them.
  final List<String> keys;
}

DeviceWater deviceWaterFor(String userId, Map<String, Object?> entries) {
  final prefix = 'water_ml_${userId}_';
  final days = <String, int>{};
  final keys = <String>[];
  entries.forEach((key, value) {
    if (!key.startsWith(prefix)) return;
    keys.add(key);
    final iso = waterKeyDayToIso(key.substring(prefix.length));
    if (iso == null || value is! num || !value.isFinite) return;
    final ml = value.round();
    if (ml <= 0) return;
    days[iso] = math.max(days[iso] ?? 0, math.min(ml, 20000));
  });
  return DeviceWater(days, keys);
}

/// Sends this phone's own counts to the account, then removes them. The keys
/// themselves say whether there is anything to move, with no "already moved"
/// flag: an older build put back on the phone writes new ones after the first
/// move. A failed import throws with every key kept, and a key rewritten while
/// the import was out is kept for the next read.
Future<void> moveDeviceWater(
  SharedPreferences prefs,
  String userId,
  Future<void> Function(Map<String, int> days) importDays,
) async {
  final entries = {for (final k in prefs.getKeys()) k: prefs.get(k)};
  final water = deviceWaterFor(userId, entries);
  if (water.keys.isEmpty) return;
  if (water.days.isNotEmpty) await importDays(water.days);
  for (final key in water.keys) {
    if (prefs.get(key) == entries[key]) await prefs.remove(key);
  }
}
