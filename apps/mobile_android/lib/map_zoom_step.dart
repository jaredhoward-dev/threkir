import 'package:flutter_map/flutter_map.dart';

/// The bounds a zoom button keeps to on a map whose `MapOptions` sets none.
/// The ceiling is the closest zoom `basemapTileLayer` draws.
const double kMapZoomButtonFloor = 2;
const double kMapZoomButtonCeiling = 19;

/// The zoom a map's zoom button moves [camera] to: one [delta] step, held
/// inside the map's own `MapOptions.minZoom` and `maxZoom` (which the camera
/// carries), so the buttons reach exactly as far as a pinch does. A camera
/// already past a bound stays where it is: Zoom in never zooms out, and
/// Zoom out never zooms in.
double mapZoomStep(MapCamera camera, double delta) {
  final lo = camera.minZoom ?? kMapZoomButtonFloor;
  final max = camera.maxZoom ?? kMapZoomButtonCeiling;
  final hi = max < lo ? lo : max;
  final zoom = camera.zoom;
  final to = (zoom + delta).clamp(lo, hi).toDouble();
  if (delta > 0) return to < zoom ? zoom : to;
  if (delta < 0) return to > zoom ? zoom : to;
  return zoom;
}
