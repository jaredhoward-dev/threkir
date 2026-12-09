import 'dart:math' as math;

/// Initial great-circle bearing from the first fix to the second, in degrees
/// clockwise from north, in `[0, 360)`.
double bearingBetween(double lat1, double lng1, double lat2, double lng2) {
  final p1 = lat1 * math.pi / 180;
  final p2 = lat2 * math.pi / 180;
  final dl = (lng2 - lng1) * math.pi / 180;
  final y = math.sin(dl) * math.cos(p2);
  final x = math.cos(p1) * math.sin(p2) -
      math.sin(p1) * math.cos(p2) * math.cos(dl);
  return normalizeHeading(math.atan2(y, x) * 180 / math.pi);
}

/// Folds any angle in degrees into `[0, 360)`.
double normalizeHeading(double deg) {
  final r = deg % 360;
  return r < 0 ? r + 360 : r;
}

/// Signed shortest turn from [from] to [to], in degrees in `(-180, 180]`.
double headingDelta(double from, double to) {
  final d = normalizeHeading(to - from);
  return d > 180 ? d - 360 : d;
}

double _distanceMetres(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371000.0;
  final p1 = lat1 * math.pi / 180;
  final p2 = lat2 * math.pi / 180;
  final dp = p2 - p1;
  final dl = (lng2 - lng1) * math.pi / 180;
  final a = math.sin(dp / 2) * math.sin(dp / 2) +
      math.cos(p1) * math.cos(p2) * math.sin(dl / 2) * math.sin(dl / 2);
  return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

/// Turns a run's GPS fixes into the heading a heading-up map should face.
///
/// The heading is the direction the runner is actually moving in, never the
/// magnetometer's, so it is unaffected by how the phone is held. A fix that
/// carries the chip's own course over ground ([courseDeg], the Doppler
/// bearing the recorder keeps as `Waypoint.bearingDeg`) gives it directly;
/// a fix without one gives it as the bearing from the last anchored fix,
/// which is only moved on once the runner is [minBaselineM] from it: the
/// bearing between two fixes a few metres apart is mostly position error (a
/// 3 m baseline under 3 m of scatter per fix is good to about 55 degrees),
/// while a 10 m one is good to about 20 degrees before smoothing. Each new
/// bearing is folded into an exponential average across the 359 -> 0 wrap;
/// a fix slower than [stoppedSpeedMps] is a standstill, where GPS scatter
/// would spin the map, so the last heading is held. The map is only told a
/// new heading once it differs from the last one it was told by
/// [minChangeDeg], so jitter does not swing it.
///
/// [heading] is null until a moving fix has given a bearing: the map stays
/// north-up until the direction of travel is known.
class HeadingSmoother {
  HeadingSmoother({
    this.alpha = 0.35,
    this.stoppedSpeedMps = 1.0,
    this.minBaselineM = 10.0,
    this.minChangeDeg = 5.0,
  });

  final double alpha;
  final double stoppedSpeedMps;
  final double minBaselineM;
  final double minChangeDeg;

  double? _anchorLat;
  double? _anchorLng;
  double? _smoothed;
  double? _applied;

  /// The heading the map should face, or null for north-up.
  double? get heading => _applied;

  /// Feeds a fix and returns [heading] after it. [courseDeg] is the fix's own
  /// course over ground when the chip reported one.
  double? update({
    required double lat,
    required double lng,
    double? speedMps,
    double? courseDeg,
  }) {
    final anchorLat = _anchorLat;
    final anchorLng = _anchorLng;
    if (anchorLat == null || anchorLng == null) {
      _anchorLat = lat;
      _anchorLng = lng;
    }
    if (speedMps != null && speedMps < stoppedSpeedMps) return _applied;
    final moved = anchorLat == null || anchorLng == null
        ? 0.0
        : _distanceMetres(anchorLat, anchorLng, lat, lng);
    if (moved >= minBaselineM) {
      _anchorLat = lat;
      _anchorLng = lng;
    }
    final double bearing;
    if (courseDeg != null && courseDeg.isFinite) {
      bearing = normalizeHeading(courseDeg);
    } else if (moved >= minBaselineM && anchorLat != null && anchorLng != null) {
      bearing = bearingBetween(anchorLat, anchorLng, lat, lng);
    } else {
      return _applied;
    }
    final prev = _smoothed;
    final next = prev == null
        ? bearing
        : normalizeHeading(prev + alpha * headingDelta(prev, bearing));
    _smoothed = next;
    final applied = _applied;
    if (applied == null || headingDelta(applied, next).abs() >= minChangeDeg) {
      _applied = next;
    }
    return _applied;
  }

  /// Forgets every fix, for a new run.
  void reset() {
    _anchorLat = null;
    _anchorLng = null;
    _smoothed = null;
    _applied = null;
  }
}

/// The camera rotation, in flutter_map's clockwise degrees, that puts
/// [heading] at the top of the screen; `0` when no heading is known.
double rotationForHeading(double? heading) =>
    heading == null ? 0 : normalizeHeading(-heading);
