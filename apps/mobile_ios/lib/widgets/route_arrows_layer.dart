import 'package:core_models/core_models.dart' show Waypoint;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../course_line_geometry.dart' show placeCourseChevrons;
import 'course_line.dart' show CourseChevronGlyph;

/// Arrows along the whole of a route, so a runner choosing it sees which way
/// it goes. The marks a park course's map uses, over a line the map has
/// already drawn. L3: a failure costs the arrows and nothing under them.
class RouteArrowsLayer extends StatefulWidget {
  const RouteArrowsLayer({super.key, required this.line});

  final List<Waypoint> line;

  @override
  State<RouteArrowsLayer> createState() => _RouteArrowsLayerState();
}

class _RouteArrowsLayerState extends State<RouteArrowsLayer> {
  List<Waypoint>? _forLine;
  double? _forZoom;
  List<Marker> _arrows = const [];

  @override
  Widget build(BuildContext context) {
    try {
      final zoom = MapCamera.of(context).zoom;
      if (!identical(_forLine, widget.line) || _forZoom != zoom) {
        _arrows = [
          for (final a in placeCourseChevrons(
            [
              for (final p in widget.line)
                if (p.lat.isFinite && p.lng.isFinite) (lat: p.lat, lng: p.lng),
            ],
            zoom: zoom,
          ))
            Marker(
              point: LatLng(a.lat, a.lng),
              width: 18,
              height: 18,
              child: CourseChevronGlyph(a.angleRadians),
            ),
        ];
        _forLine = widget.line;
        _forZoom = zoom;
      }
    } catch (e) {
      debugPrint('route arrows layer failed: $e');
      return const SizedBox.shrink();
    }
    return MarkerLayer(markers: _arrows);
  }
}
