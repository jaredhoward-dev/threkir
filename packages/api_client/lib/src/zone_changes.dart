import 'dart:convert';
import 'dart:math' as math;

/// Privacy zones travel as the new list and the list it was edited from, so
/// the server applies what the person did and a list edited from an old copy
/// erases no zone added elsewhere (decisions § 3695). Pure copy of
/// `private.privacy_zones_changed`; mirrors web's `settings/zone_changes.ts`.
const String zonesKey = 'privacy_zones';

/// Sent and queued beside `privacy_zones`, never stored in a bag.
const String zonesFromKey = 'privacy_zones_from';

const double _minRadiusM = 100;

Object _keyOf(Object? zone) {
  if (zone is Map) {
    final lat = zone['lat'];
    final lng = zone['lng'];
    final radius = zone['radius_m'];
    if (lat is num && lng is num) {
      return (
        lat.toDouble(),
        lng.toDouble(),
        math.max(radius is num ? radius.toDouble() : _minRadiusM, _minRadiusM),
      );
    }
  }
  return jsonEncode(zone);
}

List<Object?> _listOf(Object? zones) => zones is List ? zones : const [];

Set<Object> _keysOf(Object? zones) => {for (final z in _listOf(zones)) _keyOf(z)};

/// [held] with what was done to get from [from] to [next]. Zones are in their
/// stored form, `{lat, lng, radius_m}`.
List<dynamic> zonesChanged(Object? held, Object? from, Object? next) {
  final before = _keysOf(from);
  final after = _keysOf(next);
  final out = <Object, Object?>{};
  for (final z in _listOf(held)) {
    final key = _keyOf(z);
    if (!before.contains(key) || after.contains(key)) {
      out.putIfAbsent(key, () => z);
    }
  }
  for (final z in _listOf(next)) {
    final key = _keyOf(z);
    if (!before.contains(key)) out.putIfAbsent(key, () => z);
  }
  return out.values.toList();
}

/// What is left of an [older] unsent zone change once a [newer] one is stored:
/// a zone the newer one removed is not added again, nor one it added removed.
/// An older list that does not say what it was edited from only adds its
/// zones. Null when nothing is left.
Map<String, dynamic>? zonesLeft(
    Map<String, dynamic> older, Map<String, dynamic> newer) {
  final before = _keysOf(newer[zonesFromKey]);
  final after = _keysOf(newer[zonesKey]);
  final next = [
    for (final z in _listOf(older[zonesKey]))
      if (!before.contains(_keyOf(z)) || after.contains(_keyOf(z))) z,
  ];
  final from = [
    for (final z in _listOf(older[zonesFromKey]))
      if (before.contains(_keyOf(z)) || !after.contains(_keyOf(z))) z,
  ];
  final nextKeys = _keysOf(next);
  final fromKeys = _keysOf(from);
  if (nextKeys.length == fromKeys.length && nextKeys.containsAll(fromKeys)) {
    return null;
  }
  return {zonesKey: next, zonesFromKey: from};
}
