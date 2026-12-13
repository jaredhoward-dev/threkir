import 'dart:ui';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import '../lib/map_zoom_step.dart';

MapCamera _camera(double zoom, {double? minZoom, double? maxZoom}) =>
    MapCamera(
      crs: const Epsg3857(),
      center: const LatLng(37.5, -77.5),
      zoom: zoom,
      rotation: 0,
      nonRotatedSize: const Size(400, 800),
      minZoom: minZoom,
      maxZoom: maxZoom,
    );

void main() {
  test('mid-range, a press steps by the delta', () {
    expect(mapZoomStep(_camera(12, minZoom: 3, maxZoom: 22), 1), 13);
    expect(mapZoomStep(_camera(12, minZoom: 3, maxZoom: 22), -1), 11);
    expect(mapZoomStep(_camera(12.4), 1), closeTo(13.4, 1e-9));
    expect(mapZoomStep(_camera(12), 0), 12);
  });

  test("at the map's max, Zoom in is a no-op and never a step out", () {
    expect(mapZoomStep(_camera(22, minZoom: 3, maxZoom: 22), 1), 22);
    expect(mapZoomStep(_camera(21.6, minZoom: 3, maxZoom: 22), 1), 22);
    expect(mapZoomStep(_camera(22, minZoom: 3, maxZoom: 22), -1), 21);
  });

  test("at the map's min, Zoom out is a no-op and never a step in", () {
    expect(mapZoomStep(_camera(3, minZoom: 3, maxZoom: 22), -1), 3);
    expect(mapZoomStep(_camera(3.5, minZoom: 3, maxZoom: 22), -1), 3);
    expect(mapZoomStep(_camera(3, minZoom: 3, maxZoom: 22), 1), 4);
  });

  test("a camera pinched past 18 keeps going to the map's max", () {
    expect(mapZoomStep(_camera(19, minZoom: 3, maxZoom: 22), 1), 20);
    expect(mapZoomStep(_camera(20.5, minZoom: 3, maxZoom: 22), 1), 21.5);
    expect(mapZoomStep(_camera(18, maxZoom: 20), 1), 19);
    expect(mapZoomStep(_camera(19, maxZoom: 20), 1), 20);
  });

  test('a map with no bounds of its own takes the shared pair, and a camera '
      'pinched past either end stays put', () {
    expect(mapZoomStep(_camera(18.5), 1), kMapZoomButtonCeiling);
    expect(mapZoomStep(_camera(19), 1), 19);
    expect(mapZoomStep(_camera(21), 1), 21);
    expect(mapZoomStep(_camera(21), -1), 19);
    expect(mapZoomStep(_camera(2.5), -1), kMapZoomButtonFloor);
    expect(mapZoomStep(_camera(1), -1), 1);
    expect(mapZoomStep(_camera(1), 1), 2);
  });

  test('a camera outside bounds set on the map never moves the wrong way', () {
    expect(mapZoomStep(_camera(23, minZoom: 3, maxZoom: 22), 1), 23);
    expect(mapZoomStep(_camera(2, minZoom: 3, maxZoom: 22), -1), 2);
    expect(mapZoomStep(_camera(21, minZoom: 20), 1), 21);
    expect(mapZoomStep(_camera(21, minZoom: 20), -1), 20);
  });
}
