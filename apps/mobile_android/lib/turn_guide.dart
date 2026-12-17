import 'dart:math';

import 'package:core_models/core_models.dart';

import 'turn_cues.dart';

/// The next turn for a runner following a route: how far, which way as they
/// will meet it, and the one after it when it is close. Dart twin of
/// `apps/web/src/lib/routes/turn_guide.ts`.
///
/// `turn_cues` reads the turns off the line once, in the order it was drawn;
/// this reads them for the runner on it, who may be running it the other way
/// round, on a second lap, or on the way back to a turn they missed. The spoken
/// cue and anything drawn on screen both read it, so they cannot disagree.

class UpcomingTurn {
  const UpcomingTurn({
    required this.positionM,
    required this.direction,
    required this.distanceM,
    required this.then,
    required this.thenDistanceM,
    required this.returning,
    required this.lap,
  });

  /// The turn's place on the line, which identifies it.
  final double positionM;
  final TurnDirection direction;
  final double distanceM;

  /// The turn after it, when the two come as one instruction.
  final TurnDirection? then;

  /// How far past this turn that one is. Null with [then].
  final double? thenDistanceM;

  /// Missed, and the runner is coming back to it.
  final bool returning;

  /// The lap of the route the turn belongs to: with [positionM], what a cue
  /// already given is remembered by.
  final int lap;
}

/// Turns this close are one instruction: "turn left, then right".
const double kTurnPairM = 30;

/// At the turn. Also the only turn worth naming just past a finish.
const double kAtTurnM = 25;

/// A turn is behind the runner once they are this far beyond it, so a fix that
/// lands on the corner reads the same in every copy.
const double _passedM = 0.5;

/// Off the route with a turn this near: the runner did not take it. Off is the
/// route model's word, never a distance of this file's own: a fix 25 to 40 m
/// out is poor GPS beside a corner that is being taken.
const double _missedBesideM = 40;

/// This far back towards a missed turn is a runner returning to it.
const double _returningM = 15;

/// On the route and this far along it from the turn: it is no longer missed.
const double _clearOfTurnM = 15;

/// Too close to a missed turn for the way to it to be a heading.
const double _headingMinM = 15;

class _Missed {
  _Missed(this.index);
  final int index;
  double farthestM = 0;
  TurnDirection direction = TurnDirection.straight;
  bool returning = false;
}

class TurnGuide {
  TurnGuide(this._line, this._cues);

  final RouteLine _line;
  final List<TurnCue> _cues;
  _Missed? _missed;
  UpcomingTurn? _latest;

  UpcomingTurn? get next => _latest;

  void reset() {
    _missed = null;
    _latest = null;
  }

  /// How far [turn] is now. A cue that waits its turn to be spoken asks this
  /// when it is, so the distance it says is the one that is true then. Null
  /// once it is no longer the turn ahead: passed, taken, or left behind off the
  /// route.
  double? distanceTo(UpcomingTurn turn) {
    final now = _latest;
    final same =
        now != null &&
        now.positionM == turn.positionM &&
        now.lap == turn.lap &&
        now.returning == turn.returning;
    return same ? now.distanceM : null;
  }

  /// Feed every progress the follower gives, with the fix it was made from.
  UpcomingTurn? update(RouteProgress progress, LinePoint at) =>
      _latest = _read(progress, at);

  UpcomingTurn? _read(RouteProgress progress, LinePoint at) {
    final alongM = progress.alongM;
    if (!progress.joined ||
        alongM == null ||
        (progress.complete && !_line.closed)) {
      _missed = null;
      return null;
    }
    final sense = progress.direction == RouteDirection.reverse ? -1 : 1;
    _noteMissed(progress, alongM, sense, at);
    final missed = _missed;
    if (missed != null) return _returningTo(missed, sense, at, progress);
    if (progress.held) return null;
    final index = _firstAhead(alongM, sense);
    if (index == null) return null;
    final distanceM = max(0.0, (_cues[index].positionM - alongM) * sense);
    if (progress.complete && distanceM > kAtTurnM) return null;
    final then = _after(index, sense);
    return UpcomingTurn(
      positionM: _cues[index].positionM,
      direction: _asMet(_cues[index].direction, sense),
      distanceM: distanceM,
      then: then?.direction,
      thenDistanceM: then?.gapM,
      returning: false,
      lap: _lapOf(index, sense, progress),
    );
  }

