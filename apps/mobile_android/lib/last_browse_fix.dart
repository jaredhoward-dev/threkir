import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:shared_preferences/shared_preferences.dart';

/// Device-local: the last browse fix the phone read, so a list that sorts
/// nearest first (Run any time) can do so before a fresh fix lands, and when
/// none comes. Where this phone's owner last was is not a preference to roam,
/// so it lives in raw SharedPreferences, like the last browse map view.
const kLastBrowseFixKey = 'last_browse_fix';

typedef BrowseFix = ({double lat, double lng, DateTime at});

/// The remembered fix, or null when there is none or it cannot be read.
/// Never throws: a broken read only costs the fallback.
Future<BrowseFix?> loadLastBrowseFix() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(kLastBrowseFixKey);
    if (raw == null) return null;
    final m = jsonDecode(raw) as Map<String, dynamic>;
    final lat = (m['lat'] as num).toDouble();
    final lng = (m['lng'] as num).toDouble();
    final at = DateTime.parse(m['at'] as String);
    if (lat.abs() > 90 || lng.abs() > 180) return null;
    return (lat: lat, lng: lng, at: at);
  } catch (e) {
    debugPrint('last browse fix: read failed: $e');
    return null;
  }
}

/// Remembers [p]. Never throws: it runs beside the fix it records.
Future<void> saveLastBrowseFix(Position p) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      kLastBrowseFixKey,
      jsonEncode({
        'lat': p.latitude,
        'lng': p.longitude,
        'at': p.timestamp.toUtc().toIso8601String(),
      }),
    );
  } catch (e) {
    debugPrint('last browse fix: save failed: $e');
  }
}
