/// Where a runner following a planned line is on it: the one model behind "to
/// go", the off-route distance, the turn cues and the lap count. Dart twin of
/// `apps/web/src/lib/routes/route_follow.ts`, ported one way to Wear OS
/// (`RouteFollower.kt`) and watchOS (`RouteNavigator.swift`). Every copy replays
/// `fixtures/route_follow_cases.json`, so change them together and regenerate it
/// (`pnpm gen:route-follow`).
///
/// The nearest point on the line is the wrong answer wherever the line passes
/// the same place twice (a loop's start is its finish, an out-and-back's return
/// leg lies on its outbound one), so [RouteFollower] remembers where the runner
/// was and which way they were going, and looks for the next fix around there.
/// When that stops fitting, it asks which stretch of the line the runner's last
/// few tens of metres do fit, and in which direction
/// (docs/features/trail_navigation.md § Where the runner is).
library;

import 'dart:math';

import 'waypoint.dart';

typedef LinePoint = ({double lat, double lng});

/// A point of the line near a fix: how far along it, and how far off it.
typedef LineMatch = ({double alongM, double offM});

enum RouteDirection { forward, reverse, unknown }

/// What to show: [approaching] is not on the route yet (only the way to it
/// means anything), [offRoute] has left it, and [complete] has finished it,
/// after which "to go" and every off-route warning are retired.
enum RouteState { approaching, following, offRoute, complete }

/// How far [RouteProgress.remainingM] can be trusted: [matched] from this fix,
/// [estimated] from the last match plus the distance credited since (weak GPS:
/// show it as approximate), or [held] where it last was (off the route, or weak
/// GPS before the direction of travel is known: show it as on hold).
enum ProgressBasis { matched, estimated, held }

/// The way back for a runner who is not on the line.
class WayBack {
  const WayBack({
    required this.alongM,
    required this.remainingM,
    required this.bearingDeg,
    this.turnDeg,
  });

  /// The point of the line to make for, from its first point.
  final double alongM;

  /// Line left from that point to the end the runner is heading for.
  final double remainingM;

  /// Compass bearing to it, degrees clockwise from north.
  final double bearingDeg;

  /// The same, from the direction of travel: 0 ahead, 90 to the right, -90 to
  /// the left, 180 behind. Null until the runner has moved.
  final double? turnDeg;
}

class RouteProgress {
  const RouteProgress({
    required this.joined,
    required this.offRouteM,
    this.alongM,
    this.remainingM,
    this.direction = RouteDirection.unknown,
    this.lap = 1,
    this.complete = false,
    this.held = false,
    this.state = RouteState.approaching,
    this.basis = ProgressBasis.held,
    this.lapsDone = 0,
    this.headingDeg,
    this.back,
  });

  /// The runner has reached the line. Nothing below but [offRouteM] means
  /// anything until then.
  final bool joined;

  /// Distance to the nearest point anywhere on the line. Until joined, the way
  /// to the route.
  final double offRouteM;

  /// Position on the line, from its first point whichever way it is being run.
  /// Null until joined.
  final double? alongM;

  /// Line left to the end the runner is heading for. Null until joined, zero
  /// once complete.
  final double? remainingM;

  /// Which way the runner is covering the line; unknown until they have moved
  /// along it.
  final RouteDirection direction;

  /// 1 for the first time round; only a closed line has a second. While
  /// [complete], the lap just finished.
  final int lap;

  /// The end was reached after covering most of the line. On a closed line it
  /// clears again once the next lap is under way.
  final bool complete;

  /// Off the line: [alongM] and [remainingM] are where the runner left it.
  final bool held;

  final RouteState state;
  final ProgressBasis basis;

  /// Times the end of the line has been reached. "Route complete" is said when
  /// it rises.
  final int lapsDone;

  /// Direction of travel over the ground, degrees clockwise from north. Null
  /// until the runner has moved.
  final double? headingDeg;

  /// While [RouteState.approaching] or [RouteState.offRoute]: where the line
  /// is, [offRouteM] away. Null otherwise.
  final WayBack? back;
}

/// On the line: the off-route alert threshold.
const double kOnRouteM = 40;

/// A runner who has been off the route is back on it this close to the line.
const double kBackOnRouteM = 20;

