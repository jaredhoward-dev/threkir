// Parks on a map: where each park's marker sits, which markers a map view
// holds, how the markers group by place and what a tap on a group fits, and
// the light course preview the park lists read in place of a course's whole
// line. Pure.
//
// Parity pair with apps/web/src/lib/parks/park_map.ts. Both read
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

/// Whether a marker is inside a map view, edges included; a view whose west
/// is east of its east crosses the antimeridian.
bool pointInView(ParkMapPoint? point, ParkMapBounds view) {
  if (point == null) return false;
  if (point.lat < view.south || point.lat > view.north) return false;
  return view.west <= view.east
      ? point.lng >= view.west && point.lng <= view.east
      : point.lng >= view.west || point.lng <= view.east;
}

/// How many of the markers a map view holds.
int countInView(Iterable<ParkMapPoint?> points, ParkMapBounds view) =>
    points.where((p) => pointInView(p, view)).length;

typedef ParkScreenPoint = ({double x, double y});

/// Which markers' labels would overlap on screen, as groups of indices into
/// [points]. Every label is a [width] x [height] box anchored at its marker
/// the same way, so two overlap when they are less than a box apart on both
/// axes. Each marker, in the order given, joins the first group whose first
/// marker it overlaps, else starts one, so a caller lists first the markers
/// it most wants drawn whole, and a chain of near neighbours does not merge a
/// whole region into one group.
List<List<int>> groupOverlapping(
  List<ParkScreenPoint> points, {
  required double width,
  required double height,
}) {
  final groups = <List<int>>[];
  for (var i = 0; i < points.length; i++) {
    final p = points[i];
    List<int>? home;
    for (final g in groups) {
      final lead = points[g.first];
      if ((p.x - lead.x).abs() < width && (p.y - lead.y).abs() < height) {
        home = g;
        break;
      }
    }
    if (home != null) {
      home.add(i);
    } else {
      groups.add([i]);
    }
  }
  return groups;
}

/// The US Census Bureau's four regions, the parks map's level between the
/// United States and its states. DC is in the South; Alaska and Hawaii in
/// the West.
const List<(String, List<String>)> _censusRegions = [
  ('northeast', ['CT', 'ME', 'MA', 'NH', 'RI', 'VT', 'NJ', 'NY', 'PA']),
  (
    'midwest',
    ['IL', 'IN', 'MI', 'OH', 'WI', 'IA', 'KS', 'MN', 'MO', 'NE', 'ND', 'SD'],
  ),
  (
    'south',
    [
      'DE', 'DC', 'FL', 'GA', 'MD', 'NC', 'SC', 'VA', 'WV', //
      'AL', 'KY', 'MS', 'TN', 'AR', 'LA', 'OK', 'TX',
    ],
  ),
  (
    'west',
    ['AZ', 'CO', 'ID', 'MT', 'NV', 'NM', 'UT', 'WY', 'AK', 'CA', 'HI', 'OR', 'WA'],
  ),
];

/// The country of a park's `region_code`: the part before its dash (`US` of
/// `US-VA`).
String countryOf(String regionCode) {
  final dash = regionCode.indexOf('-');
  return dash < 0 ? regionCode : regionCode.substring(0, dash);
}

/// The census region of a US state's `region_code` (`northeast`, `midwest`,
/// `south` or `west`); null outside the US and for a US code in none (a
/// territory).
String? usCensusRegion(String regionCode) {
  if (countryOf(regionCode) != 'US') return null;
  final state = regionCode.length > 3 ? regionCode.substring(3) : '';
  for (final (region, states) in _censusRegions) {
    if (states.contains(state)) return region;
  }
  return null;
}

/// A level of the parks map's place hierarchy.
enum PlaceLevel { country, censusRegion, region, area, park }

/// One park as [groupByPlace] reads it: [at] is its point on screen, where
/// its marker's stem meets the map.
typedef PlacePark = ({
  String id,
  String name,
  String regionCode,
  int? courses,
  ParkScreenPoint at,
});

