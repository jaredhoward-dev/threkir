import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import '../lib/tile_pack.dart';

/// Mirror of `apps/web/src/lib/routes/tile_pack.test.ts`. Keep the cases in
/// lockstep. Pure slippy-map math, so both platforms must choose identical
/// tiles.

/// A wavy loop of about [km] around a made-up centre.
List<TilePoint> _loop(double km) {
  final radius = km / (2 * pi) / 1.07;
  return List.generate(721, (i) {
    final a = i / 720 * 2 * pi;
    final r = radius * (1 + 0.15 * sin(5 * a));
    return (
      lat: 40 + r * sin(a) / 111.2,
      lng: -100 + r * cos(a) / (111.2 * cos(40 * pi / 180)),
    );
  });
}

const List<TilePoint> _diagonal = [
  (lat: 40, lng: -100),
  (lat: 40.2, lng: -99.75),
];

TileCoord _tileAt(TilePoint p, int z) {
  final n = 1 << z;
  final rad = p.lat * pi / 180;
  return TileCoord(
    z,
    ((p.lng + 180) / 360 * n).floor(),
    ((1 - log(tan(rad) + 1 / cos(rad)) / pi) / 2 * n).floor(),
  );
}

void main() {
  test(
      'every point of the line is covered at every zoom, with no tile twice',
      () {
    final line = _loop(10);
    final tiles = tilesForRoute(line);
    final have = tiles.toSet();
    expect(have.length, tiles.length);
    for (var z = kPackMinZoom; z <= kPackMaxZoom; z++) {
      expect(have.containsAll([for (final p in line) _tileAt(p, z)]), isTrue,
          reason: 'zoom $z');
    }
  });

  test('a stretch between two far-apart points is covered too', () {
    expect(tilesForRoute(_diagonal),
        contains(_tileAt((lat: 40.1, lng: -99.875), kPackMaxZoom)));
  });

  test('the tiles follow the line, not the box around it', () {
    final tiles = tilesForRoute(_diagonal);
    expect(tiles,
        isNot(contains(_tileAt((lat: 40.2, lng: -100), kPackMaxZoom))));
    expect(tiles,
        isNot(contains(_tileAt((lat: 40, lng: -99.75), kPackMaxZoom))));
  });

  test('ground 100 m off the line is covered at street zoom', () {
    final have =
        tilesForRoute([(lat: 40, lng: -100), (lat: 40, lng: -99.9)]).toSet();
    for (var i = 0; i <= 100; i++) {
      final lng = -100 + i * 0.001;
      expect(have,
          contains(_tileAt((lat: 40 + 100 / 111200, lng: lng), kPackMaxZoom)));
      expect(have,
          contains(_tileAt((lat: 40 - 100 / 111200, lng: lng), kPackMaxZoom)));
    }
  });

  test('tiles come shallowest zoom first', () {
    final zooms = [for (final t in tilesForRoute(_loop(10))) t.z];
    expect(zooms, [...zooms]..sort());
    expect(zooms.first, kPackMinZoom);
  });

  test(
      'a route too long for the lowest zoom goes down to one that shows it all',
      () {
    final tiles = tilesForRoute(_loop(160));
    expect(tiles.first.z, 9);
    expect(tiles.where((t) => t.z == 9).length, lessThanOrEqualTo(4));
  });

  test('tile counts for a 5 km, a marathon and a 100-mile route', () {
    expect(
      [for (final km in [5.0, 42.2, 161.0]) tilesForRoute(_loop(km)).length],
      [46, 408, 1550],
    );
    expect(tilesForRoute(_loop(161)).length, lessThan(kMaxTilesPerPack));
  });

  test('a pack over the cap is refused, and one exactly at it is not', () {
    final line = _loop(10);
    final count = tilesForRoute(line).length;
    expect(tilesForRoute(line, maxTiles: count).length, count);
    expect(() => tilesForRoute(line, maxTiles: count - 1),
        throwsA(isA<StateError>()));
    expect(() => tilesForRoute([(lat: 0, lng: 0), (lat: 60, lng: 60)]),
        throwsA(isA<StateError>()));
  });

  test('one point is covered at each zoom, and no line is no tiles', () {
    final tiles = tilesForRoute([(lat: 47.37, lng: 8.54)]);
    for (var z = kPackMinZoom; z <= kPackMaxZoom; z++) {
      expect(tiles, contains(_tileAt((lat: 47.37, lng: 8.54), z)));
    }
    expect(tilesForRoute([]), isEmpty);
  });

  test('a line over the antimeridian takes the short way', () {
    final tiles =
        tilesForRoute([(lat: -17, lng: 179.99), (lat: -17, lng: -179.99)]);
    expect(tiles.length, lessThan(60));
    expect(tiles.where((t) => t.z == 16).map((t) => t.x),
        containsAll([0, 65535]));
  });

  test('a point that is not finite is refused, not silently skipped', () {
    for (final bad in [double.nan, double.infinity, double.negativeInfinity]) {
      expect(() => tilesForRoute([(lat: bad, lng: 8.53)]),
          throwsA(isA<ArgumentError>()));
      expect(() => tilesForRoute([(lat: 47.36, lng: bad)]),
          throwsA(isA<ArgumentError>()));
    }
  });
}
