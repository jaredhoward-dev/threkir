import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import '../lib/course_walk_left.dart';
import '../lib/live_course_timing.dart' show CourseToStart;
import '../lib/run_stats.dart' show haversineMetres;

const _lat = 37.5;
const _lng = -77.5;
const _perDeg = 6371000 * math.pi / 180;
final _perLng = _perDeg * math.cos(_lat * math.pi / 180);

/// [e] m east and [n] m north of the start line.
({double lat, double lng}) _p(double e, double n) =>
    (lat: _lat + n / _perDeg, lng: _lng + e / _perLng);

CourseToStart _at(double e, double n) {
  final p = _p(e, n);
  return CourseToStart(haversineMetres(p.lat, p.lng, _lat, _lng), from: p);
}

/// North 200 m, then east 100 m, then south to the start: 500 m of walk that
/// begins 100 m from the start line.
final _horseshoe = [_p(-100, 0), _p(-100, 200), _p(0, 200), _p(0, 0)];

/// Out and back beside itself, 24 m apart, the nearest a stored walk passes
/// itself: 100 m north, 24 m east, 100 m south to the start.
final _hairpin = [_p(-24, 0), _p(-24, 100), _p(0, 100), _p(0, 0)];

CourseWalkLeft _walk(List<({double lat, double lng})> line) =>
    CourseWalkLeft.of(line)!;

/// The readings down [line] at [stepM], [off] m to its side.
List<double> _walkAlong(CourseWalkLeft w, List<(double, double)> line,
    {double stepM = 2, double Function(int i)? jitterE}) {
  final out = <double>[];
  var i = 0;
  for (var k = 0; k + 1 < line.length; k++) {
    final (e0, n0) = line[k];
    final (e1, n1) = line[k + 1];
    final steps =
        (math.sqrt(math.pow(e1 - e0, 2) + math.pow(n1 - n0, 2)) / stepM).ceil();
    for (var j = k == 0 ? 0 : 1; j <= steps; j++) {
      final f = j / steps;
      out.add(w.toStartM(_at(
          e0 + (e1 - e0) * f + (jitterE?.call(i++) ?? 0), n0 + (n1 - n0) * f)));
    }
  }
  return out;
}