/// The way back prefers the stretch the runner left, when it is no more than
/// this much further off.
const double _wayBackBiasPerM = 0.01;
const double _wayBackMaxBiasM = 5;

/// Credited distance changes what is shown from here: less is the ordinary lag
/// between two fixes.
const double _creditShownM = 20;

/// Ground covered before the runner's last steps are a heading.
const double _headingM = 10;

/// A line whose ends are this close can be run round again.
const double _closedGapM = 50;

/// How far either side of the last match, beyond the ground just covered, the
/// next is looked for.
const double _windowM = 50;
const double _aheadBiasPerM = 0.05;
const double _behindBiasPerM = 0.5;
const double _maxBiasM = 20;

/// Far below anything the geometry can notice: settles two legs over the same
/// ground.
const double _sameGroundPerM = 1e-6;

/// Near an end: a runner here is starting the route, not finishing it.
const double _startZoneM = 200;
const double _startZoneFraction = 0.1;

/// Movement along the line that settles the direction of travel the first time.
const double _directionM = 30;

/// Movement back along the line that questions it afterwards.
const double _turnBackM = 40;

/// The stretch of the runner's own track a new match must fit: its length, its
/// steps, how direct it is, and how much of it runs along the line.
const double _fitChordM = 35;
const int _fitSteps = 3;
const double _fitMaxWander = 1.5;
const double _fitAlongRatio = 0.8;
const double _fitMaxStretch = 3;

/// Cost of believing the runner turned round when another stretch fits without
/// it.
const double _reversalCostM = 40;
const double _fitMaxBiasM = 15;

/// A match this much further off than the nearest stretch, for this long, is
/// the wrong stretch.
const double _wrongStretchM = 15;
const double _wrongStretchForM = 30;

/// Two approaches of the line are separate when it moves this much further away
/// between them.
const double _passRiseM = 10;
const double _endM = 20;
const double _completeFraction = 0.5;

/// A closed line is complete until this much of the next lap is run.
const double _nextLapM = 100;
const double _trailStepM = 3;
const int _trailPoints = 64;

/// Segment projections [RouteFollower.replay] may spend.
const int _replayBudget = 50000000;

const double _radPerDeg = pi / 180;
const double _earthM = 6371000;
const double _mPerDeg = _earthM * _radPerDeg;

double metresBetween(LinePoint a, LinePoint b) {
  final s1 = sin((b.lat - a.lat) * _radPerDeg / 2);
  final s2 = sin((b.lng - a.lng) * _radPerDeg / 2);
  final h =
      s1 * s1 + cos(a.lat * _radPerDeg) * cos(b.lat * _radPerDeg) * s2 * s2;
  return 2 * _earthM * atan2(sqrt(h), sqrt(1 - h));
}

/// East-west separation across the antimeridian, as `geo.dart#lonDeltaDeg`.
double _lonDeltaDeg(double from, double to) => _wrapLonDeg(to - from);

double _wrapLonDeg(double deg) =>
    deg - 360 * ((deg + 180) / 360).floorToDouble();

/// Compass bearing from [a] to [b], degrees clockwise from north, in [0, 360).
double bearingBetween(LinePoint a, LinePoint b) {
  final lat1 = a.lat * _radPerDeg;
  final lat2 = b.lat * _radPerDeg;
  final dLng = _lonDeltaDeg(a.lng, b.lng) * _radPerDeg;
  final y = sin(dLng) * cos(lat2);
  final x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLng);
  return (atan2(y, x) / _radPerDeg + 360) % 360;
}

/// [toDeg] as seen from [fromDeg], in (-180, 180]: positive is to the right.
double turnBetween(double fromDeg, double toDeg) {
  final d = ((toDeg - fromDeg) % 360 + 360) % 360;
  return d > 180 ? d - 360 : d;
}

/// A planned line, measured once so a fix costs arithmetic rather than
/// trigonometry.
class RouteLine {
  RouteLine._(this._points) {
    _cum.add(0);
    for (var i = 0; i < _points.length - 1; i++) {
      final a = _points[i];
      final b = _points[i + 1];
      _cum.add(_cum[i] + metresBetween(a, b));
      final mPerLng = cos(a.lat * _radPerDeg) * _mPerDeg;
      _mPerLng.add(mPerLng);
      _bx.add(_lonDeltaDeg(a.lng, b.lng) * mPerLng);
      _by.add((b.lat - a.lat) * _mPerDeg);
    }
  }

