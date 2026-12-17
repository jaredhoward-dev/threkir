import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/turn_cues.dart';
import '../lib/turn_guide.dart';

/// Twin of `apps/web/src/lib/routes/turn_guide.test.ts`, plus the replay of
/// `fixtures/route_follow_cases.json` that holds this copy of the turn
/// generator and the guide to the web's answers.
typedef Xy = (double, double);

const double _mPerDeg = 6371000 * pi / 180;

LinePoint toPoint(Xy p) => (
  lat: 10 + p.$2 / _mPerDeg,
  lng: 20 + p.$1 / (_mPerDeg * cos(10 * pi / 180)),
);

const square = <Xy>[(0, 0), (1250, 0), (1250, 1250), (0, 1250), (0, 0)];
const spur = <Xy>[
  (0, 0), (1000, 0), (1000, 500), (2000, 500), (1000, 500), (0, 500), (0, 0), //
];
const stagger = <Xy>[(0, 0), (500, 0), (500, 60), (900, 60)];
const staggerDrift = <Xy>[
  (0, 0), (400, 0), (440, -27), (527, -27), (527, 33), (560, 60), (900, 60), //
];
const tightTurns = <Xy>[
  (0, 0), (900, 0), (900, 17), (886, 17), (886, 1000), (1886, 1000), //
  (886, 1000), (0, 1000), (0, 0),
];

({List<Xy> fixes, List<double> ran}) walk(List<Xy> path, {double stepM = 10}) {
  final fixes = <Xy>[];
  final ran = <double>[];
  var total = 0.0;
  var due = 0.0;
  for (var i = 1; i < path.length; i++) {
    final (ax, ay) = path[i - 1];
    final (bx, by) = path[i];
    final len = sqrt(pow(bx - ax, 2) + pow(by - ay, 2));
    while (due <= total + len + 1e-9) {
      final t = len > 0 ? (due - total) / len : 0.0;
      fixes.add((ax + (bx - ax) * t, ay + (by - ay) * t));
      ran.add(due);
      due += stepM;
    }
    total += len;
  }
  return (fixes: fixes, ran: ran);
}

class _Run {
  _Run(List<Xy> line) {
    final points = line.map(toPoint).toList();
    route = RouteLine.of([
      for (final p in points) Waypoint(lat: p.lat, lng: p.lng),
    ])!;
    follower = RouteFollower(route);
    guide = TurnGuide(
      route,
      generateTurnCues([for (final p in points) TurnCueWaypoint(p.lat, p.lng)]),
    );
  }

  late final RouteLine route;
  late final RouteFollower follower;
  late final TurnGuide guide;

  UpcomingTurn? fix(Xy f) =>
      guide.update(follower.update(toPoint(f))!, toPoint(f));
}

typedef Told = ({double ranM, UpcomingTurn? turn});

List<Told> told(List<Xy> line, List<Xy> path, {double stepM = 5}) {
  final run = _Run(line);
  final steps = walk(path, stepM: stepM);
  return [
    for (var i = 0; i < steps.fixes.length; i++)
      (ranM: steps.ran[i], turn: run.fix(steps.fixes[i])),
  ];
}

UpcomingTurn? at(List<Told> rows, double ranM) =>
    rows.firstWhere((r) => r.ranM >= ranM).turn;

/// The side each corner of [path] really is, for a runner on it.
List<({double ranM, TurnDirection side})> corners(List<Xy> path) {
  final out = <({double ranM, TurnDirection side})>[];
  var ranM = 0.0;
  for (var i = 1; i < path.length - 1; i++) {
    final ax = path[i].$1 - path[i - 1].$1;
    final ay = path[i].$2 - path[i - 1].$2;
    final bx = path[i + 1].$1 - path[i].$1;
    final by = path[i + 1].$2 - path[i].$2;
    ranM += sqrt(ax * ax + ay * ay);
    final deg = atan2(ax * by - ay * bx, ax * bx + ay * by) * 180 / pi;
    if (deg.abs() < 30) continue;
    out.add((
      ranM: ranM,
      side: deg.abs() >= 150
          ? TurnDirection.uturn
          : deg > 0
          ? TurnDirection.left
          : TurnDirection.right,
    ));
  }
  return out;
}

const _names = {
  'left': TurnDirection.left,
  'right': TurnDirection.right,
  'slight_left': TurnDirection.slightLeft,
  'slight_right': TurnDirection.slightRight,
  'straight': TurnDirection.straight,
  'uturn': TurnDirection.uturn,
};

