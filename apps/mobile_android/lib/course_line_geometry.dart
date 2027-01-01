/// The maths under a course drawn as a line to follow (issue #1601, decisions
/// § 2920): how wide the line is at a zoom, where its direction chevrons and
/// distance marks go so they never crowd, and from what zoom the checkpoints
/// have room for their numbers. Everything is measured in logical pixels of
/// the Web Mercator grid at a zoom, the units flutter_map lays markers out in,
/// so a pan never changes an answer and a pinch changes it predictably. No
/// Flutter here; the widget in `widgets/course_line.dart` draws what this
/// places. The web draws its course line through MapLibre's own line symbols,
/// so this has no TS twin (`docs/architecture/parity_pairs.md`).
library;

import 'dart:math' as math;

import 'run_stats.dart' show haversineMetres;
import 'widgets/track_decorations.dart' show distanceMarkerRank;

typedef CoursePoint = ({double lat, double lng});

/// The line's width at the zoom the whole course is framed at.
const double kCourseLineWidthDp = 3.5;

/// The line's width from [kCourseLineWidthGrowZooms] levels in.
const double kCourseLineWidthMaxDp = 6;

/// How many zoom levels in from the framed zoom the line takes to grow from
/// [kCourseLineWidthDp] to [kCourseLineWidthMaxDp].
const double kCourseLineWidthGrowZooms = 2;

/// How much wider than the line its dark casing is drawn, so a 1.25 dp edge
/// shows either side: 6 dp under the 3.5 dp framed line.
const double kCourseLineCasingExtraDp = 2.5;

/// Screen distance along the line between two direction chevrons.
const double kCourseChevronSpacingPx = 90;

/// The least two chevrons may be apart on screen: a switchback brings the
/// line back past a chevron already placed, and the second is dropped.
const double kCourseChevronMinGapPx = 24;

/// The least two distance marks may be apart on screen.
const double kCourseMarkMinGapPx = 48;

/// The height of the room a distance mark has on the line itself. A pill that
/// needs more, at the reader's larger text, stands beside the line instead.
const double kCourseMarkOnLineHeightPx = 18;

/// How far from its point on the line a pill beside the line stands: past the
/// widest casing and a chevron's arrowhead, and further only where the line
/// bends into every nearer seat.
const List<double> kCourseMarkBesideGapsPx = [9, 14, 20];

/// The least room between a pill beside the line and any part of the line.
const double kCourseMarkLineClearPx = 6;

/// The least room between two pills beside the line.
const double kCourseMarkPillGapPx = 4;

/// The least room between two pills on the line.
const double _onLinePillGapPx = 2;

/// How many segments of a line share one bounding box in the seat search.
const int _stretchSegments = 64;

/// The room every course map frames its course with.
const double kCourseFramePaddingPx = 28;

/// Screen distance between neighbouring checkpoints from which their dots
/// become numbered tags.
const double kCheckpointNumbersGapPx = 24;

/// How far back out the camera must go, past the zoom that gave the numbers
/// room, before they become dots again, so a pinch resting on the threshold
/// does not flicker.
const double kCheckpointNumbersHysteresisZoom = 0.5;

/// The width of a course line at [zoom] when the whole course frames at
/// [framedZoom]: [kCourseLineWidthDp] there and further out, growing to
/// [kCourseLineWidthMaxDp] over [kCourseLineWidthGrowZooms] levels in.
double courseLineWidth(double zoom, double framedZoom) {
  final t = ((zoom - framedZoom) / kCourseLineWidthGrowZooms).clamp(0.0, 1.0);
  return kCourseLineWidthDp + (kCourseLineWidthMaxDp - kCourseLineWidthDp) * t;
}

/// The casing under a line [lineWidth] wide.
double courseLineCasingWidth(double lineWidth) =>
    lineWidth + kCourseLineCasingExtraDp;

/// [p] on the Web Mercator grid at [zoom], in logical pixels of 256 px tiles:
/// x to the east, y to the south.
({double x, double y}) projectCoursePoint(CoursePoint p, double zoom) {
  final worldPx = 256 * math.pow(2, zoom).toDouble();
  final sinLat = math.sin(p.lat * math.pi / 180).clamp(-0.9999, 0.9999);
  return (
    x: (p.lng + 180) / 360 * worldPx,
    y: (0.5 - math.log((1 + sinLat) / (1 - sinLat)) / (4 * math.pi)) * worldPx,
  );
}

