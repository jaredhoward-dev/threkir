import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:core_models/core_models.dart';

import '../lib/audio_cues.dart';
import '../lib/route_voice.dart';
import '../lib/turn_cues.dart';

/// Replays a run from `fixtures/route_follow_cases.json` through the route
/// model, [RouteVoice] and [OffRouteWatch] exactly as the Run page feeds
/// them, and returns what would be spoken and at which fix. A cue is worded
/// the moment it is decided, as it is when nothing else is being spoken.
const double _mPerDeg = 6371000 * pi / 180;

LinePoint fixturePoint(List<dynamic> xy) => (
  lat: 10 + (xy[1] as num) / _mPerDeg,
  lng: 20 + (xy[0] as num) / (_mPerDeg * cos(10 * pi / 180)),
);

Map<String, dynamic> fixtureCase(String key) {
  final fixture =
      jsonDecode(
            File('../../fixtures/route_follow_cases.json').readAsStringSync(),
          )
          as Map<String, dynamic>;
  return (fixture['cases'] as List).cast<Map<String, dynamic>>().firstWhere(
    (c) => c['key'] == key,
  );
}

/// One spoken line: the fix it was decided on, and its words.
typedef Spoken = (int, String);

/// [secondsPerFix] is the recording's clock between fixes, which spaces the
/// off-route reminders.
List<Spoken> replayVoice(
  String key, {
  DistanceUnit unit = DistanceUnit.km,
  String locale = 'en',
  int secondsPerFix = 3,
}) {
  final c = fixtureCase(key);
  final line = [for (final p in c['line'] as List) fixturePoint(p as List)];
  final fixes = [for (final p in c['fixes'] as List) fixturePoint(p as List)];
  final route = RouteLine.of([
    for (final p in line) Waypoint(lat: p.lat, lng: p.lng),
  ])!;
  final follower = RouteFollower(route);
  final voice = RouteVoice(
    route,
    generateTurnCues([for (final p in line) TurnCueWaypoint(p.lat, p.lng)]),
  );
  final watch = OffRouteWatch();
  final l10n = ttsL10n(locale);
  bool weak(int i) => (c['credit'] as List).any((r) {
    final [from, to] = r as List;
    return i >= (from as int) && i < (to as int);
  });
  final spoken = <Spoken>[];
  var trusted = 0;
  for (var i = 0; i < fixes.length; i++) {
    final RouteProgress progress;
    if (weak(i)) {
      progress = follower.credit(metresBetween(fixes[i - 1], fixes[i]))!;
    } else {
      trusted = i;
      progress = follower.update(fixes[i])!;
    }
    final state = progress.state;
    if (state != RouteState.following && state != RouteState.offRoute) {
      watch.reset();
    } else {
      final event = watch.update(
        off: state == RouteState.offRoute,
        elapsed: Duration(seconds: i * secondsPerFix),
      );
      if (event == OffRouteEvent.back) {
        spoken.add((i, l10n.ttsBackOnRoute));
      } else if (event != null) {
        spoken.add((
          i,
          offRouteUtterance(
            progress.offRouteM,
            wayBackSide(progress.back?.turnDeg),
            unit,
            locale,
          ),
        ));
      }
    }
    for (final cue in voice.update(progress, fixes[trusted])) {
      final turn = cue.turn;
      if (turn != null) {
        spoken.add((
          i,
          turnUtterance(
            turn.direction,
            distanceM: cue.atTurn ? null : turn.distanceM,
            then: turn.then,
            unit: unit,
            localeTag: locale,
          )!,
        ));
      } else {
        final lap = cue.lap;
        spoken.add((
          i,
          lap == null ? l10n.ttsRouteComplete : l10n.ttsRouteLapComplete(lap),
        ));
      }
    }
  }
  return spoken;
}
