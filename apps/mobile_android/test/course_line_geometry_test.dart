import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import '../lib/course_line_geometry.dart';
import '../lib/run_stats.dart' show haversineMetres;

const _lat = 37.4;
const _lng = -78.4;

/// Metres per degree as the helper's own haversine measures them, so a
/// point placed [metres] north is exactly that far along the line.
final _mPerDegLat = haversineMetres(_lat, _lng, _lat + 1, _lng);
final _mPerDegLng = haversineMetres(_lat, _lng, _lat, _lng + 1);

CoursePoint _north(double metres, {double east = 0}) =>
    (lat: _lat + metres / _mPerDegLat, lng: _lng + east / _mPerDegLng);

/// A straight line north, [metres] long, in [steps] pieces.
List<CoursePoint> _straight(double metres, {int steps = 10}) => [
      for (var i = 0; i <= steps; i++) _north(metres * i / steps),
    ];

/// Metres per logical pixel at [zoom] near the test latitude.
double _mPerPx(double zoom) =>
    156543.03392 * math.cos(_lat * math.pi / 180) / math.pow(2, zoom);

double _px(CoursePoint a, CoursePoint b, double zoom) {
  final p = projectCoursePoint(a, zoom);
  final q = projectCoursePoint(b, zoom);
  return math.sqrt(math.pow(p.x - q.x, 2) + math.pow(p.y - q.y, 2));
}

