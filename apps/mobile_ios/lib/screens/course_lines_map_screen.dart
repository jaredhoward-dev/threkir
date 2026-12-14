import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:ui_kit/ui_kit.dart' show MapFirstPage, MapRoundButton;

import '../course_gates.dart' show CourseGate;
import '../l10n/gen/app_localizations.dart';
import '../widgets/course_lines_map.dart'
    show courseGateLayers, courseLinesFit, courseLinesMapLabel;
import '../widgets/live_run_map.dart'
    show basemapTileLayer, basemapVoidColour, currentBasemapIsDark, currentTileUrl;
import '../map_zoom_step.dart';
import '../widgets/map_attribution.dart';
import '../widgets/park_course_map.dart' show animateCameraFit;

/// An event course's start and finish lines on a map the reader can pan and
/// zoom (issue #1558): the event page's lines map, full screen, opened by its
/// Look around chip or a tap on it. The same lines in the same colours, the
/// shared control stack's zoom pair, and once the reader has moved the map a
/// round Whole course at the stack's top that frames the lines again (issue
/// #1631 rule 3). The map stays north-up, and still draws no route
/// (decisions § 1845).
class CourseLinesMapScreen extends StatefulWidget {
  const CourseLinesMapScreen({
    super.key,
    required this.title,
    required this.start,
    required this.finish,
  });

  final String title;
  final CourseGate? start;
  final CourseGate? finish;

  @override
  State<CourseLinesMapScreen> createState() => _CourseLinesMapScreenState();
}

class _CourseLinesMapScreenState extends State<CourseLinesMapScreen>
    with SingleTickerProviderStateMixin {
  final MapController _map = MapController();
  late final AnimationController _move;

  /// Whether the reader has moved the map off the lines' frame.
  bool _away = false;

  void _setAway(bool away) {
    if (_away != away && mounted) setState(() => _away = away);
  }

  @override
  void initState() {
    super.initState();
    _move = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    );
  }

  @override
  void dispose() {
    _move.dispose();
    _map.dispose();
    super.dispose();
  }

  CameraFit _wholeCourse() => courseLinesFit(widget.start, widget.finish);

  void _zoomBy(double delta) {
    _move.stop();
    _setAway(true);
    final camera = _map.camera;
    _map.move(camera.center, mapZoomStep(camera, delta));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final darkBasemap = currentBasemapIsDark(context);
    return MapFirstPage(
      appBar: AppBar(
        title: Tooltip(
          message: widget.title,
          child:
              Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
      // semantics-children: the map's credit line keeps its own node
      map: Semantics(
        container: true,
        label: courseLinesMapLabel(l10n, widget.start, widget.finish),
        child: FlutterMap(
          key: const ValueKey('course-lines-full-map'),
          mapController: _map,
          options: MapOptions(
            backgroundColor: basemapVoidColour(darkBasemap: darkBasemap),
            initialCameraFit: _wholeCourse(),
            interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
            ),
            onPositionChanged: (_, hasGesture) {
              if (hasGesture) _setAway(true);
            },
          ),
          children: [
            basemapTileLayer(urlTemplate: currentTileUrl(context)),
            ...courseGateLayers(
              start: widget.start,
              finish: widget.finish,
              darkBasemap: darkBasemap,
            ),
          ],
        ),
      ),
      controls: [
        if (_away)
          MapRoundButton(
            key: const ValueKey('course-lines-map-whole'),
            icon: Icons.zoom_out_map,
            label: l10n.parksMapWholeCourse,
            onPressed: () {
              _setAway(false);
              animateCameraFit(context, _map, _move, _wholeCourse());
            },
          ),
        MapRoundButton(
          key: const ValueKey('course-lines-map-zoom-in'),
          icon: Icons.add,
          label: l10n.exploreMapZoomIn,
          onPressed: () => _zoomBy(1),
        ),
        MapRoundButton(
          key: const ValueKey('course-lines-map-zoom-out'),
          icon: Icons.remove,
          label: l10n.exploreMapZoomOut,
          onPressed: () => _zoomBy(-1),
        ),
      ],
      attribution: MapAttribution(darkBasemap: darkBasemap),
    );
  }
}