double _distance(({double x, double y}) a, ({double x, double y}) b) {
  final dx = a.x - b.x;
  final dy = a.y - b.y;
  return math.sqrt(dx * dx + dy * dy);
}

/// A direction chevron on the line: where, and the angle (radians, screen
/// space, clockwise from east) a glyph pointing east is turned by.
class CourseChevron {
  final double lat;
  final double lng;
  final double angleRadians;
  const CourseChevron({
    required this.lat,
    required this.lng,
    required this.angleRadians,
  });
}

/// Direction chevrons along [line] at [zoom]: one every [spacingPx] of drawn
/// line on screen, the first a whole step in and the last at least half a
/// step before the end so none sits under the start or finish marker, and
/// none within [minGapPx] of a chevron already placed, which is what keeps a
/// tight loop or a switchback from piling arrows on itself.
List<CourseChevron> placeCourseChevrons(
  List<CoursePoint> line, {
  required double zoom,
  double spacingPx = kCourseChevronSpacingPx,
  double minGapPx = kCourseChevronMinGapPx,
}) {
  final out = <CourseChevron>[];
  if (line.length < 2 || spacingPx <= 0) return out;
  final px = [for (final p in line) projectCoursePoint(p, zoom)];
  var total = 0.0;
  for (var i = 1; i < px.length; i++) {
    total += _distance(px[i - 1], px[i]);
  }
  if (total < spacingPx) return out;
  final placed = <({double x, double y})>[];
  final last = total - spacingPx / 2;
  var cumulative = 0.0;
  var next = spacingPx;
  for (var i = 1; i < px.length; i++) {
    final seg = _distance(px[i - 1], px[i]);
    while (seg > 0 && cumulative + seg >= next && next <= last) {
      final t = (next - cumulative) / seg;
      final at = (
        x: px[i - 1].x + (px[i].x - px[i - 1].x) * t,
        y: px[i - 1].y + (px[i].y - px[i - 1].y) * t,
      );
      next += spacingPx;
      if (placed.any((q) => _distance(at, q) < minGapPx)) continue;
      placed.add(at);
      out.add(CourseChevron(
        lat: line[i - 1].lat + (line[i].lat - line[i - 1].lat) * t,
        lng: line[i - 1].lng + (line[i].lng - line[i - 1].lng) * t,
        angleRadians:
            math.atan2(px[i].y - px[i - 1].y, px[i].x - px[i - 1].x),
      ));
    }
    cumulative += seg;
  }
  return out;
}

/// A distance mark on the line: where, the whole number of units it stands
/// for (1, 2, 3 ...), and how far on screen its pill's centre is from there:
/// nothing at ordinary text, where the pill sits on the line.
class CourseDistanceMark {
  final double lat;
  final double lng;
  final int label;
  final double dx;
  final double dy;
  const CourseDistanceMark({
    required this.lat,
    required this.lng,
    required this.label,
    this.dx = 0,
    this.dy = 0,
  });
}

/// The size of a pill on screen.
typedef CoursePillSize = ({double width, double height});

typedef _Box = ({double left, double top, double right, double bottom});

/// Whether the segment from [a] to [b] passes within [clear] of [box].
bool _segmentMeetsBox(({double x, double y}) a, ({double x, double y}) b,
    _Box box, double clear) {
  final left = box.left - clear;
  final right = box.right + clear;
  final top = box.top - clear;
  final bottom = box.bottom + clear;
  if (math.max(a.x, b.x) < left ||
      math.min(a.x, b.x) > right ||
      math.max(a.y, b.y) < top ||
      math.min(a.y, b.y) > bottom) {
    return false;
  }
  var from = 0.0;
  var to = 1.0;
  for (final (start, delta, low, high) in [
    (a.x, b.x - a.x, left, right),
    (a.y, b.y - a.y, top, bottom),
  ]) {
    if (delta == 0) continue;
    final t1 = (low - start) / delta;
    final t2 = (high - start) / delta;
    from = math.max(from, math.min(t1, t2));
    to = math.min(to, math.max(t1, t2));
  }
  return from <= to;
}