/// One marker on the parks map. `members` are indices into the parks given,
/// most courses first. `anchor` is the member the marker sits on: the one
/// nearest the middle of its members, so a group's marker lands among its
/// parks rather than on whichever park has the most courses (issue #1556).
/// `key` names the one place every member shares: a country code, a census
/// region, a `region_code`; null for an area (nearby parks in one state, or
/// neighbours that share no place below the world) and for a single park.
typedef PlaceGroup = ({
  PlaceLevel level,
  String? key,
  List<int> members,
  int anchor,
});

/// The marker sizes [groupByPlace] packs, in screen pixels: a single park's
/// chip is `width` wide, a group's count bubble `groupWidth`, and both are
/// `height` tall. Two markers overlap when their centres are nearer than half
/// their widths together across and than `height` down.
typedef PlaceBox = ({double width, double height, double groupWidth});

class _PlaceNode {
  final PlaceLevel level;
  final String? key;
  final int depth;
  final List<int> members;
  final bool isFinal;

  _PlaceNode(
    this.level,
    this.key,
    this.depth,
    this.members, {
    this.isFinal = false,
  });
}

/// The parks map's markers, grouped by place rather than by pixels: country,
/// then (in the US only) census region, then state, then within one state
/// the parks whose chips would overlap ([groupOverlapping], most courses
/// first). Starting from the countries, a marker splits into its children
/// only when the children's markers overlap neither one another nor any
/// other marker; children that overlap only some of their siblings merge,
/// and the merged marker is named by the one place all its parks share,
/// never by one of the merged places (issue #1556: "Colorado +4" held
/// California's parks). A state whose parks all overlap stays the state, and
/// a group of one is that park. Every marker sits on its anchor, the real
/// park nearest the middle of its members, so no marker lands where there
/// are no parks (issue #1548) and none sits on a far corner of its place
/// (issue #1556). [slide] says how far a marker `width` wide whose point is
/// at `x` is slid sideways to stay on the map (the chip edge clamp), so
/// markers are compared where they are drawn.
List<PlaceGroup> groupByPlace(
  List<PlacePark> parks,
  PlaceBox box, {
  double Function(double x, double width)? slide,
}) {
  double slideOf(double x, double width) => slide?.call(x, width) ?? 0;
  int byPriority(int a, int b) {
    final byCourses =
        (parks[b].courses ?? 0).compareTo(parks[a].courses ?? 0);
    if (byCourses != 0) return byCourses;
    final byName = parks[a].name.compareTo(parks[b].name);
    if (byName != 0) return byName;
    return parks[a].id.compareTo(parks[b].id);
  }

  final paths = [
    for (final p in parks)
      [
        (PlaceLevel.country, countryOf(p.regionCode)),
        if (usCensusRegion(p.regionCode) case final census?)
          (PlaceLevel.censusRegion, census),
        (PlaceLevel.region, p.regionCode),
      ],
  ];
  int anchorOf(List<int> members) {
    var x = 0.0;
    var y = 0.0;
    for (final i in members) {
      x += parks[i].at.x;
      y += parks[i].at.y;
    }
    x /= members.length;
    y /= members.length;
    var best = members.first;
    var bestD = double.infinity;
    for (final i in members) {
      final dx = parks[i].at.x - x;
      final dy = parks[i].at.y - y;
      final d = dx * dx + dy * dy;
      if (d < bestD) {
        best = i;
        bestD = d;
      }
    }
    return best;
  }

  double widthOf(_PlaceNode n) =>
      n.members.length == 1 ? box.width : box.groupWidth;
  ParkScreenPoint centreOf(_PlaceNode n) {
    final at = parks[anchorOf(n.members)].at;
    return (x: at.x + slideOf(at.x, widthOf(n)), y: at.y);
  }

  bool nodesOverlap(_PlaceNode a, _PlaceNode b) {
    final p = centreOf(a);
    final q = centreOf(b);
    return (p.x - q.x).abs() < (widthOf(a) + widthOf(b)) / 2 &&
        (p.y - q.y).abs() < box.height;
  }

  (PlaceLevel, String?) sharedPlace(List<int> members) {
    final first = paths[members.first];
    var shared = first.length;
    for (final i in members) {
      var d = 0;
      while (d < shared &&
          d < paths[i].length &&
          paths[i][d].$2 == first[d].$2) {
        d++;
      }
      shared = d;
    }
    return shared == 0 ? (PlaceLevel.area, null) : first[shared - 1];
  }

  List<_PlaceNode> childrenOf(
    List<int> members,
    int depth,
    PlaceLevel? level,
  ) {
    if (level == PlaceLevel.region) {
      return [
        for (final g in groupOverlapping(
          [
            for (final i in members)
              (
                x: parks[i].at.x + slideOf(parks[i].at.x, box.width),
                y: parks[i].at.y,
              ),
          ],
          width: box.width,
          height: box.height,
        ))
          _PlaceNode(
            g.length == 1 ? PlaceLevel.park : PlaceLevel.area,
            null,
            depth + 1,
            [for (final k in g) members[k]],
            isFinal: true,
          ),
      ];
    }
    final byKey = <String, _PlaceNode>{};
    for (final i in members) {
      final (stepLevel, stepKey) = paths[i][depth + 1];
      final node = byKey[stepKey];
      if (node != null) {
        node.members.add(i);
      } else {
        byKey[stepKey] = _PlaceNode(stepLevel, stepKey, depth + 1, [i]);
      }
    }
    return byKey.values.toList();
  }

  List<_PlaceNode> merge(List<_PlaceNode> nodes) {
    final groups = <List<int>>[];
    for (var i = 0; i < nodes.length; i++) {
      List<int>? home;
      for (final g in groups) {
        if (nodesOverlap(nodes[g.first], nodes[i])) {
          home = g;
          break;
        }
      }
      if (home != null) {
        home.add(i);
      } else {
        groups.add([i]);
      }
    }
    return [
      for (final g in groups)
        if (g.length == 1)
          nodes[g.first]
        else
          () {
            final members = [for (final k in g) ...nodes[k].members]
              ..sort(byPriority);
            final (level, key) = sharedPlace(members);
            return _PlaceNode(
              level,
              key,
              nodes[g.first].depth,
              members,
              isFinal: true,
            );
          }(),
    ];
  }

  final ordered = [for (var i = 0; i < parks.length; i++) i]..sort(byPriority);
  final markers = merge(childrenOf(ordered, -1, null));
  List<_PlaceNode>? split(int at) {
    final node = markers[at];
    if (node.isFinal || node.members.length == 1) return null;
    final children = childrenOf(node.members, node.depth, node.level);
    if (children.length == 1) {
      return node.level == PlaceLevel.region ? null : children;
    }
    final merged = merge(children);
    if (merged.length == 1) return null;
    for (final child in merged) {
      for (var j = 0; j < markers.length; j++) {
        if (j != at && nodesOverlap(child, markers[j])) return null;
      }
    }
    return merged;
  }

  var i = 0;
  while (i < markers.length) {
    final children = split(i);
    if (children != null) {
      markers.replaceRange(i, i + 1, children);
    } else {
      i++;
    }
  }
  return [
    for (final n in markers)
      n.members.length == 1
          ? (
              level: PlaceLevel.park,
              key: null,
              members: n.members,
              anchor: n.members.first,
            )
          : (
              level: n.level,
              key: n.key,
              members: n.members,
              anchor: anchorOf(n.members),
            ),
  ];
}

