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

/// A distance mark on the line: where, and the whole number of units it
/// stands for (1, 2, 3 ...).
class CourseDistanceMark {
  final double lat;
  final double lng;
  final int label;
  const CourseDistanceMark({
    required this.lat,
    required this.lng,
    required this.label,
  });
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
List<CourseDistanceMark> placeCourseDistanceMarks(
  List<CoursePoint> line, {
  required double zoom,
  required double unitMetres,
  double? officialDistanceM,
  int? laps,
  bool outAndBack = false,
  double minGapPx = kCourseMarkMinGapPx,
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
  final order = List<int>.generate(all.length, (i) => i)
    ..sort((a, b) {
      final byRank = distanceMarkerRank(all[a].label)
          .compareTo(distanceMarkerRank(all[b].label));
      return byRank != 0 ? byRank : all[a].label.compareTo(all[b].label);
    });
  final placed = <({double x, double y})>[];
  final keep = List<bool>.filled(all.length, false);
  for (final i in order) {
    final p = projectCoursePoint((lat: all[i].lat, lng: all[i].lng), zoom);
    if (placed.every((q) => _distance(p, q) >= minGapPx)) {
      placed.add(p);
      keep[i] = true;
    }
  }
  return [
    for (var i = 0; i < all.length; i++)
      if (keep[i]) all[i],
  ];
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