/// Distance marks along [line] at [zoom], one every [unitMetres] of the
/// course, thinned so no two are closer than [minGapPx] on screen: the
/// marks that survive are chosen best rank first (`distanceMarkerRank`:
/// every tenth, then every fifth, then the even ones), so a long course
/// zoomed to fit keeps "5 km" and "10 km" and drops "7 km".
///
/// With [officialDistanceM], the course's measured length, each mark sits
/// where that distance falls on a line whose drawn length differs from it
/// (a traced course is a little short of the sign), as `courseDistanceScale`
/// places the run map's badges. Marks cover one pass over the ground, as the
/// web course page's badges do: with [laps] above one the line is one lap
/// and the official distance all of them, so the line stands for a lap's
/// share; an [outAndBack] line is drawn there and back, so marks stop at the
/// turn. Every later pass runs the same ground.
///
/// [pillSize] measures a mark's pill at the reader's text size. One taller
/// than [kCourseMarkOnLineHeightPx] would hide the line it marks, so it stands
/// beside its point: square to it if it can, else at a corner, the side
/// nearest the middle of the course first, where it covers neither the line
/// nor a pill already placed and stays on a map framed round the course. The
/// gap grows with the pill. A mark with no free side is left out until the
/// reader zooms in, as one too close to its neighbour is.
List<CourseDistanceMark> placeCourseDistanceMarks(
  List<CoursePoint> line, {
  required double zoom,
  required double unitMetres,
  double? officialDistanceM,
  int? laps,
  bool outAndBack = false,
  double minGapPx = kCourseMarkMinGapPx,
  CoursePillSize Function(int label)? pillSize,
}) {
  if (line.length < 2 || unitMetres <= 0) return const [];
  var lineM = 0.0;
  for (var i = 1; i < line.length; i++) {
    lineM += haversineMetres(
        line[i - 1].lat, line[i - 1].lng, line[i].lat, line[i].lng);
  }
  if (lineM <= 0) return const [];
  final lapCount = laps != null && laps > 1 ? laps : 1;
  // Real metres the drawn line stands for, and how far along them to mark.
  final drawnM = officialDistanceM != null && officialDistanceM > 0
      ? officialDistanceM / lapCount
      : lineM;
  final markToM = outAndBack ? drawnM / 2 : drawnM;
  // Metres along the drawn line per real metre run.
  final scale = lineM / drawnM;
  final all = <CourseDistanceMark>[];
  var cumulative = 0.0;
  var label = 1;
  var next = unitMetres * scale;
  for (var i = 1;
      i < line.length && label * unitMetres <= markToM + 0.5;
      i++) {
    final seg = haversineMetres(
        line[i - 1].lat, line[i - 1].lng, line[i].lat, line[i].lng);
    // A hair of slack, so a mark due at the line's very end is placed.
    while (seg > 0 &&
        cumulative + seg >= next - 1e-6 &&
        label * unitMetres <= markToM + 0.5) {
      final t = (next - cumulative) / seg;
      all.add(CourseDistanceMark(
        lat: line[i - 1].lat + (line[i].lat - line[i - 1].lat) * t,
        lng: line[i - 1].lng + (line[i].lng - line[i - 1].lng) * t,
        label: label,
      ));
      label++;
      next = label * unitMetres * scale;
    }
    cumulative += seg;
  }
  return seatDistanceMarks(all, line,
      zoom: zoom,
      minGapPx: minGapPx,
      onLineHeightPx: kCourseMarkOnLineHeightPx,
      pillSize: pillSize);
}

