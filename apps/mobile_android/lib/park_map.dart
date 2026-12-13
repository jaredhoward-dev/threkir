// Parks on a map: where each park's marker sits, and the light course
// preview the park lists read in place of a course's whole line. Pure.
//
// Parity pair with apps/web/src/lib/parks/park_map.ts for parkMarkerPoint,
// parseCoursePreview and coursePreviewExtent; the view, grouping and fit
// helpers there are web-only. Both read the markerCases and previewCases of
// fixtures/park_map_cases.json.

import 'dart:math' as math;

typedef ParkMapPoint = ({double lat, double lng});

typedef ParkMapBounds = ({
  double south,
  double west,
  double north,
  double east,
});

bool _usable(double? lat, double? lng) =>
    lat != null &&
    lng != null &&
    lat.isFinite &&
    lng.isFinite &&
    lat.abs() <= 90 &&
    lng.abs() <= 180;

/// Where a park's marker goes: its stored centroid, else the middle of the box
/// round every course line (most catalogue parks carry no centroid), else
/// nowhere.
ParkMapPoint? parkMarkerPoint(
  ({double? lat, double? lng})? centroid,
  List<List<({double? lat, double? lng})>> lines,
) {
  if (centroid != null && _usable(centroid.lat, centroid.lng)) {
    return (lat: centroid.lat!, lng: centroid.lng!);
  }
  var south = double.infinity;
  var north = double.negativeInfinity;
  var west = double.infinity;
  var east = double.negativeInfinity;
  for (final line in lines) {
    for (final p in line) {
      if (!_usable(p.lat, p.lng)) continue;
      south = math.min(south, p.lat!);
      north = math.max(north, p.lat!);
      west = math.min(west, p.lng!);
      east = math.max(east, p.lng!);
    }
  }
  if (south == double.infinity) return null;
  return (lat: (south + north) / 2, lng: (west + east) / 2);
}

/// A catalogue course's stored preview (`global_segments.preview`, decisions
/// § 2706): its line cut to at most 60 points, both ends kept, so the first is
/// the course start, and the box round the whole line (null when the stored
/// one is unreadable).
typedef CoursePreview = ({List<ParkMapPoint> line, ParkMapBounds? box});

double? _coordinate(Object? v) =>
    v is num && v.toDouble().isFinite ? v.toDouble() : null;

/// A stored course preview as the park lists read it: `{line: [[lat, lng],
/// ...], box: [south, west, north, east]}`. A line point that is not a usable
/// pair is dropped; the box is kept only when all four sides are usable and in
/// order. Null when the value is no object or its line keeps no point.
CoursePreview? parseCoursePreview(Object? raw) {
  if (raw is! Map) return null;
  final rawLine = raw['line'];
  final rawBox = raw['box'];
  final line = <ParkMapPoint>[];
  if (rawLine is List) {
    for (final p in rawLine) {
      if (p is! List || p.length != 2) continue;
      final lat = _coordinate(p[0]);
      final lng = _coordinate(p[1]);
      if (_usable(lat, lng)) line.add((lat: lat!, lng: lng!));
    }
  }
  if (line.isEmpty) return null;
  ParkMapBounds? box;
  if (rawBox is List && rawBox.length == 4) {
    final south = _coordinate(rawBox[0]);
    final west = _coordinate(rawBox[1]);
    final north = _coordinate(rawBox[2]);
    final east = _coordinate(rawBox[3]);
    if (_usable(south, west) &&
        _usable(north, east) &&
        south! <= north! &&
        west! <= east!) {
      box = (south: south, west: west, north: north, east: east);
    }
  }
  return (line: line, box: box);
}

/// The points that span a course for its park's marker ([parkMarkerPoint]):
/// the two corners of its box, which is the box round its whole line, else its
/// preview line; none without a preview.
List<ParkMapPoint> coursePreviewExtent(CoursePreview? preview) {
  if (preview == null) return const [];
  final b = preview.box;
  return b != null
      ? [(lat: b.south, lng: b.west), (lat: b.north, lng: b.east)]
      : preview.line;
}