  /// Null for a line with nothing to follow: under two points, no length, or a
  /// non-finite point.
  static RouteLine? of(List<Waypoint> waypoints) {
    if (waypoints.length < 2) return null;
    final points = <LinePoint>[];
    for (final w in waypoints) {
      if (!w.lat.isFinite || !w.lng.isFinite) return null;
      points.add((lat: w.lat, lng: w.lng));
    }
    final line = RouteLine._(points);
    return line.totalM > 0 && line.totalM.isFinite ? line : null;
  }

  final List<LinePoint> _points;
  final List<double> _cum = [];
  final List<double> _mPerLng = [];
  final List<double> _bx = [];
  final List<double> _by = [];
  double _t = 0;

  late final double totalM = _cum.last;
  late final bool closed =
      metresBetween(_points.first, _points.last) <= _closedGapM &&
      totalM > 4 * _closedGapM;

  int get segments => _points.length - 1;

  /// Distance from [p] to segment [i], with its foot held between [tLo] and
  /// [tHi]; leaves the foot in [_t].
  double _offset(int i, LinePoint p, [double tLo = 0, double tHi = 1]) {
    final a = _points[i];
    final px = _lonDeltaDeg(a.lng, p.lng) * _mPerLng[i];
    final py = (p.lat - a.lat) * _mPerDeg;
    final bx = _bx[i];
    final by = _by[i];
    final lenSq = bx * bx + by * by;
    final t = lenSq > 0 ? (px * bx + py * by) / lenSq : 0.0;
    _t = min(tHi, max(tLo, t));
    final dx = px - bx * _t;
    final dy = py - by * _t;
    return sqrt(dx * dx + dy * dy);
  }

  int _segmentAt(double alongM) {
    var lo = 0;
    var hi = _cum.length - 2;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_cum[mid + 1] < alongM) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// The nearest point of the whole line; where two legs lie on the same
  /// ground, the earlier.
  LineMatch nearest(LinePoint p) {
    var alongM = 0.0;
    var offM = double.infinity;
    var bestCost = double.infinity;
    for (var i = 0; i < segments; i++) {
      final d = _offset(i, p);
      final at = _cum[i] + _t * (_cum[i + 1] - _cum[i]);
      final cost = d + at * _sameGroundPerM;
      if (cost < bestCost) {
        bestCost = cost;
        offM = d;
        alongM = at;
      }
    }
    return (alongM: alongM, offM: offM);
  }

  /// The nearest point of the whole line, leaning towards [expectedM] where two
  /// stretches are about as near.
  LineMatch nearestTo(LinePoint p, double expectedM) {
    LineMatch found = (alongM: 0, offM: double.infinity);
    var bestCost = double.infinity;
    for (var i = 0; i < segments; i++) {
      final offM = _offset(i, p);
      final alongM = _cum[i] + _t * (_cum[i + 1] - _cum[i]);
      final cost =
          offM +
          min(_wayBackMaxBiasM, apartM(alongM, expectedM) * _wayBackBiasPerM);
      if (cost < bestCost) {
        bestCost = cost;
        found = (alongM: alongM, offM: offM);
      }
    }
    return found;
  }

  /// The best point between [fromM] and [toM], ranked by distance off the line
  /// plus [aheadPerM] for every metre past [expectedM] in the direction of
  /// [sense] and [behindPerM] for every metre short of it, capped. On a closed
  /// line the range may run past either end, and the answer with it.
  LineMatch? bestBetween(
    LinePoint p,
    double fromM,
    double toM, {
    required double expectedM,
    required int sense,
    required double aheadPerM,
    required double behindPerM,
  }) {
    LineMatch? found;
    var bestCost = double.infinity;
    final turns = closed ? 1 : 0;
    for (var k = -turns; k <= turns; k++) {
      final shift = k * totalM;
      final from = max(0.0, fromM - shift);
      final to = min(totalM, toM - shift);
      if (from > to) continue;
      for (var i = _segmentAt(from); i < segments && _cum[i] <= to; i++) {
        final start = _cum[i];
        final len = _cum[i + 1] - start;
        final tLo = len > 0 ? max(0.0, (from - start) / len) : 0.0;
        final tHi = len > 0 ? min(1.0, (to - start) / len) : 0.0;
        final offM = _offset(i, p, min(1.0, tLo), max(0.0, tHi));
        final alongM = shift + start + _t * len;
        final gap = (alongM - expectedM) * sense;
        final cost =
            offM +
            min(_maxBiasM, gap >= 0 ? gap * aheadPerM : -gap * behindPerM);
        if (cost < bestCost) {
          bestCost = cost;
          found = (alongM: alongM, offM: offM);
        }
      }
    }
    return found;
  }