/// The [marks] that have room at [zoom] and where each one's pill stands,
/// for a course's distance marks and a finished run's numbered pins alike:
/// best rank first, none closer than [minGapPx] to another or overlapping it,
/// and a pill taller than [onLineHeightPx] beside [line], as
/// [placeCourseDistanceMarks] describes. Returned in the input order.
List<CourseDistanceMark> seatDistanceMarks(
  List<CourseDistanceMark> marks,
  List<CoursePoint> line, {
  required double zoom,
  required double minGapPx,
  required double onLineHeightPx,
  CoursePillSize Function(int label)? pillSize,
}) {
  final order = List<int>.generate(marks.length, (i) => i)
    ..sort((a, b) {
      final byRank = distanceMarkerRank(marks[a].label)
          .compareTo(distanceMarkerRank(marks[b].label));
      return byRank != 0 ? byRank : marks[a].label.compareTo(marks[b].label);
    });
  final placed = <({({double x, double y}) at, double width})>[];
  final keep = List<CourseDistanceMark?>.filled(marks.length, null);
  late final px = _drawnPoints(line, zoom);
  late final bounds = _boundsOf(px);
  late final stretches = [
    for (var k = 1; k < px.length; k += _stretchSegments)
      (
        from: k,
        box: _boundsOf(
            px.sublist(k - 1, math.min(k + _stretchSegments, px.length))),
      ),
  ];
  final pills = <_Box>[];
  for (final i in order) {
    final mark = marks[i];
    final p = projectCoursePoint((lat: mark.lat, lng: mark.lng), zoom);
    final size = pillSize?.call(mark.label);
    final width = size?.width ?? 0;
    final beside = size != null && size.height > onLineHeightPx;
    final gap = beside ? minGapPx * size.height / onLineHeightPx : minGapPx;
    if (placed.any((q) =>
        _distance(p, q.at) <
        (beside
            ? gap
            : math.max(gap, (width + q.width) / 2 + _onLinePillGapPx)))) {
      continue;
    }
    if (!beside) {
      placed.add((at: p, width: width));
      keep[i] = mark;
      continue;
    }
    final seat = _pillSeat(p, size, px, bounds, stretches, pills);
    if (seat == null) continue;
    placed.add((at: p, width: width));
    pills.add(_boxAt(p, seat, size));
    keep[i] = CourseDistanceMark(
      lat: mark.lat,
      lng: mark.lng,
      label: mark.label,
      dx: seat.x,
      dy: seat.y,
    );
  }
  return keep.nonNulls.toList();
}

/// The [line] at [zoom] without the points that fall within half a pixel of the
/// one before: zoomed far out, a long trace is thousands of points on a few
/// pixels, and every pin would be tried against all of them.
List<({double x, double y})> _drawnPoints(List<CoursePoint> line, double zoom) {
  final out = <({double x, double y})>[];
  for (var i = 0; i < line.length; i++) {
    final q = projectCoursePoint(line[i], zoom);
    if (i == 0 || i == line.length - 1 || _distance(out.last, q) >= 0.5) {
      out.add(q);
    }
  }
  return out;
}

bool _boxesMeet(_Box a, _Box b, double gap) =>
    a.left < b.right + gap &&
    a.right > b.left - gap &&
    a.top < b.bottom + gap &&
    a.bottom > b.top - gap;

_Box _boundsOf(List<({double x, double y})> px) {
  var left = double.infinity;
  var right = double.negativeInfinity;
  var top = double.infinity;
  var bottom = double.negativeInfinity;
  for (final q in px) {
    left = math.min(left, q.x);
    right = math.max(right, q.x);
    top = math.min(top, q.y);
    bottom = math.max(bottom, q.y);
  }
  return (left: left, top: top, right: right, bottom: bottom);
}

_Box _boxAt(({double x, double y}) p, ({double x, double y}) offset,
        CoursePillSize size) =>
    (
      left: p.x + offset.x - size.width / 2,
      top: p.y + offset.y - size.height / 2,
      right: p.x + offset.x + size.width / 2,
      bottom: p.y + offset.y + size.height / 2,
    );