/// What the parks list sheet says about the parks in a map view: the one
/// place they all share (a state, else a US census region, else a country),
/// and how many parks each state holds, most first.
typedef PlaceSummary = ({
  ({PlaceLevel level, String key})? place,
  List<({String regionCode, int count})> regions,
});

PlaceSummary summarisePlaces(Iterable<String> regionCodes) {
  final counts = <String, int>{};
  for (final code in regionCodes) {
    counts[code] = (counts[code] ?? 0) + 1;
  }
  final regions = [
    for (final e in counts.entries) (regionCode: e.key, count: e.value),
  ]..sort((a, b) {
      final byCount = b.count.compareTo(a.count);
      return byCount != 0 ? byCount : a.regionCode.compareTo(b.regionCode);
    });
  if (regions.isEmpty) return (place: null, regions: regions);
  if (regions.length == 1) {
    return (
      place: (level: PlaceLevel.region, key: regions.first.regionCode),
      regions: regions,
    );
  }
  final census = usCensusRegion(regions.first.regionCode);
  if (census != null &&
      regions.every((r) => usCensusRegion(r.regionCode) == census)) {
    return (
      place: (level: PlaceLevel.censusRegion, key: census),
      regions: regions,
    );
  }
  final country = countryOf(regions.first.regionCode);
  if (regions.every((r) => countryOf(r.regionCode) == country)) {
    return (place: (level: PlaceLevel.country, key: country), regions: regions);
  }
  return (place: null, regions: regions);
}