  /// Past the finish of a closed line the turns of its first half are the next
  /// lap's.
  int _lapOf(int index, int sense, RouteProgress progress) {
    if (!progress.complete) return progress.lap;
    final positionM = _cues[index].positionM;
    final fromStartM = sense > 0 ? positionM : _line.totalM - positionM;
    return fromStartM < _line.totalM / 2 ? progress.lap + 1 : progress.lap;
  }

  int? _firstAhead(double alongM, int sense) {
    if (sense > 0) {
      final i = _cues.indexWhere((c) => c.positionM > alongM - _passedM);
      return i < 0 ? null : i;
    }
    for (var i = _cues.length - 1; i >= 0; i--) {
      if (_cues[i].positionM < alongM + _passedM) return i;
    }
    return null;
  }

  ({TurnDirection direction, double gapM})? _after(int index, int sense) {
    final i = index + sense;
    if (i < 0 || i >= _cues.length) return null;
    final gapM = (_cues[i].positionM - _cues[index].positionM) * sense;
    return gapM <= kTurnPairM
        ? (direction: _asMet(_cues[i].direction, sense), gapM: gapM)
        : null;
  }

  void _noteMissed(
    RouteProgress progress,
    double alongM,
    int sense,
    LinePoint at,
  ) {
    var missed = _missed;
    if (missed == null) {
      if (progress.state != RouteState.offRoute) return;
      var index = -1;
      var beside = _missedBesideM;
      for (var i = 0; i < _cues.length; i++) {
        final d = (_cues[i].positionM - alongM).abs();
        if (d <= beside) {
          beside = d;
          index = i;
        }
      }
      if (index < 0) return;
      missed = _missed = _Missed(index);
    } else {
      final past = (alongM - _cues[missed.index].positionM) * sense;
      final onRoute =
          progress.state != RouteState.offRoute && past.abs() > _clearOfTurnM;
      if (onRoute || past.abs() > 2 * _missedBesideM) {
        _missed = null;
        return;
      }
    }
    final cue = _cues[missed.index];
    final corner = _line.pointAt(cue.positionM);
    final awayM = metresBetween(at, corner);
    missed.farthestM = max(missed.farthestM, awayM);
    missed.returning = missed.farthestM - awayM >= _returningM;
    if (awayM >= _headingMinM) {
      final out = sense > 0 ? cue.bearingOutDeg : cue.bearingInDeg + 180;
      final delta = signedTurn(
        bearingDeg(
          TurnCueWaypoint(at.lat, at.lng),
          TurnCueWaypoint(corner.lat, corner.lng),
        ),
        out,
      );
      missed.direction = delta.abs() < defaultMinTurnAngleDeg
          ? TurnDirection.straight
          : classifyTurn(delta);
    }
  }

  /// The side is worked out from where they are coming: it is seldom the one
  /// they missed.
  UpcomingTurn? _returningTo(
    _Missed missed,
    int sense,
    LinePoint at,
    RouteProgress progress,
  ) {
    if (!missed.returning || missed.direction == TurnDirection.straight) {
      return null;
    }
    final positionM = _cues[missed.index].positionM;
    final then = _after(missed.index, sense);
    return UpcomingTurn(
      positionM: positionM,
      direction: missed.direction,
      distanceM: metresBetween(at, _line.pointAt(positionM)),
      then: then?.direction,
      thenDistanceM: then?.gapM,
      returning: true,
      lap: progress.lap,
    );
  }
}

/// A turn drawn left is a right for a runner coming the other way.
TurnDirection _asMet(TurnDirection direction, int sense) {
  if (sense > 0) return direction;
  return switch (direction) {
    TurnDirection.left => TurnDirection.right,
    TurnDirection.right => TurnDirection.left,
    TurnDirection.slightLeft => TurnDirection.slightRight,
    TurnDirection.slightRight => TurnDirection.slightLeft,
    _ => direction,
  };
}
