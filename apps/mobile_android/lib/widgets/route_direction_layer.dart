import 'package:core_models/core_models.dart' show Waypoint;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:ui_kit/ui_kit.dart' show AppSemanticColors;

import '../course_gates.dart' show GatePoint, startFinishShareSpot;
import '../course_line_geometry.dart';
import 'course_line.dart' show CourseChevronGlyph, CourseEndMarker;
import 'live_run_map.dart' show mapOverlayOutline;

/// Whether a route starts and finishes in one place, by the rule the course
/// maps draw their one shared flag on.
bool routeEndsShareSpot(List<Waypoint> line) => startFinishShareSpot(
      line: [for (final p in line) GatePoint(p.lat, p.lng)],
    );

/// Which way a route goes: arrows along the line, a green start and a red
/// finish, or one green flag where they share a spot. The marks a park
/// course's map uses ([CourseLine]), over a line the map has already drawn.
/// L3: a failure costs these marks and nothing under them.
class RouteDirectionLayer extends StatefulWidget {
  const RouteDirectionLayer({
    super.key,
    required this.line,
    required this.darkBasemap,
  });

  final List<Waypoint> line;
  final bool darkBasemap;

  @override
  State<RouteDirectionLayer> createState() => _RouteDirectionLayerState();
}

class _RouteDirectionLayerState extends State<RouteDirectionLayer> {
  List<Waypoint>? _forLine;
  double? _forZoom;
  List<Marker> _arrows = const [];
  bool _oneSpot = false;

  void _place(double zoom) {
    final moved = !identical(_forLine, widget.line);
    if (!moved && _forZoom == zoom) return;
    if (moved) _oneSpot = routeEndsShareSpot(widget.line);
    _arrows = [
      for (final a in placeCourseChevrons(
        [for (final p in widget.line) (lat: p.lat, lng: p.lng)],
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

  @override
  Widget build(BuildContext context) {
    final line = widget.line;
    if (line.length < 2) return const SizedBox.shrink();
    try {
      _place(MapCamera.of(context).zoom);
    } catch (e) {
      debugPrint('route direction layer failed: $e');
      return const SizedBox.shrink();
    }
    final ends = widget.darkBasemap
        ? AppSemanticColors.dark
        : AppSemanticColors.light;
    final ring = mapOverlayOutline(darkBasemap: widget.darkBasemap);
    return MarkerLayer(
      markers: [
        ..._arrows,
        if (!_oneSpot)
          Marker(
            key: const ValueKey('route-finish'),
            point: LatLng(line.last.lat, line.last.lng),
            width: 24,
            height: 24,
            child: CourseEndMarker(
              icon: Icons.flag_outlined,
              fill: ends.danger,
              ink: ends.onDanger,
              ring: ring,
            ),
          ),
        Marker(
          key: const ValueKey('route-start'),
          point: LatLng(line.first.lat, line.first.lng),
          width: 24,
          height: 24,
          child: CourseEndMarker(
            icon: _oneSpot ? Icons.flag_outlined : Icons.play_arrow,
            fill: ends.success,
            ink: ends.onSuccess,
            ring: ring,
          ),
        ),
      ],
    );
  }
}