  /// Every separate approach of the line to [p] within [kOnRouteM], at its
  /// nearest point.
  List<LineMatch> passes(LinePoint p) {
    final out = <LineMatch>[];
    LineMatch? low;
    var high = double.infinity;
    void visit(double alongM, double offM) {
      final l = low;
      if (l == null) {
        if (offM < high) {
          if (offM <= kOnRouteM && offM <= high - _passRiseM) {
            low = (alongM: alongM, offM: offM);
          }
        } else {
          high = offM;
        }
      } else if (offM < l.offM) {
        low = (alongM: alongM, offM: offM);
      } else if (offM > l.offM + _passRiseM || offM > kOnRouteM) {
        out.add(l);
        low = null;
        high = offM;
      }
    }

    for (var i = 0; i < segments; i++) {
      final start = _cum[i];
      visit(start, _offset(i, p, 0, 0));
      final offM = _offset(i, p);
      visit(start + _t * (_cum[i + 1] - start), offM);
      visit(_cum[i + 1], _offset(i, p, 1, 1));
    }
    final last = low;
    if (last != null) out.add(last);
    return out;
  }

  /// The shorter way between two positions, round the closure when the line is
  /// closed.
  double apartM(double a, double b) {
    final d = (a - b).abs();
    if (!closed) return d;
    final round = d % totalM;
    return min(round, totalM - round);
  }

  LinePoint pointAt(double alongM) {
    final x = alongM.clamp(0.0, totalM);
    final i = _segmentAt(x);
    final a = _points[i];
    final b = _points[i + 1];
    final len = _cum[i + 1] - _cum[i];
    final t = len > 0 ? (x - _cum[i]) / len : 0.0;
    return (
      lat: a.lat + (b.lat - a.lat) * t,
      lng: _wrapLonDeg(a.lng + _lonDeltaDeg(a.lng, b.lng) * t),
    );
  }
}

/// Follows one runner along one line, a fix at a time. Feed it every fix the
/// recording trusts for position, in order; [progress] is the answer after the
/// latest.
class RouteFollower {
  RouteFollower(this.line);

  final RouteLine line;

  RouteProgress? _latest;
  LinePoint? _lastFix;
  final List<LinePoint> _trail = [];
  bool _joined = false;
  // Position along the line. Forward it runs up to `totalM`, in reverse down to
  // 0; a closed line joined just short of its own start sits below 0 (or past
  // `totalM` in reverse), so "to go" counts the whole lap still ahead.
  double _at = 0;
  int _sense = 1;
  bool _directionKnown = false;
  double _furthest = 0;
  bool _held = false;
  double _heldForM = 0;
  double _wrongForM = 0;
  // Ground covered this lap, and the stretch it spans.
  double _coveredM = 0;
  double _fromM = 0;
  double _toM = 0;
  int _lap = 1;
  bool _lapDone = false;
  bool _offRoute = false;
  // Distance run since the last fix that could be matched.
  double _creditedM = 0;

  RouteProgress? get progress => _latest;

  void reset() {
    _latest = null;
    _lastFix = null;
    _trail.clear();
    _joined = false;
    _startLap(0);
    _lap = 1;
    _held = false;
    _heldForM = 0;
    _wrongForM = 0;
    _sense = 1;
    _directionKnown = false;
    _offRoute = false;
    _creditedM = 0;
  }

  /// Rebuilds the state of a run from its recorded line, after the process that
  /// held it died.
  void replay(List<Waypoint> track) {
    final stride = max(
      1,
      (track.length * line.segments / _replayBudget).ceil(),
    );
    LinePoint at(int i) => (lat: track[i].lat, lng: track[i].lng);
    for (var i = 0; i < track.length; i += stride) {
      update(at(i));
    }
    if (track.isNotEmpty && (track.length - 1) % stride != 0) {
      update(at(track.length - 1));
    }
  }

