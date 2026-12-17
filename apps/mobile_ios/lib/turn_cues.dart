import 'dart:math';

import 'package:core_models/core_models.dart' show Waypoint;

import 'geo.dart' show lonDeltaDeg, wrapLonDeg;
import 'route_simplify.dart' show simplifyTrack;
import 'run_stats.dart' show haversineMetres;

/// Pure geometric turn-cue generator for a planned polyline. Dart twin of
/// `apps/web/src/lib/routes/turn_cues.ts` — keep the two in lockstep
/// (algorithm, edge cases, test counts).
///
/// The offline-first turn-by-turn baseline (decisions §169): turns are
/// derived purely from the saved line's geometry — the bearing change at
/// each vertex — with no routing service, no network, and no key. It
/// announces *geometric* bends ("turn left"), not road-name-aware
/// instructions ("turn onto Oak St"); that is the deliberate trade for an
/// always-works offline cue list the recorder can play back with zero
/// connectivity.
///
/// A turn is the NET direction change accumulated within [mergeWithinM]
/// metres of where the turning starts, reported at the vertex where that
/// turning passes its halfway point. The two knobs then read as one
/// sentence: at least [minTurnAngleDeg] of direction change within
/// [mergeWithinM] metres is a turn; anything slacker is a curve and is not
/// announced. Every bearing is measured on a segment that TOUCHES the
/// vertex it is measured at, never one that spans it: a segment drawn
/// across a corner carries half that corner's angle and none of its
/// position.
///
/// A route that is itself a recording wobbles a couple of metres from point to
/// point, and between points that close together a wobble reads as a corner.
/// Such a line is smoothed and simplified first, and each turn is mapped back to
/// its distance on the line as given. A clean line is read as it is.

class TurnCueWaypoint {
  const TurnCueWaypoint(this.lat, this.lng);
  final double lat;
  final double lng;
}

enum TurnDirection { left, right, slightLeft, slightRight, straight, uturn }

class TurnCue {
  const TurnCue({
    required this.positionM,
    required this.bearingInDeg,
    required this.bearingOutDeg,
    required this.direction,
  });

  /// Distance along the route, in metres from the start, at the turn vertex.
  final double positionM;

  /// Bearing (degrees, 0–360, 0 = north) approaching the turn.
  final double bearingInDeg;

  /// Bearing leaving the turn.
  final double bearingOutDeg;

  final TurnDirection direction;

  /// Alias of [positionM] kept explicit for the cue-firing consumer.
  double get distanceFromStartM => positionM;
}

const double defaultMinTurnAngleDeg = 30;
const double _defaultMergeWithinM = 15;
const double _slightMaxDeg = 45;
const double _uturnMinDeg = 150;

/// A leg shorter than this carries no usable bearing, so its far vertex is
/// dropped. Far below any route's vertex resolution, so dropping it cannot
/// move a corner.
const double _minLegM = 0.05;

/// A vertex bending less than this does not open a turn window. A corner
/// built from bends this small would need more vertices inside one window
/// than any drawn or imported route carries.
const double _turnEpsilonDeg = 0.5;

/// Two opposite corners closer than this are one wiggle.
const double _staggerMinM = 8;

/// A recording wobbles from point to point; a drawn line bends smoothly or not
/// at all. Above the floor a line counts as a recording: each point is averaged
/// with its neighbours, what wobble is left is simplified away, and a turn is
/// summed over the longer stretch the averaging spreads it across.
const double _wobbleFloorM = 0.5;
const double _wobbleMaxLegM = 20;
const double _smoothReachM = 15;
const double _simplifyM = 4;
const double _wobblyMergeWithinM = 30;

class _LinePoint {
  const _LinePoint(this.wp, this.cumM, this.positionM);
  final TurnCueWaypoint wp;

  /// Distance along the line the turns are measured over.
  final double cumM;

  /// Distance along the line as given.
  final double positionM;
}

class _Bend {
  const _Bend(
    this.cumM,
    this.positionM,
    this.bearingInDeg,
    this.bearingOutDeg,
    this.deltaDeg,
  );
  final double cumM;
  final double positionM;
  final double bearingInDeg;
  final double bearingOutDeg;
  final double deltaDeg;
}