void main() {
  test('the shared replays give the turns and the next turn the web gives', () {
    final fixture =
        jsonDecode(
              File('../../fixtures/route_follow_cases.json').readAsStringSync(),
            )
            as Map;
    List<Xy> xys(Object? v) => [
      for (final p in v! as List)
        (((p as List)[0] as num).toDouble(), (p[1] as num).toDouble()),
    ];
    for (final c in fixture['cases'] as List) {
      final key = c['key'];
      final line = xys(c['line']);
      final fixes = xys(c['fixes']);
      final run = _Run(line);
      final turns = generateTurnCues([
        for (final p in line.map(toPoint)) TurnCueWaypoint(p.lat, p.lng),
      ]);
      final expectedTurns = c['turns'] as List;
      expect(turns, hasLength(expectedTurns.length), reason: '$key: turns');
      for (var i = 0; i < turns.length; i++) {
        final [position, direction] = expectedTurns[i] as List;
        expect(
          turns[i].positionM,
          closeTo(position as num, 0.2),
          reason: '$key: turn $i',
        );
        expect(turns[i].direction, _names[direction], reason: '$key: turn $i');
      }
      bool weak(int i) => (c['credit'] as List).any((r) {
        final [from, to] = r as List;
        return i >= (from as int) && i < (to as int);
      });
      final changes = <List<Object?>>[];
      String? last;
      var trusted = 0;
      for (var i = 0; i < fixes.length; i++) {
        final p = toPoint(fixes[i]);
        final UpcomingTurn? turn;
        if (weak(i)) {
          final progress = run.follower.credit(
            metresBetween(toPoint(fixes[i - 1]), p),
          )!;
          turn = run.guide.update(progress, toPoint(fixes[trusted]));
        } else {
          trusted = i;
          turn = run.fix(fixes[i]);
        }
        final now = turn == null
            ? 'none'
            : '${turn.positionM} ${turn.direction} ${turn.then} '
                  '${turn.returning} ${turn.lap}';
        if (now == last) continue;
        last = now;
        changes.add(
          turn == null
              ? [i, null, null, 0, null, null]
              : [
                  i,
                  turn.direction,
                  turn.then,
                  turn.returning ? 1 : 0,
                  turn.distanceM,
                  turn.lap,
                ],
        );
      }
      final expected = c['next'] as List;
      expect(changes, hasLength(expected.length), reason: '$key: next');
      for (var i = 0; i < expected.length; i++) {
        final [fix, direction, then, returning, distance, lap] =
            expected[i] as List;
        final where = '$key: next turn change $i';
        expect(changes[i][0], fix, reason: where);
        expect(changes[i][1], _names[direction], reason: where);
        expect(changes[i][2], _names[then], reason: where);
        expect(changes[i][3], returning, reason: where);
        expect(
          changes[i][4],
          distance == null ? isNull : closeTo(distance as num, 0.2),
          reason: where,
        );
        expect(changes[i][5], lap, reason: where);
      }
    }
  });

  for (final (name, line) in [
    ('a loop', square),
    ('a loop with a doubled-back spur', spur),
    ('close turns', tightTurns),
  ]) {
    for (final path in [line, line.reversed.toList()]) {
      test('$name, ${identical(path, line) ? 'as drawn' : 'reversed'}: every '
          'corner is named as the runner meets it', () {
        final rows = told(line, path);
        for (final corner in corners(path)) {
          final turn = at(rows, corner.ranM - 10);
          expect(turn, isNotNull, reason: 'corner at ${corner.ranM} m');
          expect(
            turn!.direction,
            corner.side,
            reason: 'corner at ${corner.ranM} m',
          );
          expect(
            turn.distanceM,
            lessThanOrEqualTo(12),
            reason: 'corner at ${corner.ranM} m',
          );
        }
      });
    }
  }

  test('a passed turn is dropped at once and the next is due', () {
    final rows = told(tightTurns, tightTurns, stepM: 1);
    expect(
      [
        for (final m in [895.0, 901.0, 918.0, 932.0])
          (at(rows, m)!.direction, at(rows, m)!.then),
      ],
      [
        (TurnDirection.left, TurnDirection.left),
        (TurnDirection.left, TurnDirection.right),
        (TurnDirection.right, null),
        (TurnDirection.right, null),
      ],
    );
    expect(at(rows, 901)!.distanceM, closeTo(16, 1));
    expect(
      [
        for (final m in [895.0, 901.0, 918.0])
          (at(rows, m)!.thenDistanceM ?? -1).round(),
      ],
      [17, 14, -1],
    );
  });

  test('a runner coming back to a missed turn is told the side from where they '
      'are', () {
    const line = <Xy>[(0, 0), (1000, 0), (1000, 1000)];
    final rows = told(line, [(0, 0), (1200, 0), (1000, 0), (1000, 400)]);
    expect(at(rows, 990)!.direction, TurnDirection.left);
    expect(at(rows, 1100), isNull, reason: 'running away from it');
    final back = at(rows, 1300)!;
    expect(back.returning, isTrue);
    expect(back.direction, TurnDirection.right);
    expect(back.distanceM, closeTo(100, 2));
    expect(at(rows, 1500), isNull, reason: 'taken');
  });

  test('coming back beside the route needs no turn when the line carries '
      'straight on', () {
    const line = <Xy>[(0, 0), (1000, 0), (1000, 1000)];
    final rows = told(line, [(0, 0), (1000, 0), (1000, -200), (1000, 400)]);
    expect(at(rows, 1350), isNull);
  });

  test(
    'nothing is due until the route is joined, off it, or after its end',
    () {
      const line = <Xy>[(0, 0), (1000, 0), (1000, 1000)];
      final rows = told(line, [
        (0, 300), (0, 0), (500, 0), (500, -200), (500, 0), (1000, 0), //
        (1000, 1000), (1000, 1300),
      ]);
      expect(at(rows, 100), isNull);
      expect(at(rows, 600)!.direction, TurnDirection.left);
      expect(at(rows, 900), isNull);
      expect(at(rows, 2300), isNull);
      expect(at(rows, 2500), isNull);
    },
  );

  test(
    'a second lap gets its turns again, and the finish names none far off',
    () {
      final rows = told(square, [...square, ...square.skip(1)]);
      expect(at(rows, 5050), isNull);
      expect(at(rows, 5200)!.direction, TurnDirection.left);
      expect(at(rows, 5200)!.distanceM, closeTo(1050, 6));
      expect(
        [at(rows, 1000)!.lap, at(rows, 5200)!.lap, at(rows, 6300)!.lap],
        [1, 2, 2],
      );
    },
  );

  test('poor fixes beside a corner that is taken neither hide the turn nor '
      'call it missed', () {
    final rows = told(stagger, staggerDrift);
    expect(rows.every((r) => r.turn?.returning != true), isTrue);
    List<Told> named(TurnDirection d) =>
        rows.where((r) => r.turn?.direction == d).toList();
    final left = named(TurnDirection.left);
    expect(left.last.turn!.distanceM, lessThanOrEqualTo(5));
    final right = named(TurnDirection.right);
    expect(right.first.turn!.distanceM, greaterThanOrEqualTo(50));
    expect(right.last.turn!.distanceM, lessThanOrEqualTo(30));
    expect(
      rows.take(rows.indexOf(right.last)).where((r) => r.turn == null),
      isEmpty,
    );
  });

  test('a slight turn and a U-turn carry their distance like any other', () {
    const bent = <Xy>[(0, 0), (500, 0), (900, 280)];
    final bend = at(told(bent, bent), 300)!;
    expect(bend.direction, TurnDirection.slightLeft);
    expect(bend.distanceM, closeTo(200, 1));
    const outAndBack = <Xy>[(0, 0), (1000, 0), (0, 0)];
    final back = at(told(outAndBack, outAndBack), 700)!;
    expect(back.direction, TurnDirection.uturn);
    expect(back.distanceM, closeTo(300, 1));
  });

  test('the distance to a turn is worked out when it is asked for, and gone '
      'once the turn is passed', () {
    final run = _Run(tightTurns);
    final steps = walk(tightTurns, stepM: 5);
    void upTo(double ranM) {
      for (var i = 0; i < steps.fixes.length; i++) {
        if (steps.ran[i] <= ranM &&
            steps.ran[i] > (run.follower.progress?.alongM ?? -1)) {
          run.fix(steps.fixes[i]);
        }
      }
    }

    upTo(800);
    final queued = run.guide.next!;
    expect(queued.distanceM, closeTo(100, 1));
    upTo(860);
    expect(run.guide.distanceTo(queued), closeTo(40, 1));
    upTo(905);
    expect(run.guide.distanceTo(queued), isNull);
    expect(run.guide.next!.direction, TurnDirection.left);
  });

  test('a turn passed under weak GPS is dropped by the distance credited', () {
    final run = _Run(square);
    var last = toPoint((0, 0));
    for (final f in walk([(0, 0), (1200, 0)]).fixes) {
      last = toPoint(f);
      run.fix(f);
    }
    expect(run.guide.next!.distanceM, closeTo(50, 1));
    final ahead = run.guide.update(run.follower.credit(100)!, last)!;
    expect(ahead.positionM, closeTo(2500, 1));
    expect(ahead.distanceM, closeTo(1200, 1));
  });
}