  /// Null, and no change, for a fix that is not a position.
  RouteProgress? update(LinePoint p) {
    if (!p.lat.isFinite || !p.lng.isFinite) return null;
    final lastFix = _lastFix;
    final stepM = lastFix == null
        ? 0.0
        : max(metresBetween(lastFix, p), _creditedM);
    _creditedM = 0;
    _lastFix = p;
    if (_trail.isEmpty || metresBetween(_trail.last, p) >= _trailStepM) {
      _trail.add(p);
      if (_trail.length > _trailPoints) _trail.removeAt(0);
    }
    final offRouteM = line.nearest(p).offM;
    if (_joined) {
      _track(p, stepM, offRouteM);
    } else if (offRouteM <= kOnRouteM) {
      _join(p, first: lastFix == null);
    }
    if (!_joined || offRouteM <= kBackOnRouteM) {
      _offRoute = false;
    } else if (offRouteM > kOnRouteM) {
      _offRoute = true;
    }
    return _latest = _snapshot(offRouteM);
  }

  /// Distance the recording counted from a fix it does not trust for position
  /// (weak GPS). The place on the line is not moved: once 20 m has been credited
  /// "to go" comes down by the distance and is marked
  /// [ProgressBasis.estimated], or stays
  /// [ProgressBasis.held] where nothing says which way along the line the
  /// distance went. The next [update] looks for the runner that much further
  /// afield. Null before the first fix.
  RouteProgress? credit(double distanceM) {
    final latest = _latest;
    if (latest == null || !distanceM.isFinite || distanceM <= 0) return latest;
    _creditedM += distanceM;
    return _latest = _snapshot(latest.offRouteM);
  }

  double get _zoneM => min(_startZoneM, line.totalM * _startZoneFraction);

  bool get _coveredMost => _coveredM >= line.totalM * _completeFraction;

  double get _leftM => _sense > 0 ? line.totalM - _at : _at;

  bool get _complete =>
      _lapDone ||
      (_lap > 1 &&
          _coveredM < min(_nextLapM, line.totalM * _startZoneFraction));

  RouteProgress _snapshot(double offRouteM) {
    final headingDeg = _heading();
    if (!_joined) {
      return RouteProgress(
        joined: false,
        offRouteM: offRouteM,
        headingDeg: headingDeg,
        back: _wayBack(0, headingDeg),
      );
    }
    final complete = _complete;
    final state = complete
        ? RouteState.complete
        : _offRoute
        ? RouteState.offRoute
        : RouteState.following;
    final creditedM = _creditedM >= _creditShownM ? _creditedM : 0.0;
    final estimated =
        creditedM > 0 && !_held && !_offRoute && _directionKnown && !complete;
    final at = estimated
        ? _at + _sense * min(creditedM, max(0.0, _leftM))
        : _at;
    return RouteProgress(
      joined: true,
      offRouteM: offRouteM,
      alongM: at.clamp(0.0, line.totalM),
      remainingM: complete ? 0 : max(0, _sense > 0 ? line.totalM - at : at),
      direction: !_directionKnown
          ? RouteDirection.unknown
          : _sense > 0
          ? RouteDirection.forward
          : RouteDirection.reverse,
      lap: complete && !_lapDone ? _lap - 1 : _lap,
      complete: complete,
      held: _held,
      state: state,
      basis: estimated
          ? ProgressBasis.estimated
          : _held || creditedM > 0
          ? ProgressBasis.held
          : ProgressBasis.matched,
      lapsDone: _lapDone ? _lap : _lap - 1,
      headingDeg: headingDeg,
      back: state == RouteState.offRoute ? _wayBack(_at, headingDeg) : null,
    );
  }

  double? _heading() {
    final p = _lastFix;
    if (p == null) return null;
    for (var i = _trail.length - 1; i >= 0; i--) {
      if (metresBetween(_trail[i], p) >= _headingM) {
        return bearingBetween(_trail[i], p);
      }
    }
    return null;
  }

  WayBack? _wayBack(double expectedM, double? headingDeg) {
    final p = _lastFix;
    if (p == null) return null;
    final alongM = line.nearestTo(p, expectedM).alongM;
    final bearingDeg = bearingBetween(p, line.pointAt(alongM));
    return WayBack(
      alongM: alongM,
      remainingM: _sense > 0 ? line.totalM - alongM : alongM,
      bearingDeg: bearingDeg,
      turnDeg: headingDeg == null ? null : turnBetween(headingDeg, bearingDeg),
    );
  }

