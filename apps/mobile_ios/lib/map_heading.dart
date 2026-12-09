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
/// The bearing is taken between consecutive fixes rather than read from the
/// magnetometer, so it is the direction the runner is actually moving in and
/// is unaffected by how the phone is held. Each new bearing is folded into an
/// exponential average across the 359 -> 0 wrap; a fix slower than
/// [stoppedSpeedMps] or closer than [stoppedDistanceM] to the last one is a
/// standstill, where GPS scatter would spin the map, so the last heading is
/// held. The map is only told a new heading once it differs from the last
/// one it was told by [minChangeDeg], so jitter does not swing it.
///
/// [heading] is null until two moving fixes have arrived: the map stays
/// north-up until the direction of travel is known.
class HeadingSmoother {
  HeadingSmoother({
    this.alpha = 0.35,
    this.stoppedSpeedMps = 1.0,
    this.stoppedDistanceM = 3.0,
    this.minChangeDeg = 5.0,
  });

  final double alpha;
  final double stoppedSpeedMps;
  final double stoppedDistanceM;
  final double minChangeDeg;

  double? _lastLat;
  double? _lastLng;
  double? _smoothed;
  double? _applied;

  /// The heading the map should face, or null for north-up.
  double? get heading => _applied;

  /// Feeds a fix and returns [heading] after it.
  double? update({required double lat, required double lng, double? speedMps}) {
    final lastLat = _lastLat;
    final lastLng = _lastLng;
    if (lastLat == null || lastLng == null) {
      _lastLat = lat;
      _lastLng = lng;
      return _applied;
    }
    if (speedMps != null && speedMps < stoppedSpeedMps) return _applied;
    if (_distanceMetres(lastLat, lastLng, lat, lng) < stoppedDistanceM) {
      return _applied;
    }
    final bearing = bearingBetween(lastLat, lastLng, lat, lng);
    _lastLat = lat;
    _lastLng = lng;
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
    _lastLat = null;
    _lastLng = null;
    _smoothed = null;
    _applied = null;
  }
}

/// The camera rotation, in flutter_map's clockwise degrees, that puts
/// [heading] at the top of the screen; `0` when no heading is known.
double rotationForHeading(double? heading) =>
    heading == null ? 0 : normalizeHeading(-heading);
