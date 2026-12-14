import 'dart:async';
import 'dart:math' as math;

import 'package:core_models/core_models.dart' show Waypoint;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart'
    show Geolocator, PermissionDeniedException, Position;
import 'package:latlong2/latlong.dart';
import 'package:ui_kit/ui_kit.dart'
    show MapFirstPage, MapRoundButton, ReaderPlaceDot;

import '../gate_crossing.dart' show Gate;
import '../l10n/gen/app_localizations.dart';
import '../park_courses.dart' show CourseCheckpoint, checkpointMarks;
import '../preferences.dart' show activeDistanceUnit;
import '../quiet_location.dart'
    show
        LocationPermanentlyDeniedException,
        browseLocateErrorText,
        locateForBrowse;
import '../walk_in.dart' show DirectionsEnd;
import '../widgets/course_ends_card.dart'
    show courseDirectionsLabel, openCourseDirections;
import '../map_zoom_step.dart';
import '../widgets/course_line.dart';
import '../widgets/live_run_map.dart'
    show
        basemapTileLayer,
        basemapVoidColour,
        currentBasemapIsDark,
        currentTileUrl,
        mapTrackLine;
import '../widgets/map_attribution.dart';
import '../widgets/park_course_map.dart'
    show
        animateCameraFit,
        courseGateBoxLayers,
        courseLineCheckpoints,
        courseWalkInLayer;

/// A park course on a map the runner can pan and zoom (issue #1601, decisions
/// § 2920): the course page's map, full screen, opened from its Look around
/// chip or a tap on it. The app bar carries the course's name and a meta
/// line; the map fills the body with the shared control stack (zoom in and
/// out, Where I am, which marks the reader's place with a dot and its
/// accuracy ring) and a Whole course button that frames the course again;
/// below the map, Run this course and Directions as the course page offers
/// them (a course without wayfinding offers no Directions). Once the reader
/// has moved the map, nothing re-frames it until they ask: a line arriving
/// later never moves the camera. The map stays north-up. Back returns to the
/// page with nothing changed.
class ParkCourseMapScreen extends StatefulWidget {
  final String name;
  final String meta;
  final List<Waypoint> line;
  final List<CourseCheckpoint> checkpoints;
  final String? shape;
  final ({Gate start, Gate finish})? zones;
  final double? distanceM;
  final int? laps;

  /// The walk to the start, drawn dashed and held in the whole-course view;
  /// null draws none.
  final List<({double lat, double lng})>? walkIn;

  /// Run this course; null shows no button (no backend, no route, closed).
  final VoidCallback? onRun;

  /// Where Directions goes; null shows no button.
  final ({double lat, double lng})? directionsTo;

  /// Which of the course's places [directionsTo] is, for the button's words.
  final DirectionsEnd directionsEnd;

  /// Test seam for the directions link; production opens the maps app.
  final Future<bool> Function(Uri uri)? launch;

  /// Test seam for Where I am; production reads a browse fix.
  final Future<Position> Function()? locateFn;

  const ParkCourseMapScreen({
    super.key,
    required this.name,
    required this.meta,
    required this.line,
    this.checkpoints = const [],
    this.shape,
    this.zones,
    this.distanceM,
    this.laps,
    this.walkIn,
    this.onRun,
    this.directionsTo,
    this.directionsEnd = DirectionsEnd.start,
    this.launch,
    this.locateFn,
  });

  @override
  State<ParkCourseMapScreen> createState() => _ParkCourseMapScreenState();
}

