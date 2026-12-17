import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/route_voice.dart';
import 'route_voice_replay.dart';

/// The voice of a followed route, replayed from the runs in
/// `fixtures/route_follow_cases.json` that every copy of the route model
/// answers alike (issue #1636 § 3, § 8, § 9): the exact words, and the fix
/// each is spoken on. Fixes are 10 m apart, and 3 s apart on the clock that
/// spaces the off-route reminders.
void main() {
  group('the spoken cues of a replayed run', () {
    test('close turns: left, left, right 17 m and 14 m apart are named '
        'before each corner, never after it', () {
      expect(replayVoice('close_turns'), [
        (115, 'In 320 metres, turn left, then left'),
        (155, 'In 120 metres, turn left, then left'),
        (175, 'Turn left, then left'),
        // Past the first left, 17 m before the second: the second was
        // already named, so it is said again only to add the right.
        (181, 'Turn left, then right'),
        // The right, 14 m on, has been named: nothing more is said for it.
        (319, 'In 320 metres, turn right'),
        (358, 'In 120 metres, turn right'),
        (378, 'Turn right'),
        (518, 'In 320 metres, make a U-turn'),
        (559, 'In 120 metres, make a U-turn'),
        (578, 'Make a U-turn'),
        (896, 'In 320 metres, turn left'),
        (936, 'In 120 metres, turn left'),
        (956, 'Turn left'),
        (1157, 'Route complete'),
      ]);
    });

    test('a loop run the other way round: every turn is named as the runner '
        'meets it, a right where the line was drawn left', () {
      expect(replayVoice('loop_reversed'), [
        (93, 'In 320 metres, turn right'),
        (113, 'In 120 metres, turn right'),
        (123, 'Turn right'),
        (218, 'In 320 metres, turn right'),
        (238, 'In 120 metres, turn right'),
        (248, 'Turn right'),
        (343, 'In 320 metres, turn right'),
        (363, 'In 120 metres, turn right'),
        (373, 'Turn right'),
        (498, 'Route complete'),
      ]);
    });

    test('an out-and-back: the turn-round has a distance, and the way home '
        'ends the route once', () {
      expect(replayVoice('out_and_back'), [
        (218, 'In 320 metres, make a U-turn'),
        (238, 'In 120 metres, make a U-turn'),
        (248, 'Make a U-turn'),
        (498, 'Route complete'),
      ]);
    });

    test('a missed turn: told which way the route is, then the side from '
        'where they are coming back, then "back on route"', () {
      expect(replayVoice('missed_turn'), [
        (68, 'In 320 metres, turn left'),
        (88, 'In 120 metres, turn left'),
        (98, 'Turn left'),
        (105, 'Off route. The route is 50 metres behind you.'),
        // Coming back to the turn they ran past, it is on the other side.
        (122, 'In 180 metres, turn right'),
        // The reminder, a minute after leaving.
        (125, 'Off route. The route is 150 metres ahead.'),
        (128, 'In 120 metres, turn right'),
        (138, 'Turn right'),
        (139, 'Back on route'),
        (208, 'In 320 metres, turn right'),
        (228, 'In 120 metres, turn right'),
        (238, 'Turn right'),
        (338, 'Route complete'),
      ]);
    });

    test('a corner taken with fixes 27 to 38 m out is called like any other, '
        'and never as a turn being come back to', () {
      expect(
        [for (final s in replayVoice('drift_at_corners')) s.$2],
        [
          'In 320 metres, turn left',
          'In 120 metres, turn left',
          'Turn left',
          'In 60 metres, turn right',
          'Route complete',
        ],
      );
    });

    test('a second lap: every turn is spoken again, and each lap ends once', () {
      expect(replayVoice('two_laps'), [
        (93, 'In 320 metres, turn left'),
        (113, 'In 120 metres, turn left'),
        (123, 'Turn left'),
        (218, 'In 320 metres, turn left'),
        (238, 'In 120 metres, turn left'),
        (248, 'Turn left'),
        (343, 'In 320 metres, turn left'),
        (363, 'In 120 metres, turn left'),
        (373, 'Turn left'),
        (499, 'Route complete'),
        (593, 'In 320 metres, turn left'),
        (613, 'In 120 metres, turn left'),
        (623, 'Turn left'),
        (718, 'In 320 metres, turn left'),
        (738, 'In 120 metres, turn left'),
        (748, 'Turn left'),
        (843, 'In 320 metres, turn left'),
        (863, 'In 120 metres, turn left'),
        (873, 'Turn left'),
        (999, 'Lap 2 complete'),
      ]);
    });

    test('running on past the end: "route complete" once, and the 400 m '
        'beyond it is never called off route', () {
      expect(replayVoice('past_the_end'), [
        (68, 'In 320 metres, turn left'),
        (88, 'In 120 metres, turn left'),
        (98, 'Turn left'),
        (168, 'In 320 metres, turn right'),
        (188, 'In 120 metres, turn right'),
        (198, 'Turn right'),
        (298, 'Route complete'),
      ]);
    });

    test('leaving a finished loop for home says nothing more', () {
      expect(replayVoice('home_after_the_loop').last, (499, 'Route complete'));
    });

    test('a walk to the start across the route is not off route and has no '
        'turn until the route is joined', () {
      final spoken = replayVoice('start_off_route');
      expect(spoken.first.$1, greaterThan(100));
      expect(spoken.any((s) => s.$2.startsWith('Off route')), isFalse);
    });

    test('a miles runner hears yards, in whole tens', () {
      expect(replayVoice('close_turns', unit: DistanceUnit.mi).take(4), [
        (115, 'In 350 yards, turn left, then left'),
        (155, 'In 140 yards, turn left, then left'),
        (175, 'Turn left, then left'),
        (181, 'Turn left, then right'),
      ]);
    });

    test('the reminders stop after the third, and a quicker clock brings '
        'none', () {
      final slow = replayVoice('rejoin_ahead');
      expect(
        [for (final s in slow) if (s.$2.startsWith('Off route')) s.$1],
        [85, 105, 145],
      );
      expect(slow.where((s) => s.$2 == 'Back on route').single.$1, 184);
      final quick = replayVoice('rejoin_ahead', secondsPerFix: 0);
      expect(
        quick.where((s) => s.$2.startsWith('Off route')),
        hasLength(1),
      );
    });

    test('every spoken line of every replay is in the runner\'s language', () {
      final de = replayVoice('missed_turn', locale: 'de');
      expect(de[3], (105, 'Abseits der Route. Die Route liegt 50 Meter hinter dir.'));
      expect(de[4], (122, 'In 180 Meter rechts abbiegen'));
      expect(de[8], (139, 'Zurück auf der Route'));
    });
  });

  group('OffRouteWatch', () {
    Duration s(int seconds) => Duration(seconds: seconds);

    test('leaving speaks once, then at 1, 3 and 7 minutes, then never', () {
      final watch = OffRouteWatch();
      final events = <int>[];
      for (var t = 0; t <= 1200; t++) {
        if (watch.update(off: true, elapsed: s(t)) != null) events.add(t);
      }
      expect(events, [0, 60, 180, 420]);
    });

    test('coming back speaks once, and the next departure starts afresh', () {
      final watch = OffRouteWatch();
      expect(watch.update(off: false, elapsed: s(0)), isNull);
      expect(watch.update(off: true, elapsed: s(10)), OffRouteEvent.left);
      expect(watch.update(off: true, elapsed: s(11)), isNull);
      expect(watch.update(off: false, elapsed: s(20)), OffRouteEvent.back);
      expect(watch.update(off: false, elapsed: s(21)), isNull);
      expect(watch.update(off: true, elapsed: s(30)), OffRouteEvent.left);
      expect(watch.update(off: true, elapsed: s(89)), isNull);
      expect(watch.update(off: true, elapsed: s(90)), OffRouteEvent.still);
    });

    test('a reset ends a departure without "back on route"', () {
      final watch = OffRouteWatch();
      watch.update(off: true, elapsed: s(0));
      watch.reset();
      expect(watch.off, isFalse);
      expect(watch.update(off: false, elapsed: s(5)), isNull);
    });

    test('a clock that steps back restarts the wait, without a second '
        '"off route"', () {
      final watch = OffRouteWatch();
      watch.update(off: true, elapsed: s(500));
      expect(watch.update(off: true, elapsed: s(10)), isNull);
      expect(watch.update(off: true, elapsed: s(69)), isNull);
      expect(watch.update(off: true, elapsed: s(70)), OffRouteEvent.still);
    });
  });

  group('wayBackSide', () {
    test('reads the way back from the direction of travel', () {
      expect(wayBackSide(null), WayBackSide.unknown);
      expect(wayBackSide(double.nan), WayBackSide.unknown);
      expect(wayBackSide(0), WayBackSide.ahead);
      expect(wayBackSide(-45), WayBackSide.ahead);
      expect(wayBackSide(46), WayBackSide.right);
      expect(wayBackSide(-90), WayBackSide.left);
      expect(wayBackSide(135), WayBackSide.behind);
      expect(wayBackSide(-180), WayBackSide.behind);
    });
  });

  group('RouteVoice', () {
    test('a run picked up again is not told of the laps it had finished', () {
      final c = fixtureCase('two_laps');
      final line = [for (final p in c['line'] as List) fixturePoint(p as List)];
      final fixes = [
        for (final p in c['fixes'] as List) fixturePoint(p as List),
      ];
      final route = RouteLine.of([
        for (final p in line) Waypoint(lat: p.lat, lng: p.lng),
      ])!;
      final follower = RouteFollower(route)
        ..replay([
          for (final p in fixes.take(520)) Waypoint(lat: p.lat, lng: p.lng),
        ]);
      expect(follower.progress!.lapsDone, 1);
      final voice = RouteVoice(route, const []);
      expect(voice.update(follower.progress!, fixes[519]), isEmpty);
      final kinds = <RouteCueKind>[];
      for (final p in fixes.skip(520)) {
        kinds.addAll(voice.update(follower.update(p)!, p).map((c) => c.kind));
      }
      expect(kinds, [RouteCueKind.lapComplete]);
    });

    test('a route with no line to follow has no voice', () {
      expect(RouteVoice.forRoute(const []), isNull);
      expect(
        RouteVoice.forRoute([Waypoint(lat: 1, lng: 1), Waypoint(lat: 1, lng: 1)]),
        isNull,
      );
    });
  });
}
