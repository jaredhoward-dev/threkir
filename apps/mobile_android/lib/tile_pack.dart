import 'dart:math';

/// Pure slippy-map tile choice for offline tile packs. Dart twin of
/// `apps/web/src/lib/routes/tile_pack.ts` — keep the two in lockstep
/// (algorithm, edge cases, test counts).
///
/// The actual tile fetch + disk write lives in `offline_tile_pack.dart`; this
/// pure layer just turns a route's line into the `{z,x,y}` tiles along it, and
/// caps the count so a huge route can't blow up disk (decisions §170).

typedef TilePoint = ({double lat, double lng});

class TileCoord {
  const TileCoord(this.z, this.x, this.y);
  final int z;
  final int x;
  final int y;

  @override
  bool operator ==(Object other) =>
      other is TileCoord && other.z == z && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(z, x, y);

  @override
  String toString() => '$z/$x/$y';
}

/// Street detail. Deeper maps enlarge these tiles rather than store their own:
/// each further zoom would double the tiles taken from the provider.
const int kPackMaxZoom = 16;

/// The zoom every pack goes down to. A route too long to fit the screen here
/// goes lower, to the zoom that shows all of it.
const int kPackMinZoom = 12;

/// Per-pack hard ceiling. Guards against a pathological line silently
/// downloading gigabytes.
const int kMaxTilesPerPack = 5000;

const double _maxMercatorLat = 85.05112878;

/// How far each side of the line is covered, in tiles of that zoom. At zoom 16
/// half a tile is 150 to 300 m, room to leave the route and still see where
/// you are; the shallower zooms only have to fill in behind it.
double _marginAt(int z) => z == kPackMaxZoom ? 0.5 : 0.25;

/// Every tile within the margin of [line], shallowest zoom first so a download
/// that stops early still covers the whole route. Throws a [StateError] once
/// the count passes [maxTiles], and an [ArgumentError] for a point that is not
/// finite.
List<TileCoord> tilesForRoute(
  Iterable<TilePoint> line, {
  int maxTiles = kMaxTilesPerPack,
}) {
  final points = _worldPoints(line);
  final tiles = <TileCoord>[];
  for (var z = _lowestZoom(points); z <= kPackMaxZoom; z++) {
    tiles.addAll(_tilesAlong(points, z, maxTiles - tiles.length));
  }
  return tiles;
}

/// The line on a world one unit across, unrolled so a step over the
/// antimeridian is a short step and not a trip round the planet.
List<Point<double>> _worldPoints(Iterable<TilePoint> line) {
  final out = <Point<double>>[];
  for (final (:lat, :lng) in line) {
    if (!lat.isFinite || !lng.isFinite) {
      throw ArgumentError('route point is not finite: $lat, $lng');
    }
    var x = (lng + 180) / 360;
    if (out.isNotEmpty) x -= (x - out.last.x + 0.5).floorToDouble();
    final rad = min(_maxMercatorLat, max(-_maxMercatorLat, lat)) * pi / 180;
    final y = (1 - log(tan(rad) + 1 / cos(rad)) / pi) / 2;
    out.add(Point(x, y));
  }
  return out;
}

int _lowestZoom(List<Point<double>> points) {
  var minX = double.infinity, maxX = double.negativeInfinity;
  var minY = double.infinity, maxY = double.negativeInfinity;
  for (final p in points) {
    minX = min(minX, p.x);
    maxX = max(maxX, p.x);
    minY = min(minY, p.y);
    maxY = max(maxY, p.y);
  }
  final span = max(maxX - minX, maxY - minY);
  var z = kPackMinZoom;
  while (z > 0 && span * (1 << z) > 1) {
    z--;
  }
  return z;
}

List<TileCoord> _tilesAlong(List<Point<double>> points, int z, int budget) {
  final n = 1 << z;
  final margin = _marginAt(z);
  final tiles = <TileCoord>{};
  int? lastX0, lastX1, lastY0, lastY1;
  for (var i = 0; i < points.length; i++) {
    final to = points[i];
    final from = points[max(0, i - 1)];
    final steps = max(
        1, (max((to.x - from.x).abs(), (to.y - from.y).abs()) * n * 4).ceil());
    for (var s = 1; s <= steps; s++) {
      final x = (from.x + (to.x - from.x) * s / steps) * n;
      final y = (from.y + (to.y - from.y) * s / steps) * n;
      final x0 = (x - margin).floor();
      final x1 = (x + margin).floor();
      final y0 = max(0, (y - margin).floor());
      final y1 = min(n - 1, (y + margin).floor());
      if (x0 == lastX0 && x1 == lastX1 && y0 == lastY0 && y1 == lastY1) {
        continue;
      }
      (lastX0, lastX1, lastY0, lastY1) = (x0, x1, y0, y1);
      for (var tx = x0; tx <= x1; tx++) {
        for (var ty = y0; ty <= y1; ty++) {
          if (tiles.add(TileCoord(z, tx % n, ty)) && tiles.length > budget) {
            throw StateError(
                'tile pack would need more than its cap, reached at zoom $z');
          }
        }
      }
    }
  }
  return tiles.toList();
}
