/// How far a runner has left to walk to a park course's start line, along
/// the walk the course stores (`park_courses.walk_in`), for the "270 m to
/// the start" chip before timing starts (issue #1584). Pure: no clock, no
/// I/O, no Flutter.
///
/// Phone-only, and so not part of the `walk_in` parity pair: it answers for
/// a live position, and the web records no runs.
library;

import 'dart:math' as math;

import 'package:core_models/core_models.dart'
    show LineMatch, LinePoint, RouteLine, Waypoint, kOnRouteM, metresBetween;

import 'live_course_timing.dart' show CourseToStart;

/// This close to the walk, a runner is on it: the distance at which the
/// recorder calls a runner on their route. A wider reach would take in
/// runners standing nearer the start than the trailhead is.
const double kWalkReachM = kOnRouteM;

/// Once on the walk, a runner is on it until this far off it, so GPS jitter
/// at [kWalkReachM] does not flick the reading between the walk and the
/// straight line.
const double kWalkLeaveM = 60;

/// Joining the walk, two stretches this close to equally near cannot be told
/// apart: 5 m of GPS error moves the difference between them by 10 m. On legs
/// 24 m apart, the nearest stored ones, a wrong leg then takes 17 m of error.
const double _tieM = 10;

/// Following the walk, the runner's own stretch is kept until another is
/// nearer by more than this. Wider than [_tieM]: here there is a place to
/// lose.
const double _keepM = 15;

/// How far along the walk, beyond the ground just covered, the next fix is
/// looked for. Stored walks pass themselves no nearer than 24 m.
const double _windowM = 30;

/// Cost of each metre along the walk away from where the runner was.
const double _awayPerM = 0.2;

/// The search stops this far inside each end: a [RouteLine] whose ends are
/// near each other runs on from one to the other, and a walk does not.
const double _insideM = 0.01;

/// The most fixes [CourseWalkLeft.retrace] reads: an hour of them, longer than
/// any stored walk takes.
const int _retraceFixes = 3600;

/// Another stretch has been plainly nearer for this much ground: the runner
/// is on it.
const double _wrongForM = 30;

/// Follows one runner along one stored walk. Feed it each fix before the
/// start ([toStartM]); the same fix twice changes nothing.
class CourseWalkLeft {
  CourseWalkLeft._(this._line);

  /// Null for a walk with nothing to follow.
  static CourseWalkLeft? of(List<({double lat, double lng})>? walk) {
    if (walk == null) return null;
    final line = RouteLine.of([
      for (final p in walk) Waypoint(lat: p.lat, lng: p.lng),
    ]);
    return line == null ? null : CourseWalkLeft._(line);
  }

  final RouteLine _line;
  LinePoint? _last;
  LineMatch? _at;

  /// Where the runner was when another stretch became the plainly nearer.
  LinePoint? _wrongFrom;

  /// The metres to say for [at]: the way to the walk and then what is left
  /// along it, or [at]'s straight line while the runner is out of its reach.
  /// Never less than the straight line.
  double toStartM(CourseToStart at) {
    final p = at.from;
    if (!p.lat.isFinite || !p.lng.isFinite) return at.metres;
    final last = _last;
    _last = p;
    if (last != p) _follow(p, last);
    final on = _at;
    if (on == null) return at.metres;
    return math.max(at.metres, on.offM + _line.totalM - on.alongM);
  }

  void reset() {
    _last = null;
    _at = null;
    _wrongFrom = null;
  }

  /// Starts over and walks [line], the ground a recording already covers, so
  /// the next fix is read from where it leads.
  void retrace(List<LinePoint> line) {
    reset();
    for (final p in line.skip(math.max(0, line.length - _retraceFixes))) {
      if (!p.lat.isFinite || !p.lng.isFinite) continue;
      final last = _last;
      _last = p;
      if (last != p) _follow(p, last);
    }
  }

  void _follow(LinePoint p, LinePoint? last) {
    final was = _at;
    if (was == null || last == null) {
      _at = _join(p);
      return;
    }
    final reach = metresBetween(last, p) + _windowM;
    final near = _line.bestBetween(
      p,
      math.max(_insideM, was.alongM - reach),
      math.min(_line.totalM - _insideM, was.alongM + reach),
      expectedM: was.alongM,
      sense: 1,
      aheadPerM: _awayPerM,
      behindPerM: _awayPerM,
    );
    if (near == null || near.offM > kWalkLeaveM) {
      _wrongFrom = null;
      _at = _join(p);
      return;
    }
    _at = near;
    if (near.offM <= _line.nearest(p).offM + _keepM) {
      _wrongFrom = null;
      return;
    }
    final from = _wrongFrom ??= last;
    if (metresBetween(from, p) < _wrongForM) return;
    final joined = _join(p);
    if (joined == null) return;
    _wrongFrom = null;
    _at = joined;
  }

  /// The nearest stretch. Null out of reach, and null where stretches far
  /// apart along the walk are equally near: either could be wrong by the whole
  /// walk, and the straight line never says more than is left.
  LineMatch? _join(LinePoint p) {
    final passes = _line.passes(p);
    if (passes.isEmpty) return null;
    final nearest = passes.map((m) => m.offM).reduce(math.min);
    final near = [
      for (final m in passes)
        if (m.offM <= nearest + _tieM) m,
    ];
    final apart = near.last.alongM - near.first.alongM;
    return apart > _windowM
        ? null
        : near.firstWhere((m) => m.offM == nearest);
  }
}
