import 'package:core_models/core_models.dart';

import 'turn_cues.dart';
import 'turn_guide.dart';

/// What to say to a runner following a route, and when: the turns, the end of
/// each lap and the end of the route. Pure, so the whole voice of a run can be
/// replayed from `fixtures/route_follow_cases.json` without a speech engine.
///
/// It reads the one route model (`RouteFollower` through `RunSnapshot
/// .routeProgress`) and the one turn state ([TurnGuide]) and holds only what
/// has already been said. Leaving and rejoining the route is [OffRouteWatch]'s.

/// Distances ahead of a turn at which it is announced before the runner is at
/// it, far to near.
const List<double> kTurnEarlyBandsM = [300, 100];

/// A snapshot lands about once a second, a few metres on from the last, so a
/// band is due from this far outside it.
const double _bandWindowM = 25;

/// This close, the early cue and the one at the turn would be seconds apart:
/// only the one at the turn is spoken.
const double _earlyMinM = 45;

enum RouteCueKind { turn, routeComplete, lapComplete }

class RouteCue {
  const RouteCue.turn(UpcomingTurn this.turn, {required this.atTurn})
      : kind = RouteCueKind.turn,
        lap = null;
  const RouteCue.routeComplete()
      : kind = RouteCueKind.routeComplete,
        turn = null,
        atTurn = false,
        lap = null;
  const RouteCue.lapComplete(int this.lap)
      : kind = RouteCueKind.lapComplete,
        turn = null,
        atTurn = false;

  final RouteCueKind kind;

  /// The turn to announce. Its distance is the one at the moment it was
  /// decided; a cue that waits to be spoken asks [RouteVoice.distanceTo]
  /// again.
  final UpcomingTurn? turn;

  /// The runner is at the turn: it is said without a distance.
  final bool atTurn;

  /// The lap just finished, from the second on.
  final int? lap;
}

typedef _TurnKey = ({double positionM, int lap, bool returning});

class RouteVoice {
  RouteVoice(RouteLine line, List<TurnCue> cues)
      : _line = line,
        guide = TurnGuide(line, [
          for (final c in cues)
            if (c.direction != TurnDirection.straight) c,
        ]);

  /// Null for a route with no line to follow.
  static RouteVoice? forRoute(List<Waypoint> waypoints) {
    final line = RouteLine.of(waypoints);
    if (line == null) return null;
    return RouteVoice(
      line,
      generateTurnCues([
        for (final w in waypoints) TurnCueWaypoint(w.lat, w.lng),
      ]),
    );
  }

  final RouteLine _line;

  /// The turn state. Anything drawn on screen reads the same one.
  final TurnGuide guide;

  /// The bands already spoken for each turn: 0 is the one at the turn.
  final Map<_TurnKey, Set<double>> _said = {};
  _TurnKey? _pairedAfter;
  double _pairedGapM = 0;
  int _lapsDone = 0;

  RouteLine get line => _line;

  void reset() {
    guide.reset();
    _said.clear();
    _pairedAfter = null;
    _lapsDone = 0;
  }

  /// A run picked up again has already heard what it passed: [progress] is
  /// where the restored track leaves the runner.
  void resumeAt(RouteProgress? progress) {
    reset();
    _lapsDone = progress?.lapsDone ?? 0;
  }

  /// The distance to say for [cue] now, or null when the turn is behind the
  /// runner and the cue has expired.
  double? distanceTo(RouteCue cue) {
    final turn = cue.turn;
    return turn == null ? null : guide.distanceTo(turn);
  }

  /// Feed every progress the recorder gives, with the fix it was made from.
  List<RouteCue> update(RouteProgress progress, LinePoint at) {
    final cues = <RouteCue>[];
    final turn = guide.update(progress, at);
    if (progress.lapsDone > _lapsDone) {
      _lapsDone = progress.lapsDone;
      cues.add(
        _lapsDone == 1
            ? const RouteCue.routeComplete()
            : RouteCue.lapComplete(_lapsDone),
      );
    }
    if (turn != null) {
      final cue = _turnCue(turn);
      if (cue != null) cues.add(cue);
    }
    return cues;
  }