  /// The first fix, or one near an end of the line, joins at once. Anywhere
  /// else the runner has to be moving along the line, or crossing it on the way
  /// to the start would join half way round.
  void _join(LinePoint p, {required bool first}) {
    final totalM = line.totalM;
    double toAnEnd(double u) => min(u, totalM - u);
    LineMatch? best;
    var bestCost = double.infinity;
    for (final pass in line.passes(p)) {
      if (!first && toAnEnd(pass.alongM) > _zoneM) continue;
      final cost =
          pass.offM + min(_fitMaxBiasM, toAnEnd(pass.alongM) * _aheadBiasPerM);
      if (cost < bestCost) {
        bestCost = cost;
        best = pass;
      }
    }
    if (best != null) {
      _joined = true;
      _directionKnown = false;
      _sense = !line.closed && totalM - best.alongM <= _zoneM ? -1 : 1;
      _place(best.alongM);
      _startLap(_at);
      return;
    }
    final fit = _fit(p, (u) => line.closed ? toAnEnd(u) : u);
    if (fit == null) return;
    _joined = true;
    _directionKnown = true;
    _sense = fit.sense;
    _place(fit.alongM);
    _startLap(_at);
  }

  void _startLap(double at) {
    _at = at;
    _furthest = at;
    _coveredM = 0;
    _fromM = at;
    _toM = at;
    _lapDone = false;
  }

  /// Sets [_at], reading a closed line's last stretch as the approach to its
  /// start until most of it is run.
  void _place(double alongM) {
    _at = alongM;
    if (!line.closed || _coveredMost) return;
    if (_sense > 0 && line.totalM - alongM < _zoneM) _at = alongM - line.totalM;
    if (_sense < 0 && alongM < _zoneM) _at = alongM + line.totalM;
  }

  void _track(LinePoint p, double stepM, double offRouteM) {
    final reach = stepM + _windowM;
    final near = line.bestBetween(
      p,
      _at - reach,
      _at + reach,
      expectedM: _held ? _at : _at + _sense * stepM,
      sense: _sense,
      aheadPerM: _aheadBiasPerM,
      behindPerM: _directionKnown ? _behindBiasPerM : _aheadBiasPerM,
    );
    if (near != null && near.offM <= kOnRouteM) {
      _wrongForM = near.offM > offRouteM + _wrongStretchM
          ? _wrongForM + stepM
          : 0;
      if (_wrongForM >= _wrongStretchForM && _refit(p)) return;
      _held = false;
      _heldForM = 0;
      _moveTo(near.alongM);
      final backM = (_furthest - _at) * _sense;
      if (backM >= (_directionKnown ? _turnBackM : _directionM) && !_refit(p)) {
        _furthest = _at;
      }
      return;
    }
    _heldForM += stepM;
    if (offRouteM <= kOnRouteM && _refit(p)) return;
    // Leaving a line before moving along it was only passing by.
    if (!_directionKnown && offRouteM > kOnRouteM) {
      _joined = false;
    } else {
      _held = true;
    }
  }

  void _moveTo(double alongM) {
    _at = alongM;
    if (alongM > _toM) {
      _coveredM += alongM - _toM;
      _toM = alongM;
    } else if (alongM < _fromM) {
      _coveredM += _fromM - alongM;
      _fromM = alongM;
    }
    if ((alongM - _furthest) * _sense > 0) _furthest = alongM;
    if (!_directionKnown) {
      final start = _sense > 0 ? _fromM : _toM;
      if ((alongM - start) * _sense >= _directionM) _directionKnown = true;
    }
    if (!_directionKnown) return;
    if (!_lapDone && _leftM <= _endM && _coveredMost) _lapDone = true;
    if (line.closed && _leftM <= 0) {
      final shift = -_sense * line.totalM;
      if (_lapDone) {
        _lap += 1;
        _startLap(alongM + shift);
      } else {
        _at += shift;
        _furthest += shift;
        _fromM += shift;
        _toM += shift;
      }
    }
  }