/// Where a pill of [size] stands beside [p], as its centre's offset, or null
/// when every side meets the line [px], one of [pills] or the framed map's edge.
({double x, double y})? _pillSeat(
  ({double x, double y}) p,
  CoursePillSize size,
  List<({double x, double y})> px,
  _Box bounds,
  List<({int from, _Box box})> stretches,
  List<_Box> pills,
) {
  final middle = (
    x: (bounds.left + bounds.right) / 2 - p.x,
    y: (bounds.top + bounds.bottom) / 2 - p.y,
  );
  final reach = math.max(
              bounds.right - bounds.left, bounds.bottom - bounds.top) /
          2 +
      kCourseFramePaddingPx;
  final seats = <({double x, double y})>[];
  for (final gap in kCourseMarkBesideGapsPx) {
    final x = size.width / 2 + gap;
    final y = size.height / 2 + gap;
    seats.addAll([
      (x: x, y: 0.0),
      (x: -x, y: 0.0),
      (x: 0.0, y: -y),
      (x: 0.0, y: y),
      (x: x, y: -y),
      (x: -x, y: -y),
      (x: x, y: y),
      (x: -x, y: y),
    ]);
  }
  final order = List<int>.generate(seats.length, (i) => i)
    ..sort((a, b) {
      final four = (a ~/ 4).compareTo(b ~/ 4);
      if (four != 0) return four;
      final d = _distance(seats[a], middle).compareTo(_distance(seats[b], middle));
      return d != 0 ? d : a.compareTo(b);
    });
  // Only the segments any seat could meet, found by stretch: an ultra's trace
  // has tens of thousands, and a pinch places every pin again each frame.
  final around = _boxAt(p, (x: 0.0, y: 0.0), (
    width: 2 * (size.width + kCourseMarkBesideGapsPx.last),
    height: 2 * (size.height + kCourseMarkBesideGapsPx.last),
  ));
  final near = [
    for (final (:from, :box) in stretches)
      if (_boxesMeet(box, around, kCourseMarkLineClearPx))
        for (var k = from;
            k < math.min(from + _stretchSegments, px.length);
            k++)
          if (_segmentMeetsBox(px[k - 1], px[k], around, kCourseMarkLineClearPx))
            k,
  ];
  for (final i in order) {
    if ((seats[i].x - middle.x).abs() + size.width / 2 > reach ||
        (seats[i].y - middle.y).abs() + size.height / 2 > reach) {
      continue;
    }
    final box = _boxAt(p, seats[i], size);
    if (pills.any((o) => _boxesMeet(box, o, kCourseMarkPillGapPx))) continue;
    if (!near.any((k) =>
        _segmentMeetsBox(px[k - 1], px[k], box, kCourseMarkLineClearPx))) {
      return seats[i];
    }
  }
  return null;
}

/// The zoom from which every pair of [checkpoints] is [minGapPx] apart on
/// screen, so each has room for its number: negative infinity with fewer
/// than two (always room), positive infinity when two share a spot (never).
/// Screen distance doubles per zoom level, so the answer is one logarithm of
/// the closest pair's distance at zoom 0.
double checkpointNumbersZoom(
  List<CoursePoint> checkpoints, {
  double minGapPx = kCheckpointNumbersGapPx,
}) {
  if (checkpoints.length < 2) return double.negativeInfinity;
  final px = [for (final c in checkpoints) projectCoursePoint(c, 0)];
  var closest = double.infinity;
  for (var i = 0; i < px.length; i++) {
    for (var j = i + 1; j < px.length; j++) {
      closest = math.min(closest, _distance(px[i], px[j]));
    }
  }
  if (closest <= 0) return double.infinity;
  return math.log(minGapPx / closest) / math.ln2;
}

/// Whether the checkpoints show their numbers at [zoom], given whether they
/// [shown] them before: numbers appear at [numbersZoom] and stay until the
/// camera is [kCheckpointNumbersHysteresisZoom] further out than that.
bool checkpointNumbersShown({
  required bool shown,
  required double zoom,
  required double numbersZoom,
}) =>
    shown
        ? zoom >= numbersZoom - kCheckpointNumbersHysteresisZoom
        : zoom >= numbersZoom;

/// How far checkpoint tags grow at [zoom] from [base], the widest tag at
/// ordinary text, to [full], the widest at the reader's text: 1 where the
/// closest two are far enough apart that grown tags cannot meet, 0 where they
/// have no more room than tags of [base] need. [onePxZoom] is the zoom those
/// two are one pixel apart at ([checkpointNumbersZoom] with a gap of 1).
double checkpointTagGrowth({
  required double zoom,
  required double onePxZoom,
  required CoursePillSize base,
  required CoursePillSize full,
}) {
  double diagonal(CoursePillSize s) =>
      math.sqrt(s.width * s.width + s.height * s.height);
  final from = diagonal(base);
  final to = diagonal(full);
  if (to <= from) return 0;
  final apart = math.pow(2, zoom - onePxZoom);
  return ((apart - from) / (to - from)).clamp(0.0, 1.0).toDouble();
}

/// The size [growth] of the way from [base] to [full].
CoursePillSize grownTagSize(
  CoursePillSize base,
  CoursePillSize full,
  double growth,
) =>
    (
      width: base.width + (full.width - base.width) * growth,
      height: base.height + (full.height - base.height) * growth,
    );

/// The widest and the tallest of [sizes] as one size.
CoursePillSize widestTagSize(Iterable<CoursePillSize> sizes) => sizes.fold(
      (width: 0, height: 0),
      (a, b) => (
        width: math.max(a.width, b.width),
        height: math.max(a.height, b.height),
      ),
    );