/// Generate an ordered list of turn cues from [waypoints]. Returns `[]` for a
/// straight line or fewer than 3 waypoints (no interior vertex to turn at).
List<TurnCue> generateTurnCues(
  List<TurnCueWaypoint> waypoints, {
  double minTurnAngleDeg = defaultMinTurnAngleDeg,
  double mergeWithinM = _defaultMergeWithinM,
}) {
  if (waypoints.length < 3) return const [];

  final given = <_LinePoint>[_LinePoint(waypoints[0], 0, 0)];
  var cum = 0.0;
  for (var i = 1; i < waypoints.length; i++) {
    cum += _metres(waypoints[i - 1], waypoints[i]);
    if (cum - given.last.cumM < _minLegM) continue;
    given.add(_LinePoint(waypoints[i], cum, cum));
  }
  final pts = _withoutWobble(given);
  if (pts.length < 3) return const [];
  final within = identical(pts, given)
      ? mergeWithinM
      : max(mergeWithinM, _wobblyMergeWithinM);

  final bends = <_Bend>[];
  for (var i = 1; i < pts.length - 1; i++) {
    final bearingIn = bearingDeg(pts[i - 1].wp, pts[i].wp);
    final bearingOut = bearingDeg(pts[i].wp, pts[i + 1].wp);
    bends.add(_Bend(
      pts[i].cumM,
      pts[i].positionM,
      bearingIn,
      bearingOut,
      signedTurn(bearingIn, bearingOut),
    ));
  }

  final cues = <TurnCue>[];
  var i = 0;
  while (i < bends.length) {
    if (bends[i].deltaDeg.abs() < _turnEpsilonDeg) {
      i++;
      continue;
    }
    var net = 0.0;
    var swept = 0.0;
    var end = i;
    while (end < bends.length &&
        bends[end].cumM - bends[i].cumM <= within &&
        !(end > i &&
            _turnsBack(bends[end - 1], bends[end], net, minTurnAngleDeg))) {
      net += bends[end].deltaDeg;
      swept += bends[end].deltaDeg.abs();
      end++;
    }
    if (net.abs() < minTurnAngleDeg) {
      // Not a turn over this window. Slide by one rather than consuming the
      // window, so a corner that starts just inside it still opens its own —
      // but not the second half of a wiggle, which is no more a turn than the
      // first.
      i = _wiggleEnd(bends, i, end, minTurnAngleDeg);
      continue;
    }
    var run = 0.0;
    var positionM = bends[i].positionM;
    for (var k = i; k < end; k++) {
      run += bends[k].deltaDeg.abs();
      if (run * 2 >= swept) {
        positionM = bends[k].positionM;
        break;
      }
    }
    cues.add(TurnCue(
      positionM: positionM,
      bearingInDeg: bends[i].bearingInDeg,
      bearingOutDeg: bends[end - 1].bearingOutDeg,
      direction: classifyTurn(net),
    ));
    i = end;
  }
  return cues;
}

double _metres(TurnCueWaypoint a, TurnCueWaypoint b) =>
    haversineMetres(a.lat, a.lng, b.lat, b.lng);

/// Whether the line is a recording. A point's distance from the straight way
/// between its neighbours changes smoothly along a real bend and jumps about
/// along a recorded one; only points close together can say which.
bool _wobbles(List<_LinePoint> pts) {
  final off = <double>[
    for (var i = 0; i < pts.length; i++)
      i == 0 || i == pts.length - 1 ? double.nan : _offTheWay(pts, i),
  ];
  final jumps = <double>[];
  var closeM = 0.0;
  for (var i = 1; i < pts.length - 1; i++) {
    final jump = (off[i] - (off[i - 1] + off[i + 1]) / 2).abs();
    if (jump.isNaN) continue;
    jumps.add(jump);
    closeM += pts[i].cumM - pts[i - 1].cumM;
  }
  if (closeM * 2 < pts.last.cumM) return false;
  jumps.sort();
  return jumps[jumps.length >> 1] > _wobbleFloorM;
}