  /// Looks for the runner over the whole line again. False when nothing fits.
  bool _refit(LinePoint p) {
    final totalM = line.totalM;
    final expected = _at + _sense * _heldForM;
    final fit = _fit(p, (u) => line.apartM(u, expected));
    if (fit == null) return false;
    final turned = fit.sense != _sense;
    // Finished: only setting off round the line again brings the route back.
    if (_complete) {
      final fromStartM = fit.sense > 0 ? fit.alongM : totalM - fit.alongM;
      if (!line.closed || fromStartM > _zoneM) return false;
    }
    final pastTheEnd =
        line.closed &&
        !turned &&
        (fit.alongM - _at) * _sense < -totalM / 2 &&
        _coveredMost;
    _held = false;
    _heldForM = 0;
    _wrongForM = 0;
    _sense = fit.sense;
    _directionKnown = true;
    if (_lapDone || pastTheEnd) {
      _lap += 1;
      _startLap(fit.alongM);
      return true;
    }
    _place(fit.alongM);
    final shift = _at - fit.alongM;
    _furthest = _at;
    if (fit.alongM >= _fromM && fit.alongM <= _toM) {
      _fromM += shift;
      _toM += shift;
    } else {
      _fromM = _at;
      _toM = _at;
    }
    return true;
  }

  /// The stretch of line the runner's last few tens of metres fit, and the way
  /// they covered it: both ends of that stretch on the line, with as much ground
  /// between them along it as the runner made. Where two stretches fit, as on
  /// the two legs of an out-and-back, the one that does not need the runner to
  /// have turned round wins, then the nearer to where [awayM] says they should
  /// be.
  ({double alongM, int sense})? _fit(
    LinePoint p,
    double Function(double alongM) awayM,
  ) {
    LinePoint? q;
    var chordM = 0.0;
    var ranM = 0.0;
    for (var i = _trail.length - 1; i >= 0 && q == null; i--) {
      ranM += metresBetween(
        _trail[i],
        i + 1 < _trail.length ? _trail[i + 1] : p,
      );
      chordM = metresBetween(_trail[i], p);
      if (chordM >= _fitChordM && _trail.length - i > _fitSteps) q = _trail[i];
    }
    // Wandering about on the spot is not a direction.
    if (q == null || ranM > chordM * _fitMaxWander) return null;
    ({double alongM, int sense})? found;
    var bestCost = double.infinity;
    final reach = chordM * _fitMaxStretch;
    for (final pass in line.passes(p)) {
      final before = line.bestBetween(
        q,
        pass.alongM - reach,
        pass.alongM + reach,
        expectedM: pass.alongM,
        sense: 1,
        aheadPerM: _aheadBiasPerM,
        behindPerM: _aheadBiasPerM,
      );
      if (before == null || before.offM > kOnRouteM) continue;
      final alongM = pass.alongM - before.alongM;
      if (alongM.abs() < chordM * _fitAlongRatio) continue;
      final sense = alongM > 0 ? 1 : -1;
      final cost =
          pass.offM +
          before.offM +
          min(_fitMaxBiasM, awayM(pass.alongM) * _aheadBiasPerM) +
          (sense == _sense ? 0 : _reversalCostM);
      if (cost < bestCost) {
        bestCost = cost;
        found = (alongM: pass.alongM, sense: sense);
      }
    }
    return found;
  }
}

/// Where a runner known only by a position and the distance they have run is on
/// the line: the spectator's view, which sees no track. Null off the line.
double? positionAtDistance(RouteLine line, LinePoint p, double ranM) {
  if (!p.lat.isFinite || !p.lng.isFinite) return null;
  final expected = ranM.isFinite && ranM > 0 ? ranM : 0.0;
  double? alongM;
  var bestCost = double.infinity;
  for (final pass in line.passes(p)) {
    final away = line.apartM(pass.alongM, expected);
    final cost =
        pass.offM +
        min(_maxBiasM, away * _aheadBiasPerM) +
        away * _sameGroundPerM;
    if (cost < bestCost) {
      bestCost = cost;
      alongM = pass.alongM;
    }
  }
  if (alongM == null || !line.closed) return alongM;
  // Either side of the place a closed line starts and ends.
  final half = line.totalM / 2;
  final dueM = expected % line.totalM;
  if (expected < half && alongM - dueM > half) return 0;
  if (dueM - alongM > half) return line.totalM;
  return alongM;
}