class _ParkCourseMapScreenState extends State<ParkCourseMapScreen>
    with SingleTickerProviderStateMixin {
  /// The Where I am zoom, and the least a locate zooms in to.
  static const _nearZoom = 12.0;

  final MapController _map = MapController();
  late final AnimationController _move;
  bool _ready = false;

  /// Set by a drag, pinch, fling, a zoom button or Where I am; cleared by
  /// Whole course. While set, a changed line never moves the camera, and the
  /// stack offers Whole course (issue #1631 rule 3).
  bool _readerMoved = false;

  void _setMoved(bool moved) {
    if (_readerMoved == moved) return;
    if (mounted) {
      setState(() => _readerMoved = moved);
    } else {
      _readerMoved = moved;
    }
  }
  bool _locating = false;
  String? _locateNote;
  bool _locateOffersSettings = false;
  ({LatLng at, double accuracyM})? _readerPlace;

  @override
  void initState() {
    super.initState();
    _move = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    );
  }

  @override
  void didUpdateWidget(ParkCourseMapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_ready && !_readerMoved && !identical(oldWidget.line, widget.line)) {
      _map.fitCamera(_wholeCourse());
    }
  }

  @override
  void dispose() {
    _move.dispose();
    _map.dispose();
    super.dispose();
  }

  List<LatLng> get _points =>
      [for (final w in widget.line) LatLng(w.lat, w.lng)];

  CameraFit _wholeCourse() => CameraFit.coordinates(
        coordinates: [
          ..._points,
          if (widget.walkIn case final walk?)
            for (final p in walk) LatLng(p.lat, p.lng),
        ],
        padding: const EdgeInsets.all(28),
        maxZoom: 17,
      );

  void _frameWholeCourse() {
    _setMoved(false);
    animateCameraFit(context, _map, _move, _wholeCourse());
  }

  void _zoomBy(double delta) {
    _setMoved(true);
    _move.stop();
    final camera = _map.camera;
    _map.move(camera.center, mapZoomStep(camera, delta));
  }

  Future<void> _locate() async {
    if (_locating) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _locating = true);
    try {
      final pos = await (widget.locateFn ?? locateForBrowse)();
      if (!mounted) return;
      final at = LatLng(pos.latitude, pos.longitude);
      setState(() {
        _locateNote = null;
        _locateOffersSettings = false;
        _readerPlace = (at: at, accuracyM: pos.accuracy);
      });
      _setMoved(true);
      _move.stop();
      // Never out: a closer view keeps its zoom, as Explore's locate does.
      _map.move(at, math.max(_map.camera.zoom, _nearZoom));
    } on LocationPermanentlyDeniedException {
      if (!mounted) return;
      setState(() {
        _locateNote = l10n.exploreRoutesLocationOff;
        _locateOffersSettings = true;
      });
    } on PermissionDeniedException {
      if (!mounted) return;
      setState(() {
        _locateNote = l10n.exploreRoutesLocationPermissionRequired;
        _locateOffersSettings = false;
      });
    } catch (e) {
      debugPrint('ParkCourseMapScreen locate failed: $e');
      if (!mounted) return;
      setState(() {
        _locateNote = l10n.exploreRoutesNearbyLocationUnavailable(
            browseLocateErrorText(l10n, e));
        _locateOffersSettings = false;
      });
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Widget _mapWidget(BuildContext context, AppLocalizations l10n) {
    final darkBasemap = currentBasemapIsDark(context);
    final pts = _points;
    final marks = checkpointMarks(
      checkpoints: [
        for (final c in widget.checkpoints) (lat: c.lat, lng: c.lng),
      ],
      line: [for (final w in widget.line) (lat: w.lat, lng: w.lng)],
      shape: widget.shape,
    );
    final zones = widget.zones;
    final reader = _readerPlace;
    // semantics-children: the map's credit line keeps its own node
    return Semantics(
      container: true,
      label: l10n.parksMapCourseLabel(widget.checkpoints.length),
      child: FlutterMap(
        key: const ValueKey('park-course-full-map'),
        mapController: _map,
        options: MapOptions(
          backgroundColor: basemapVoidColour(darkBasemap: darkBasemap),
          initialCameraFit: _wholeCourse(),
          interactionOptions: const InteractionOptions(
            flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
          ),
          onMapReady: () => _ready = true,
          onPositionChanged: (_, hasGesture) {
            if (hasGesture) _setMoved(true);
          },
        ),
        children: [
          basemapTileLayer(urlTemplate: currentTileUrl(context)),
          if (widget.walkIn case final walk?)
            courseWalkInLayer(walk, darkBasemap: darkBasemap),
          CourseLine(
            points: pts,
            colour: mapTrackLine(darkBasemap: darkBasemap),
            darkBasemap: darkBasemap,
            checkpoints: courseLineCheckpoints(l10n, marks),
            unit: activeDistanceUnit,
            officialDistanceM: widget.distanceM,
            laps: widget.laps,
            outAndBack: widget.shape == 'out_and_back',
            drawEnds: zones == null,
            keyPrefix: 'park-course-full',
          ),
          if (zones case final z?)
            ...courseGateBoxLayers(
              start: z.start,
              finish: z.finish,
              darkBasemap: darkBasemap,
              startLabel: l10n.parksLegendStart,
              finishLabel: l10n.parksLegendFinish,
              bothLabel: l10n.parksLegendStartFinish,
              centreLng: (pts.map((p) => p.longitude).reduce(math.min) +
                      pts.map((p) => p.longitude).reduce(math.max)) /
                  2,
            ),
          if (reader != null) ...[
            if (reader.accuracyM > 0)
              CircleLayer(circles: [
                CircleMarker(
                  point: reader.at,
                  radius: reader.accuracyM,
                  useRadiusInMeter: true,
                  color: ReaderPlaceDot.dotColour.withValues(alpha: 0.15),
                  borderColor: ReaderPlaceDot.dotColour.withValues(alpha: 0.4),
                  borderStrokeWidth: 1,
                ),
              ]),
            MarkerLayer(markers: [
              Marker(
                point: reader.at,
                width: 24,
                height: 24,
                child: Semantics(
                  label: l10n.exploreYourPlace,
                  excludeSemantics: true,
                  child: const ReaderPlaceDot(
                      key: ValueKey('park-course-reader-place')),
                ),
              ),
            ]),
          ],
        ],
      ),
    );
  }

  Widget? _panel(BuildContext context, AppLocalizations l10n) {
    final onRun = widget.onRun;
    final to = widget.directionsTo;
    final note = _locateNote;
    if (onRun == null && to == null && note == null) return null;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (note != null) ...[
            Row(
              key: const Key('park-course-map-locate-note'),
              children: [
                Expanded(child: Text(note, style: theme.textTheme.bodyMedium)),
                if (_locateOffersSettings)
                  TextButton(
                    onPressed: () => unawaited(Geolocator.openAppSettings()),
                    child: Text(l10n.runOpenSettings),
                  ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          if (onRun != null || to != null)
            Row(
              children: [
                if (onRun != null)
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('park-course-map-run'),
                      onPressed: onRun,
                      icon: const Icon(Icons.directions_run),
                      label: Text(l10n.parksRunThisCourse),
                    ),
                  ),
                if (onRun != null && to != null) const SizedBox(width: 12),
                if (to != null)
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('park-course-map-directions'),
                      onPressed: () =>
                          openCourseDirections(context, to, widget.launch),
                      icon: const Icon(Icons.directions),
                      label: Text(courseDirectionsLabel(
                        l10n,
                        widget.directionsEnd,
                        start: l10n.parksEndsDirections,
                      )),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final darkBasemap = currentBasemapIsDark(context);
    return MapFirstPage(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Tooltip(
              message: widget.name,
              child: Text(widget.name,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            Text(
              widget.meta,
              key: const Key('park-course-map-meta'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
      map: _mapWidget(context, l10n),
      // Whole course at the stack's top, so its coming and going moves
      // nothing else (issue #1631 rule 3).
      controls: [
        if (_readerMoved)
          MapRoundButton(
            key: const ValueKey('park-course-map-whole'),
            icon: Icons.zoom_out_map,
            label: l10n.parksMapWholeCourse,
            onPressed: _frameWholeCourse,
          ),
        MapRoundButton(
          key: const ValueKey('park-course-map-locate'),
          icon: Icons.my_location,
          label: l10n.parksMapWhereIAm,
          onPressed: _locate,
        ),
        MapRoundButton(
          key: const ValueKey('park-course-map-zoom-in'),
          icon: Icons.add,
          label: l10n.exploreMapZoomIn,
          onPressed: () => _zoomBy(1),
        ),
        MapRoundButton(
          key: const ValueKey('park-course-map-zoom-out'),
          icon: Icons.remove,
          label: l10n.exploreMapZoomOut,
          onPressed: () => _zoomBy(-1),
        ),
      ],
      attribution: MapAttribution(darkBasemap: darkBasemap),
      panel: _panel(context, l10n),
    );
  }
}