  RouteCue? _turnCue(UpcomingTurn turn) {
    final key = (
      positionM: turn.positionM,
      lap: turn.lap,
      returning: turn.returning,
    );
    final said = _said.putIfAbsent(key, () {
      _said.removeWhere((k, _) => k.lap < turn.lap - 1);
      return <double>{};
    });
    final after = _pairedAfter;
    if (after != null && after != key) {
      _pairedAfter = null;
      final second =
          after.lap == key.lap &&
          !key.returning &&
          ((key.positionM - after.positionM).abs() - _pairedGapM).abs() < 1;
      if (second && said.isEmpty) {
        // Already named as the second half of "left, then right": it is spoken
        // again only to add the turn that follows it.
        said.addAll([...kTurnEarlyBandsM, 0]);
        if (turn.then == null) return null;
        _notePair(key, turn);
        return RouteCue.turn(turn, atTurn: true);
      }
    }
    final d = turn.distanceM;
    if (d <= kAtTurnM) {
      if (!said.add(0)) return null;
      said.addAll(kTurnEarlyBandsM);
      _notePair(key, turn);
      return RouteCue.turn(turn, atTurn: true);
    }
    double? due;
    for (final band in kTurnEarlyBandsM) {
      if (d > band + _bandWindowM) continue;
      if (said.add(band)) due = band;
    }
    if (due == null || d < _earlyMinM) return null;
    return RouteCue.turn(turn, atTurn: false);
  }

  void _notePair(_TurnKey key, UpcomingTurn turn) {
    final gap = turn.thenDistanceM;
    if (turn.then == null || gap == null) return;
    _pairedAfter = key;
    _pairedGapM = gap;
  }
}

enum OffRouteEvent { left, still, back }

/// The one off-route handler's state, for a followed route and for a timed
/// park course alike: told on leaving, reminded while away, told on coming
/// back. Whether the runner is off is the caller's to say (the route model's
/// state, or the course tracker's), so the 40 m and 20 m limits live with the
/// model.
class OffRouteWatch {
  /// How long after leaving each reminder comes. After the last, nothing more
  /// until the runner is back: someone heading home has heard it.
  static const List<Duration> reminders = [
    Duration(minutes: 1),
    Duration(minutes: 3),
    Duration(minutes: 7),
  ];

  Duration? _since;
  int _reminded = 0;

  bool get off => _since != null;

  /// [elapsed] is the recording's clock, which stops with a pause.
  OffRouteEvent? update({required bool off, required Duration elapsed}) {
    final since = _since;
    if (!off) {
      if (since == null) return null;
      reset();
      return OffRouteEvent.back;
    }
    if (since == null || elapsed < since) {
      _since = elapsed;
      _reminded = 0;
      return since == null ? OffRouteEvent.left : null;
    }
    if (_reminded < reminders.length &&
        elapsed - since >= reminders[_reminded]) {
      _reminded++;
      return OffRouteEvent.still;
    }
    return null;
  }

  /// Forgets a departure without a "back on route": the route was finished,
  /// or was never joined.
  void reset() {
    _since = null;
    _reminded = 0;
  }
}

/// Where the route is for a runner off it, as they would say it.
enum WayBackSide { ahead, left, right, behind, unknown }

WayBackSide wayBackSide(double? turnDeg) {
  if (turnDeg == null || !turnDeg.isFinite) return WayBackSide.unknown;
  if (turnDeg.abs() <= 45) return WayBackSide.ahead;
  if (turnDeg.abs() >= 135) return WayBackSide.behind;
  return turnDeg > 0 ? WayBackSide.right : WayBackSide.left;
}