void main() {
  test('where the walk begins, the whole of it', () {
    expect(_walk(_horseshoe).toStartM(_at(-100, 0)), closeTo(500, 1));
  });

  test('beside the walk, the way to it and what is left along it', () {
    expect(_walk(_horseshoe).toStartM(_at(-120, 50)), closeTo(20 + 450, 1));
  });

  test('walking it in counts down by the ground covered, to the start', () {
    final w = _walk(_horseshoe);
    final read =
        _walkAlong(w, [(-100, 0), (-100, 200), (0, 200), (0, 0)], stepM: 2);
    for (var i = 0; i < read.length; i++) {
      expect(read[i], closeTo(500 - 2 * i, 1), reason: 'fix $i');
    }
    expect(read.last, closeTo(0, 1));
  });

  test('out of reach of the walk, the straight line', () {
    final at = _at(-180, 50);
    expect(_walk(_horseshoe).toStartM(at), at.metres);
  });

  test('never less than the straight line, wherever the runner goes', () {
    final w = _walk(_horseshoe);
    final random = math.Random(7);
    var e = -150.0, n = -50.0;
    for (var i = 0; i < 5000; i++) {
      e = (e + random.nextDouble() * 16 - 8).clamp(-250, 150);
      n = (n + random.nextDouble() * 16 - 8).clamp(-150, 350);
      final at = _at(e, n);
      expect(w.toStartM(at), greaterThanOrEqualTo(at.metres));
    }
  });

  test('GPS jitter at the edge of reach does not flick the reading', () {
    final w = _walk(_horseshoe);
    final onWalk = <bool>[];
    // Coming in from the west, each place held for 20 fixes 12 m apart, then
    // back out the same way.
    for (final off in [70.0, 55, 46, 40, 34, 20, 34, 40, 46, 52]) {
      for (var i = 0; i < 20; i++) {
        final at = _at(-100 - off + (i.isEven ? 6 : -6), 50);
        onWalk.add(w.toStartM(at) > at.metres + 100);
      }
    }
    var changes = 0;
    for (var i = 1; i < onWalk.length; i++) {
      if (onWalk[i] != onWalk[i - 1]) changes++;
    }
    expect(onWalk.first, isFalse);
    expect(onWalk.last, isTrue);
    expect(changes, 1);

    final gone = _at(-175, 50);
    expect(w.toStartM(gone), gone.metres);
  });

  test('a walk that comes back beside itself does not jump ahead', () {
    final w = _walk(_hairpin);
    // 10 m of sideways wander puts half the fixes nearer the other leg.
    final read = _walkAlong(w, [(-24, 0), (-24, 60)],
        jitterE: (i) => i.isOdd ? 14 : 0);
    for (var i = 0; i < read.length; i++) {
      expect(read[i], greaterThan(224 - 2.0 * i - 2), reason: 'fix $i');
    }
  });

  test('a first fix on the way back is on the way back', () {
    // 5 m off the return leg and 19 m off the other.
    expect(_walk(_hairpin).toStartM(_at(-5, 40)), closeTo(5 + 40, 1));
    expect(_walk(_hairpin).toStartM(_at(-5, 15)), closeTo(5 + 15, 1));
    expect(_walk(_hairpin).toStartM(_at(5, 15)), closeTo(5 + 15, 1));
  });

  test('a first fix on the way out is on the way out', () {
    expect(_walk(_hairpin).toStartM(_at(-19, 40)), closeTo(5 + 184, 1));
  });

  test('a first fix between two legs reads straight until one is nearer', () {
    final w = _walk(_hairpin);
    for (final e in const <double>[-12, -9, -15, -12]) {
      final at = _at(e, 40);
      expect(w.toStartM(at), at.metres, reason: '$e m');
    }
    expect(w.toStartM(_at(-3, 38)), closeTo(3 + 38, 1));
    expect(w.toStartM(_at(-12, 36)), closeTo(12 + 36, 1));
  });

  test('between two legs, a runner followed there stays on theirs', () {
    final out = _walk(_hairpin);
    _walkAlong(out, [(-24, 0), (-24, 40)]);
    expect(out.toStartM(_at(-12, 40)), closeTo(12 + 184, 1));

    final back = _walk(_hairpin);
    _walkAlong(back, [(-24, 0), (-24, 100), (0, 100), (0, 40)]);
    expect(back.toStartM(_at(-12, 40)), closeTo(12 + 40, 1));
  });

  test('ground already covered says which leg the runner is on', () {
    final way = [
      for (var n = 0.0; n <= 60; n += 4) _p(-24, n),
      _p(-10, 62),
    ];
    final w = _walk(_hairpin)..retrace(way);
    expect(w.toStartM(_at(-10, 62)), closeTo(14 + 224 - 62, 1));
    w.retrace([_p(0, 62), (lat: double.nan, lng: 0), _p(-10, 60)]);
    expect(w.toStartM(_at(-10, 60)), closeTo(10 + 60, 1),
        reason: 'it starts over');
    w.retrace(const []);
    final at = _at(-12, 40);
    expect(w.toStartM(at), at.metres);
  });

  test('a walk that crosses itself is counted round its loop', () {
    // North through the crossing at 50 m, round a loop and back over it.
    final w = _walk([
      _p(-50, -50),
      _p(-50, 100),
      _p(50, 100),
      _p(50, 0),
      _p(-100, 0),
      _p(-100, -74),
      _p(0, -74),
      _p(0, 0),
    ]);
    const total = 150.0 + 100 + 100 + 150 + 74 + 100 + 74;
    final read = _walkAlong(w, [
      (-50, -50),
      (-50, 100),
      (50, 100),
      (50, 0),
      (-100, 0),
      (-100, -74),
      (0, -74),
      (0, 0),
    ]);
    for (var i = 0; i < read.length; i++) {
      expect(read[i], closeTo(total - 2 * i, 2), reason: 'fix $i');
    }
  });

  test('a runner who cuts across to the later leg is found on it', () {
    final w = _walk(_hairpin);
    _walkAlong(w, [(-24, 0), (-24, 40)]);
    final read = _walkAlong(w, [(-24, 40), (0, 40), (0, 0)]);
    expect(read.last, closeTo(0, 1));
    expect(read[read.length - 3], closeTo(4, 1));
  });

  test('a walk that ends near where it begins does not start over', () {
    final w = _walk(_hairpin);
    final read =
        _walkAlong(w, [(-24, 0), (-24, 100), (0, 100), (0, 0), (0, -6)]);
    for (var i = 0; i <= 112; i++) {
      expect(read[i], closeTo(224 - 2 * i, 1), reason: 'fix $i');
    }
    expect(read.last, closeTo(6, 1));
  });

  test('a long gap between fixes lands where the runner now is', () {
    final w = _walk(_horseshoe)..toStartM(_at(-100, 0));
    expect(w.toStartM(_at(0, 150)), closeTo(150, 1));
  });

  test('the same fix twice changes nothing', () {
    final w = _walk(_horseshoe);
    final at = _at(-110, 50);
    final first = w.toStartM(at);
    expect(w.toStartM(at), first);
  });

  test('reset forgets where the runner was', () {
    final w = _walk(_hairpin);
    _walkAlong(w, [(-24, 0), (-24, 100), (0, 100), (0, 20)]);
    w.reset();
    expect(w.toStartM(_at(-24, 0)), closeTo(224, 1));
  });

  test('nothing to follow is no walk', () {
    expect(CourseWalkLeft.of(null), isNull);
    expect(CourseWalkLeft.of([_p(0, 0)]), isNull);
    expect(CourseWalkLeft.of([_p(0, 0), _p(0, 0)]), isNull);
    expect(CourseWalkLeft.of([_p(0, 0), (lat: double.nan, lng: 0)]), isNull);
  });

  test('a fix that is no position reads as the straight line it came with', () {
    final w = _walk(_horseshoe)..toStartM(_at(-100, 0));
    expect(
        w.toStartM(
            const CourseToStart(12, from: (lat: double.nan, lng: double.nan))),
        12);
    expect(w.toStartM(_at(-100, 2)), closeTo(498, 1));
  });
}