double _offTheWay(List<_LinePoint> pts, int i) {
  final prev = pts[i - 1];
  final next = pts[i + 1];
  final back = pts[i].cumM - prev.cumM;
  if (back > _wobbleMaxLegM || next.cumM - pts[i].cumM > _wobbleMaxLegM) {
    return double.nan;
  }
  final deg = signedTurn(
      bearingDeg(prev.wp, next.wp), bearingDeg(prev.wp, pts[i].wp));
  return back * sin(deg * pi / 180);
}

List<_LinePoint> _withoutWobble(List<_LinePoint> pts) {
  if (pts.length < 5 || !_wobbles(pts)) return pts;
  final totalM = pts.last.cumM;
  final smooth = <Waypoint>[];
  for (var i = 0; i < pts.length; i++) {
    // Shorter towards the ends, which stay where they are.
    final reach =
        min(_smoothReachM, min(pts[i].cumM, totalM - pts[i].cumM));
    var lo = i;
    var hi = i;
    while (lo > 0 && pts[i].cumM - pts[lo - 1].cumM <= reach) {
      lo--;
    }
    while (hi < pts.length - 1 && pts[hi + 1].cumM - pts[i].cumM <= reach) {
      hi++;
    }
    var lat = 0.0;
    var lng = 0.0;
    for (var k = lo; k <= hi; k++) {
      lat += pts[k].wp.lat;
      lng += lonDeltaDeg(pts[i].wp.lng, pts[k].wp.lng);
    }
    final n = hi - lo + 1;
    smooth.add(Waypoint(
      lat: lat / n,
      lng: wrapLonDeg(pts[i].wp.lng + lng / n),
    ));
  }
  final out = <_LinePoint>[];
  var cum = 0.0;
  var next = 0;
  for (final wp in simplifyTrack(smooth, epsilonMetres: _simplifyM)) {
    while (!identical(smooth[next], wp)) {
      next++;
    }
    final at = TurnCueWaypoint(wp.lat, wp.lng);
    if (out.isNotEmpty) cum += _metres(out.last.wp, at);
    out.add(_LinePoint(at, cum, pts[next].positionM));
    next++;
  }
  return out;
}

/// Whether [bend] is a corner the other way from the turn so far, far enough on
/// to be a second corner: a street crossed at a stagger is a left and then a
/// right, not nothing. Closer together it is a wiggle in the line.
bool _turnsBack(_Bend previous, _Bend bend, double net, double minAngle) =>
    net.abs() >= minAngle &&
    bend.deltaDeg.abs() >= minAngle &&
    bend.deltaDeg.abs() < _uturnMinDeg &&
    net * bend.deltaDeg < 0 &&
    bend.cumM - previous.cumM >= _staggerMinM;

/// The bend after the one that undoes a corner opening at [start], or the next
/// bend when none in the window does.
int _wiggleEnd(List<_Bend> bends, int start, int end, double minAngle) {
  var net = bends[start].deltaDeg;
  if (net.abs() < minAngle) return start + 1;
  for (var k = start + 1; k < end; k++) {
    net += bends[k].deltaDeg;
    if (net.abs() < minAngle) return k + 1;
  }
  return start + 1;
}

/// Signed turn angle in degrees, (-180, 180]. Positive = right turn
/// (clockwise), negative = left turn — matching compass convention.
double signedTurn(double bearingIn, double bearingOut) {
  var d = bearingOut - bearingIn;
  while (d > 180) {
    d -= 360;
  }
  while (d <= -180) {
    d += 360;
  }
  return d;
}

TurnDirection classifyTurn(double delta) {
  final a = delta.abs();
  if (a >= _uturnMinDeg) return TurnDirection.uturn;
  if (delta > 0) {
    return a <= _slightMaxDeg ? TurnDirection.slightRight : TurnDirection.right;
  }
  return a <= _slightMaxDeg ? TurnDirection.slightLeft : TurnDirection.left;
}

double bearingDeg(TurnCueWaypoint a, TurnCueWaypoint b) {
  const deg = pi / 180;
  final lat1 = a.lat * deg;
  final lat2 = b.lat * deg;
  final dLng = (b.lng - a.lng) * deg;
  final y = sin(dLng) * cos(lat2);
  final x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLng);
  final brng = atan2(y, x) / deg;
  return (brng + 360) % 360;
}