void main() {
  group('courseLineWidth', () {
    test('3.5 dp at the framed zoom and further out', () {
      expect(courseLineWidth(14, 14), 3.5);
      expect(courseLineWidth(11, 14), 3.5);
    });

    test('grows to 6 dp two levels in and holds there', () {
      expect(courseLineWidth(15, 14), closeTo(4.75, 1e-9));
      expect(courseLineWidth(16, 14), 6);
      expect(courseLineWidth(19, 14), 6);
    });

    test('the casing is 2.5 dp wider: 6 dp under the framed line', () {
      expect(courseLineCasingWidth(courseLineWidth(14, 14)), 6);
      expect(courseLineCasingWidth(6), 8.5);
    });
  });

  group('placeCourseChevrons', () {
    test('a line shorter than one step carries no chevron', () {
      // 1 km at zoom 10 is about 7 px.
      expect(placeCourseChevrons(_straight(1000), zoom: 10), isEmpty);
    });

    test('one every 90 px of drawn line, the first a step in and none in '
        'the last half step', () {
      const zoom = 15.0;
      // 1 km is ~242 px at zoom 15 here: chevrons at 90 and 180 px only,
      // since 270 would be inside the last 45 px.
      final line = _straight(1000);
      final out = placeCourseChevrons(line, zoom: zoom);
      expect(out, hasLength(2));
      expect(_px(line.first, (lat: out[0].lat, lng: out[0].lng), zoom),
          closeTo(90, 0.5));
      expect(_px(line.first, (lat: out[1].lat, lng: out[1].lng), zoom),
          closeTo(180, 0.5));
    });

    test('zooming in one level doubles the count along the same line', () {
      final line = _straight(5000, steps: 50);
      final at14 = placeCourseChevrons(line, zoom: 14).length;
      final at15 = placeCourseChevrons(line, zoom: 15).length;
      expect(at14, greaterThan(2));
      // The first chevron a whole step in and none in the last half step
      // keep the count a little off exactly double.
      expect(at15, inInclusiveRange(2 * at14 - 2, 2 * at14 + 2));
    });

    test('a chevron points the way the line runs, in screen space', () {
      const zoom = 15.0;
      final north = placeCourseChevrons(_straight(1000), zoom: zoom);
      // Screen y grows downward, so northbound is -pi/2.
      expect(north.first.angleRadians, closeTo(-math.pi / 2, 1e-6));
      final east = placeCourseChevrons(
        [for (var i = 0; i <= 10; i++) _north(0, east: 100.0 * i)],
        zoom: zoom,
      );
      expect(east.first.angleRadians, closeTo(0, 1e-6));
    });

    test('a switchback drops the chevron that would land within 24 px of one '
        'already placed', () {
      const zoom = 15.0;
      // Out 1 km north, back on a path 5 px east of it: the return leg's
      // chevrons fall beside the outbound ones.
      final offset = 5 * _mPerPx(zoom);
      final line = [
        ..._straight(1000),
        for (var i = 10; i >= 0; i--) _north(1000 * i / 10, east: offset),
      ];
      final out = placeCourseChevrons(line, zoom: zoom);
      for (var i = 0; i < out.length; i++) {
        for (var j = i + 1; j < out.length; j++) {
          expect(
            _px((lat: out[i].lat, lng: out[i].lng),
                (lat: out[j].lat, lng: out[j].lng), zoom),
            greaterThanOrEqualTo(24),
          );
        }
      }
      // The return leg still gets its own chevrons where the outbound ones
      // are not: fewer than the four a 484 px line would otherwise carry.
      expect(out.length, inInclusiveRange(2, 3));
      // Both ways are kept: at 60 px of separation nothing is dropped.
      final apart = [
        ..._straight(1000),
        for (var i = 10; i >= 0; i--)
          _north(1000 * i / 10, east: 60 * _mPerPx(zoom)),
      ];
      expect(placeCourseChevrons(apart, zoom: zoom).length, greaterThan(3));
    });
  });

  test('a long trace seats its pills as the same line of few points does', () {
    CoursePillSize pill(int label) => (width: 40.0, height: 32.0);
    List<CourseDistanceMark> place(int steps) => placeCourseDistanceMarks(
        _straight(20000, steps: steps),
        zoom: 12,
        unitMetres: 1000,
        pillSize: pill);
    final few = place(40);
    final many = place(40000);
    expect(few, isNotEmpty);
    expect(many.map((m) => m.label), few.map((m) => m.label));
    for (var i = 0; i < few.length; i++) {
      expect(many[i].dx, closeTo(few[i].dx, 1));
      expect(many[i].dy, closeTo(few[i].dy, 1));
    }
  });

  group('placeCourseDistanceMarks', () {
    test('one mark per kilometre along the drawn line, numbered from 1', () {
      final line = _straight(3500, steps: 35);
      final out = placeCourseDistanceMarks(line, zoom: 16, unitMetres: 1000);
      expect([for (final m in out) m.label], [1, 2, 3]);
      expect(out[1].lat, closeTo(_lat + 2000 / _mPerDegLat, 1e-6));
    });

    test('miles when the reader reads miles', () {
      final line = _straight(5000, steps: 50);
      final out =
          placeCourseDistanceMarks(line, zoom: 16, unitMetres: 1609.344);
      expect([for (final m in out) m.label], [1, 2, 3]);
      expect(out.first.lat, closeTo(_lat + 1609.344 / _mPerDegLat, 1e-6));
    });

    test('the official distance places the marks on a line drawn short of '
        'it', () {
      // Drawn 4 km, measured 5 km: "5 km" lands at the end of the line.
      final line = _straight(4000, steps: 40);
      final out = placeCourseDistanceMarks(line,
          zoom: 16, unitMetres: 1000, officialDistanceM: 5000);
      expect([for (final m in out) m.label], [1, 2, 3, 4, 5]);
      expect(out.last.lat, closeTo(line.last.lat, 1e-6));
      expect(out.first.lat, closeTo(_lat + 800 / _mPerDegLat, 1e-6));
    });

    test('a lapped course marks one lap: the line is one lap of the official '
        'distance', () {
      final line = _straight(2000, steps: 20);
      final out = placeCourseDistanceMarks(line,
          zoom: 16, unitMetres: 1000, officialDistanceM: 6000, laps: 3);
      expect([for (final m in out) m.label], [1, 2]);
      expect(out.first.lat, closeTo(_lat + 1000 / _mPerDegLat, 1e-6));
    });

    test('an out-and-back marks the way out only', () {
      final line = [
        ..._straight(2100, steps: 21),
        for (var i = 20; i >= 0; i--) _north(2100 * i / 21),
      ];
      final out = placeCourseDistanceMarks(line,
          zoom: 16, unitMetres: 1000, outAndBack: true);
      expect([for (final m in out) m.label], [1, 2]);
      // Both on the way out.
      expect(out[1].lat, closeTo(_lat + 2000 / _mPerDegLat, 1e-6));
    });

    test('marks closer than 48 px keep the best ranked: the fifths first, '
        'then the even ones that still fit', () {
      final line = _straight(12000, steps: 120);
      // 1 km is ~30 px at zoom 12: neighbours are too close, so 5 and 10
      // are placed first, then 2, 8 and 12 (each 60 px or more from them);
      // 4 and 6 would sit within 48 px of one placed.
      final out = placeCourseDistanceMarks(line, zoom: 12, unitMetres: 1000);
      expect([for (final m in out) m.label], [2, 5, 8, 10, 12]);
      for (var i = 0; i < out.length; i++) {
        for (var j = i + 1; j < out.length; j++) {
          expect(
            _px((lat: out[i].lat, lng: out[i].lng),
                (lat: out[j].lat, lng: out[j].lng), 12),
            greaterThanOrEqualTo(48),
          );
        }
      }
      // Zoomed in, 1 km is ~242 px: every mark fits.
      expect(placeCourseDistanceMarks(line, zoom: 15, unitMetres: 1000),
          hasLength(12));
    });

    group('a pill too tall for the line', () {
      const large = (width: 62.0, height: 32.0);

      /// The box a mark's pill of [size] fills at [zoom].
      ({double left, double top, double right, double bottom}) box(
          CourseDistanceMark m, CoursePillSize size, double zoom) {
        final p = projectCoursePoint((lat: m.lat, lng: m.lng), zoom);
        return (
          left: p.x + m.dx - size.width / 2,
          top: p.y + m.dy - size.height / 2,
          right: p.x + m.dx + size.width / 2,
          bottom: p.y + m.dy + size.height / 2,
        );
      }

      void expectClear(List<CoursePoint> line, List<CourseDistanceMark> marks,
          CoursePillSize size, double zoom) {
        final boxes = [for (final m in marks) box(m, size, zoom)];
        for (var i = 0; i < boxes.length; i++) {
          for (var j = i + 1; j < boxes.length; j++) {
            final a = boxes[i];
            final b = boxes[j];
            expect(
              a.right <= b.left ||
                  b.right <= a.left ||
                  a.bottom <= b.top ||
                  b.bottom <= a.top,
              isTrue,
              reason: '${marks[i].label} and ${marks[j].label} overlap',
            );
          }
          for (var k = 1; k < line.length; k++) {
            final p = projectCoursePoint(line[k - 1], zoom);
            final q = projectCoursePoint(line[k], zoom);
            for (var t = 0; t <= 20; t++) {
              final x = p.x + (q.x - p.x) * t / 20;
              final y = p.y + (q.y - p.y) * t / 20;
              final b = boxes[i];
              expect(x > b.left && x < b.right && y > b.top && y < b.bottom,
                  isFalse,
                  reason: '${marks[i].label} covers the line');
            }
          }
        }
      }

      test('one that fits sits on the line, where it always did', () {
        final line = _straight(3500, steps: 35);
        final out = placeCourseDistanceMarks(line,
            zoom: 16,
            unitMetres: 1000,
            pillSize: (_) => (width: 40, height: 18));
        expect([for (final m in out) (m.label, m.dx, m.dy)],
            [(1, 0.0, 0.0), (2, 0.0, 0.0), (3, 0.0, 0.0)]);
      });

      test('one that does not stands beside it, 9 px off its point', () {
        final line = _straight(3500, steps: 35);
        final out = placeCourseDistanceMarks(line,
            zoom: 14, unitMetres: 1000, pillSize: (_) => large);
        expect([for (final m in out) m.label], [1, 2, 3]);
        for (final m in out) {
          expect(m.dx.abs(), 31 + 9);
          expect(m.dy, 0);
        }
        expectClear(line, out, large, 14);
      });

      test('on a loop it stands inside, or outside by no more than the '
          'framing, so a map framed on the course keeps it whole', () {
        // A 4 km square, its corners between the marks.
        final line = [
          _north(0),
          _north(500),
          _north(500, east: 1000),
          _north(-500, east: 1000),
          _north(-500),
          _north(0),
        ];
        const zoom = 14.0;
        final out = placeCourseDistanceMarks(line,
            zoom: zoom, unitMetres: 1000, pillSize: (_) => large);
        expect(out.length, greaterThan(1));
        // The best ranked is placed first, on the inside.
        final best = out.singleWhere((m) => m.label == 2);
        expect(best.dx, lessThan(0));
        expect(best.dy, 0);
        expectClear(line, out, large, zoom);
        final corner = projectCoursePoint(_north(500), zoom);
        final far = projectCoursePoint(_north(-500, east: 1000), zoom);
        for (final m in out) {
          final b = box(m, large, zoom);
          expect(b.left, greaterThan(corner.x - 28));
          expect(b.right, lessThan(far.x + 28));
          expect(b.top, greaterThan(corner.y - 28));
          expect(b.bottom, lessThan(far.y + 28));
        }
      });

      test('the gap grows with it, and a mark with no free side is left out',
          () {
        final line = _straight(12000, steps: 120);
        // About 60 px a kilometre: room for every pill at ordinary text, and
        // at twice the height the marks keep 85 px, so every other one goes.
        final out = placeCourseDistanceMarks(line,
            zoom: 13, unitMetres: 1000, pillSize: (_) => large);
        expect([for (final m in out) m.label], containsAll([5, 10]));
        expect(out.length, lessThan(8));
        expectClear(line, out, large, 13);

        // Legs 30 px apart either side of the middle one: no side is free.
        final gap = 30 * _mPerPx(16);
        final folded = [
          for (var leg = -4; leg <= 4; leg++)
            for (final at in leg.isEven ? [0.0, 1000.0] : [1000.0, 0.0])
              _north(at, east: leg * gap),
        ];
        final none = placeCourseDistanceMarks(folded,
            zoom: 16, unitMetres: 1000, pillSize: (_) => large);
        expectClear(folded, none, large, 16);
        expect(
            none.length,
            lessThan(placeCourseDistanceMarks(folded,
                    zoom: 16, unitMetres: 1000)
                .length));
      });
    });
  });

  group('checkpointTagGrowth', () {
    const base = (width: 30.0, height: 40.0);
    const full = (width: 60.0, height: 80.0);
    double at(double apartPx) => checkpointTagGrowth(
          zoom: math.log(apartPx) / math.ln2,
          onePxZoom: 0,
          base: base,
          full: full,
        );

    test('runs from an ordinary tag\'s diagonal apart to a grown one\'s', () {
      expect(at(10), 0);
      expect(at(50), closeTo(0, 1e-9));
      expect(at(75), closeTo(0.5, 1e-9));
      expect(at(100), closeTo(1, 1e-9));
      expect(at(5000), 1);
      final half = grownTagSize(base, full, 0.5);
      expect(half, (width: 45.0, height: 60.0));
    });

    test('a lone checkpoint grows fully, two on one spot not at all', () {
      for (final (points, growth) in [
        ([_north(0)], 1.0),
        ([_north(0), _north(0)], 0.0),
      ]) {
        expect(
            checkpointTagGrowth(
              zoom: 15,
              onePxZoom: checkpointNumbersZoom(points, minGapPx: 1),
              base: base,
              full: full,
            ),
            growth);
      }
    });

    test('nothing to grow is no growth', () {
      expect(
          checkpointTagGrowth(zoom: 20, onePxZoom: 0, base: base, full: base),
          0);
    });
  });

  group('seatDistanceMarks', () {
    List<CourseDistanceMark> marks(List<CoursePoint> line) =>
        placeCourseDistanceMarks(line,
            zoom: 22, unitMetres: 1000, minGapPx: 0);
    List<int> seated(List<CoursePoint> line, double zoom,
            {double width = 26}) =>
        [
          for (final m in seatDistanceMarks(marks(line), line,
              zoom: zoom,
              minGapPx: 28,
              onLineHeightPx: 26,
              pillSize: (_) => (width: width, height: 26)))
            m.label,
        ];
    final marathon = _straight(42000, steps: 420);

    test('keeps every pin when they already sit apart', () {
      expect(seated(marathon, 13), [for (var k = 1; k <= 42; k++) k]);
    });

    test('zoomed out, keeps the tens and drops what would touch them', () {
      final kept = seated(marathon, 9);
      expect(kept, containsAll([10, 20, 30, 40]));
      expect(kept, isNot(contains(5)));
      expect(kept.length, lessThan(12));
      expect(kept, [...kept]..sort());
    });

    test('drops the second leg of an out-and-back that lands on the first',
        () {
      final out = _straight(3000, steps: 30);
      final kept = seated([...out, ...out.reversed.skip(1)], 14);
      // 1 and 5 share a spot (km 1 out, km 5 back); 5 outranks 1.
      expect(kept, containsAll([3, 5]));
      expect(kept, isNot(contains(1)));
    });

    test('wide pins on the line keep their own width apart', () {
      // About 60 px a kilometre.
      expect(seated(marathon, 13, width: 70).length, lessThan(25));
    });
  });

  group('checkpoint numbers', () {
    test('fewer than two checkpoints always have room', () {
      expect(checkpointNumbersZoom(const []), double.negativeInfinity);
      expect(checkpointNumbersZoom([_north(100)]), double.negativeInfinity);
    });

    test('two on one spot never do', () {
      expect(checkpointNumbersZoom([_north(100), _north(100)]),
          double.infinity);
    });

    test('the zoom is where the closest pair reaches 24 px', () {
      final points = [_north(0), _north(100), _north(1000)];
      final z = checkpointNumbersZoom(points);
      expect(_px(points[0], points[1], z), closeTo(24, 1e-6));
      // A farther pair does not move it.
      expect(checkpointNumbersZoom([_north(0), _north(100)]), closeTo(z, 1e-9));
    });

    test('numbers appear at the zoom and stay until half a level further '
        'out', () {
      const z = 15.0;
      expect(checkpointNumbersShown(shown: false, zoom: 14.9, numbersZoom: z),
          isFalse);
      expect(checkpointNumbersShown(shown: false, zoom: 15, numbersZoom: z),
          isTrue);
      expect(checkpointNumbersShown(shown: true, zoom: 14.6, numbersZoom: z),
          isTrue);
      expect(checkpointNumbersShown(shown: true, zoom: 14.5, numbersZoom: z),
          isTrue);
      expect(checkpointNumbersShown(shown: true, zoom: 14.4, numbersZoom: z),
          isFalse);
    });
  });
}