/// A map's frame for [fitView]: its size, the room its markers and anything
/// over it need at each edge, the world's width in pixels at zoom 0 (512 on
/// MapLibre, 256 on flutter_map), and the zooms the answer is kept between.
typedef FitFrame = ({
  double width,
  double height,
  ({double top, double right, double bottom, double left}) padding,
  double tileSize,
  double minZoom,
  double maxZoom,
});

const double _maxMercatorLat = 85.0511287798066;

double _mercatorX(double lng) => (lng + 180) / 360;

double _mercatorY(double lat) {
  final phi = math.max(-_maxMercatorLat, math.min(_maxMercatorLat, lat)) *
      math.pi /
      180;
  return (1 - math.log(math.tan(math.pi / 4 + phi / 2)) / math.pi) / 2;
}

double _latOfMercatorY(double y) {
  final v = math.pi * (1 - 2 * y);
  return math.atan((math.exp(v) - math.exp(-v)) / 2) * 180 / math.pi;
}

/// The camera that shows exactly these parks inside the frame's padding: the
/// zoom at which their box fills the padded room, kept between `minZoom` and
/// `maxZoom`, and the centre that puts the box in the middle of that room. A
/// group marker's tap passes one zoom step above the map's as `minZoom`, so
/// the group always comes closer and splits. Null when there is no park or
/// every park is on one point, where no zoom can part them. Points are taken
/// as given, not across the antimeridian.
({ParkMapPoint center, double zoom})? fitView(
  List<ParkMapPoint> points,
  FitFrame frame,
) {
  if (points.isEmpty) return null;
  var minX = double.infinity;
  var maxX = double.negativeInfinity;
  var minY = double.infinity;
  var maxY = double.negativeInfinity;
  for (final p in points) {
    final x = _mercatorX(p.lng);
    final y = _mercatorY(p.lat);
    minX = math.min(minX, x);
    maxX = math.max(maxX, x);
    minY = math.min(minY, y);
    maxY = math.max(maxY, y);
  }
  final dx = maxX - minX;
  final dy = maxY - minY;
  if (dx == 0 && dy == 0) return null;
  final pad = frame.padding;
  final roomX = math.max(1.0, frame.width - pad.left - pad.right);
  final roomY = math.max(1.0, frame.height - pad.top - pad.bottom);
  final scale = math.min(
    dx > 0 ? roomX / dx : double.infinity,
    dy > 0 ? roomY / dy : double.infinity,
  );
  final fit = math.log(scale / frame.tileSize) / math.ln2;
  final zoom = math.min(frame.maxZoom, math.max(frame.minZoom, fit));
  final world = frame.tileSize * math.pow(2, zoom);
  final cx = (minX + maxX) / 2 - (pad.left - pad.right) / 2 / world;
  final cy = (minY + maxY) / 2 - (pad.top - pad.bottom) / 2 / world;
  return (center: (lat: _latOfMercatorY(cy), lng: cx * 360 - 180), zoom: zoom);
}
