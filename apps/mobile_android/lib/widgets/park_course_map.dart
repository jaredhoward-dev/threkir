import 'dart:math' as math;

import 'package:core_models/core_models.dart' show GlobalSegmentRow, Waypoint;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppMotion,
        AppRadius,
        AppSemanticColors,
        ChartPalette,
        MapChromeInsets,
        ReaderPlaceDot,
        reduceMotion,
        wrappingActionChip;

import '../course_gates.dart';
import '../course_jump.dart';
import '../gate_crossing.dart' show Gate;
import '../l10n/gen/app_localizations.dart';
import '../l10n/list_format.dart';
import '../map_zoom_step.dart';
import '../park_courses.dart'
    show CheckpointMark, CourseCheckpoint, checkpointMarks;
import '../preferences.dart' show activeDistanceUnit;
import '../run_stats.dart' show haversineMetres;
import '../walk_in.dart' show boundsWithWalk;
import 'course_line.dart';
import 'live_run_map.dart'
    show
        basemapTileLayer,
        basemapVoidColour,
        currentBasemapIsDark,
        currentTileUrl,
        mapFinishZoneColour,
        mapOverlayOutline,
        mapStartZoneColour,
        mapBoxInk,
        mapTrackLine,
        mapZoneFillOpacity,
        solidMapLine;
import 'map_attribution.dart';

/// Starts closer together than this share one start marker on the park map.
const double kParkStartMergeM = 60;

/// The colour of a park's [index]th course line, as the park map draws it and
/// the course list's swatch repeats it. Keyed on the basemap, as the start and
/// finish colours are, because the line is drawn over tiles.
Color parkCourseLineColour(int index, {required bool darkBasemap}) {
  final kinds = (darkBasemap ? ChartPalette.dark : ChartPalette.light).kinds;
  return kinds[index % kinds.length];
}

/// The map's ground, painted under and round a map colour repeated on a card
/// or in a map key (decisions § 3418). Not [mapOverlayOutline]: that is white
/// exactly when the map is dark, so on a light card it vanishes with the pale
/// colours it should set apart. Same two values as web's `mapLabelHalo`.
Color courseSwatchGround({required bool darkBasemap}) =>
    darkBasemap ? const Color(0xFF0F172A) : Colors.white;

/// The 2 dp edge of [courseSwatchGround] round a strip or a key's mark. A
/// shadow, so it takes no room from the layout.
List<BoxShadow> courseSwatchEdge({required bool darkBasemap}) => [
  BoxShadow(
    color: courseSwatchGround(darkBasemap: darkBasemap),
    spreadRadius: 2,
  ),
];

AppSemanticColors _endPalette(bool darkBasemap) =>
    darkBasemap ? AppSemanticColors.dark : AppSemanticColors.light;

LatLng _ll(Waypoint w) => LatLng(w.lat, w.lng);

/// A course's start and finish lines as a page draws them: the segment's
/// stored lines, the ones the matcher times, or null unless both are whole
/// (decisions § 2582). Twin of web's `courseBoxGates` (`course_map.ts`).
({Gate start, Gate finish})? courseBoxGates(GlobalSegmentRow segment) {
  Gate? gate(double? lat, double? lng, double? bearing, double? halfWidth) {
    if (lat == null ||
        lng == null ||
        bearing == null ||
        halfWidth == null ||
        !lat.isFinite ||
        !lng.isFinite ||
        !bearing.isFinite ||
        !halfWidth.isFinite) {
      return null;
    }
    return Gate(lat: lat, lng: lng, bearingDeg: bearing, halfWidthM: halfWidth);
  }

  final start = gate(segment.startGateLat, segment.startGateLng,
      segment.startGateBearingDeg, segment.startGateHalfWidthM);
  final finish = gate(segment.endGateLat, segment.endGateLng,
      segment.endGateBearingDeg, segment.endGateHalfWidthM);
  if (start == null || finish == null) return null;
  return (start: start, finish: finish);
}

/// The one sentence a course page gives a runner (decisions § 2582): start
/// recording in the green box and follow the arrows to the red one (round the
/// loop [laps] times on a lapped course). Where the start and finish share a
/// spot, a loop or an out-and-back, it is one start box, left and come back
/// to, by way of the Turn around mark when the course marks one. Twin of
/// web's `courseBoxInstruction`.
String courseBoxInstruction(
  AppLocalizations l10n,
  ({Gate start, Gate finish}) g, {
  required bool hasTurn,
  int? laps,
}) {
  final n = laps != null && laps > 0 ? laps : 1;
  if (gateBoxParts(g.start, g.finish).layout == GateBoxLayout.shared) {
    return hasTurn ? l10n.parksBoxesOutAndBack : l10n.parksBoxesShared(n);
  }
  return l10n.parksBoxesApart(n);
}

LatLng _gp(GatePoint p) => LatLng(p.lat, p.lng);

/// The start and finish boxes over a course map (decisions § 2582), from
/// [gateBoxParts]: a translucent fill with a full-strength outline, the
/// timing line (solid for the start, chequered for the finish and for the one
/// start-coloured box a start and finish at one spot share), and a flag with
/// the box's name at a fixed size, so the boxes read first at the
/// whole-course zoom. Twin of web's `addCourseGateBoxLayers` and its markers.
/// With [onTap] each name tag is a button, named by [tapLabel], that the map
/// passes its box to ([GateWhich] null for the one box a start and finish
/// share).
List<Widget> courseGateBoxLayers({
  required Gate start,
  required Gate finish,
  required bool darkBasemap,
  required String startLabel,
  required String finishLabel,
  required String bothLabel,
  required double centreLng,
  void Function(GateWhich? which)? onTap,
  String Function(GateWhich? which)? tapLabel,
}) {
  final boxes = gateBoxParts(start, finish);
  return _gateBoxLayers(
    parts: boxes.parts,
    markers: [
      for (final mk in boxes.markers)
        (
          marker: mk,
          centreLng: centreLng,
          key: ValueKey('park-course-box-${mk.which?.name ?? 'both'}'),
        ),
    ],
    keyPrefix: 'park-course',
    darkBasemap: darkBasemap,
    startLabel: startLabel,
    finishLabel: finishLabel,
    bothLabel: bothLabel,
    onTap: onTap,
    tapLabel: tapLabel,
  );
}

/// The start boxes of [courses] the runner has been offered and has not
/// chosen (#1661): each as [courseGateBoxLayers] draws it, without a finish
/// box that stands apart from its start. A loop's one shared box is its
/// start box, so it is drawn and named as the course page names it.
List<Widget> courseStartBoxLayers({
  required List<({Gate start, Gate finish})> courses,
  required bool darkBasemap,
  required String startLabel,
  required String bothLabel,
}) {
  if (courses.isEmpty) return const [];
  final parts = <GateBoxPart>[];
  final markers =
      <({GateBoxMarker marker, double centreLng, Key key})>[];
  for (final (i, c) in courses.indexed) {
    final boxes = gateBoxParts(c.start, c.finish);
    parts.addAll(boxes.parts.where((p) => p.which != GateWhich.finish));
    for (final mk in boxes.markers) {
      if (mk.which == GateWhich.finish) continue;
      markers.add((
        marker: mk,
        centreLng: (c.start.lng + c.finish.lng) / 2,
        key: ValueKey('course-start-box-$i'),
      ));
    }
  }
  return _gateBoxLayers(
    parts: parts,
    markers: markers,
    keyPrefix: 'course-start',
    darkBasemap: darkBasemap,
    startLabel: startLabel,
    finishLabel: startLabel,
    bothLabel: bothLabel,
  );
}

List<Widget> _gateBoxLayers({
  required List<GateBoxPart> parts,
  required List<({GateBoxMarker marker, double centreLng, Key key})> markers,
  required String keyPrefix,
  required bool darkBasemap,
  required String startLabel,
  required String finishLabel,
  required String bothLabel,
  void Function(GateWhich? which)? onTap,
  String Function(GateWhich? which)? tapLabel,
}) {
  final casing = mapOverlayOutline(darkBasemap: darkBasemap);
  Color colourOf(GateWhich? w) => w == GateWhich.finish
      ? mapFinishZoneColour(darkBasemap: darkBasemap)
      : mapStartZoneColour(darkBasemap: darkBasemap);
  final edges = <Polyline>[];
  for (final p in parts) {
    final pts = [_gp(p.line.$1), _gp(p.line.$2)];
    edges
      ..add(Polyline(points: pts, strokeWidth: 8, color: casing))
      ..add(Polyline(points: pts, strokeWidth: 5, color: colourOf(p.which)));
    if (p.which != GateWhich.start) {
      // The chequered finish: light squares over the edge's own colour.
      edges.add(Polyline(
        points: pts,
        strokeWidth: 5,
        color: Colors.white,
        pattern: StrokePattern.dashed(segments: const [5, 5]),
      ));
    }
  }
  return [
    PolygonLayer(
      key: ValueKey('$keyPrefix-boxes'),
      polygons: [
        for (final p in parts)
          Polygon(
            points: [for (final q in p.box) _gp(q)],
            color: colourOf(p.which).withValues(alpha: mapZoneFillOpacity),
            borderColor: colourOf(p.which),
            borderStrokeWidth: 2,
          ),
      ],
    ),
    PolylineLayer(key: ValueKey('$keyPrefix-box-edges'), polylines: edges),
    MarkerLayer(
      key: ValueKey('$keyPrefix-box-markers'),
      markers: [
        for (final (:marker, :centreLng, :key) in markers)
          Marker(
            point: _gp(marker.at),
            width: 190,
            // A tag that is a button gets a 48 dp tall hit area around it.
            height: onTap == null ? 34 : 48,
            alignment: marker.at.lng <= centreLng
                ? Alignment.centerRight
                : Alignment.centerLeft,
            child: Align(
              alignment: marker.at.lng <= centreLng
                  ? Alignment.centerLeft
                  : Alignment.centerRight,
              child: _BoxMarker(
                key: key,
                which: marker.which,
                label: switch (marker.which) {
                  GateWhich.start => startLabel,
                  GateWhich.finish => finishLabel,
                  null => bothLabel,
                },
                darkBasemap: darkBasemap,
                onTap: onTap == null ? null : () => onTap(marker.which),
                tapLabel: tapLabel?.call(marker.which),
              ),
            ),
          ),
      ],
    ),
  ];
}

/// A box's name tag, filled with the box's colour so it is the green or red
/// box at the whole-course zoom: a flag for the start, a chequered flag for
/// the finish, both flags (in the start colour, like the box) for a box they
/// share. Without [onTap] the map's key and the page's sentence name the
/// boxes for a screen reader, so the tag is excluded; with it the tag is a
/// button named [tapLabel] that takes the map to its box. Twin of web's box
/// tags in `RunMap`.
class _BoxMarker extends StatelessWidget {
  final GateWhich? which;
  final String label;
  final bool darkBasemap;
  final VoidCallback? onTap;
  final String? tapLabel;
  const _BoxMarker({
    super.key,
    required this.which,
    required this.label,
    required this.darkBasemap,
    this.onTap,
    this.tapLabel,
  });

  @override
  Widget build(BuildContext context) {
    final ink = mapBoxInk(darkBasemap: darkBasemap);
    final tag = ExcludeSemantics(
      child: DecoratedBox(
        // A pill on the map, not a card: a stadium shape.
        decoration: ShapeDecoration(
          color: which == GateWhich.finish
              ? mapFinishZoneColour(darkBasemap: darkBasemap)
              : mapStartZoneColour(darkBasemap: darkBasemap),
          shape: StadiumBorder(
            side: BorderSide(
              width: 2,
              color: mapOverlayOutline(darkBasemap: darkBasemap),
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 2, 10, 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (which != GateWhich.finish)
                Icon(Icons.flag_outlined, size: 18, color: ink),
              if (which != GateWhich.start)
                Icon(Icons.sports_score, size: 18, color: ink),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context)
                      .textTheme
                      .labelLarge
                      ?.copyWith(color: ink, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final tap = onTap;
    // The tag has a fixed box on the map, so its text scales only so far.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: tap == null
          ? tag
          : Semantics(
              button: true,
              label: tapLabel,
              // The tap is on the excluded InkWell, so the node carries it.
              onTap: tap,
              excludeSemantics: true,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: tap,
                  customBorder: const StadiumBorder(),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Align(widthFactor: 1, child: tag),
                  ),
                ),
              ),
            ),
    );
  }
}

/// An out-and-back's turn: a U-turn and its name, on the label halo, where
/// the course's last checkpoint is. The key and the page's sentence name it
/// for a screen reader, so the marker is excluded.
class _TurnMarker extends StatelessWidget {
  final String label;
  final bool darkBasemap;
  const _TurnMarker({
    super.key,
    required this.label,
    required this.darkBasemap,
  });

  @override
  Widget build(BuildContext context) {
    final ink = mapOverlayOutline(darkBasemap: darkBasemap);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: ExcludeSemantics(
      child: DecoratedBox(
        // A pill on the map, not a card: a stadium shape.
        decoration: ShapeDecoration(
          color: basemapVoidColour(darkBasemap: darkBasemap),
          shape: StadiumBorder(side: BorderSide(width: 2, color: ink)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 2, 10, 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.u_turn_left, size: 18, color: ink),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context)
                      .textTheme
                      .labelLarge
                      ?.copyWith(color: ink, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

/// Moves [map]'s camera to [fit], eased through [move] (a 450 ms controller
/// the caller owns), or at once when the reader has asked for less motion.
/// What the course maps' Whole course and start and finish jumps run.
void animateCameraFit(
  BuildContext context,
  MapController map,
  AnimationController move,
  CameraFit fit,
) {
  move.stop();
  if (reduceMotion(context)) {
    map.fitCamera(fit);
    return;
  }
  final from = map.camera;
  final to = fit.fit(from);
  final curve = CurvedAnimation(parent: move, curve: AppMotion.curveEmphasised);
  void step() {
    final t = curve.value;
    map.move(
      LatLng(
        from.center.latitude + (to.center.latitude - from.center.latitude) * t,
        from.center.longitude +
            (to.center.longitude - from.center.longitude) * t,
      ),
      from.zoom + (to.zoom - from.zoom) * t,
    );
  }

  move.addListener(step);
  move.forward(from: 0).whenCompleteOrCancel(() {
    move.removeListener(step);
    curve.dispose();
  });
}

/// The numbered checkpoints of a course as [CourseLine] draws them: every
/// [checkpointMarks] entry that is not the turn, its numbers formatted as a
/// plain list ("1, 2" where two share a marker) and keyed by them ("1-2").
List<CourseLineCheckpoint> courseLineCheckpoints(
  AppLocalizations l10n,
  List<CheckpointMark> marks,
) =>
    [
      for (final k in marks)
        if (!k.isTurn)
          CourseLineCheckpoint(
            point: LatLng(k.lat, k.lng),
            label: formatList(l10n, [for (final n in k.numbers) '$n'],
                kind: ListKind.plain),
            id: k.numbers.join('-'),
          ),
    ];

/// The walk to a course's start ([parseWalkIn]) as a course map draws it,
/// under the course line: the line's own colour, dashed, so it reads apart
/// from the course by shape and not by colour.
PolylineLayer courseWalkInLayer(
  List<({double lat, double lng})> walk, {
  required bool darkBasemap,
}) {
  final pts = [for (final p in walk) LatLng(p.lat, p.lng)];
  return PolylineLayer(
    key: const ValueKey('park-course-walk-in'),
    polylines: [
      Polyline(
        points: pts,
        strokeWidth: 6,
        color: mapOverlayOutline(darkBasemap: darkBasemap)
            .withValues(alpha: 0.25),
      ),
      Polyline(
        points: pts,
        strokeWidth: 3,
        color: mapTrackLine(darkBasemap: darkBasemap),
        pattern: StrokePattern.dashed(segments: const [5, 5]),
      ),
    ],
  );
}

/// One park course on a basemap, drawn as a line to follow ([CourseLine],
/// decisions § 2920): the narrow cased line with its direction chevrons and
/// distance marks, the start and finish (one marker when they share a place)
/// and its checkpoints, dots until the zoom gives their numbers room. Pair it
/// with [ParkCourseMapLegend], which names each mark. It does not pan or
/// pinch, because it sits inside the course page's scroll view; instead the
/// start and finish tags (one where they share a box) take it to their box,
/// an icon button in its corner back to the whole course ([courseJumps]), and
/// a tap anywhere else, or its Look around chip, opens the course on a map
/// the reader can move ([onLookAround]). The key's entries jump through
/// [ParkCourseMapState.jumpTo].
class ParkCourseMap extends StatefulWidget {
  final List<Waypoint> line;
  final List<CourseCheckpoint> checkpoints;
  final double aspectRatio;

  /// `park_courses.course_shape`: an out-and-back's last checkpoint is drawn
  /// as its turn, and its distance marks stop there.
  final String? shape;

  /// The stored start and finish lines, drawn as boxes in place of the
  /// start and finish pins; null draws the pins ([courseBoxGates]).
  final ({Gate start, Gate finish})? zones;

  /// The course's measured distance and its laps, which place the distance
  /// marks over one pass of the course; null marks the drawn line as it is.
  final double? distanceM;
  final int? laps;

  /// The walk to the start, drawn dashed and held in the whole-course view;
  /// null draws none.
  final List<({double lat, double lng})>? walkIn;

  /// Opens the full-screen map: the Look around chip and a tap on the map.
  /// Null draws neither.
  final VoidCallback? onLookAround;

  const ParkCourseMap({
    super.key,
    required this.line,
    this.checkpoints = const [],
    this.aspectRatio = 1.5,
    this.shape,
    this.zones,
    this.distanceM,
    this.laps,
    this.walkIn,
    this.onLookAround,
  });

  @override
  State<ParkCourseMap> createState() => ParkCourseMapState();
}

class ParkCourseMapState extends State<ParkCourseMap>
    with SingleTickerProviderStateMixin {
  final MapController _map = MapController();
  late final AnimationController _move;

  /// Where the camera is: what a widget test reads after a jump.
  @visibleForTesting
  MapCamera get camera => _map.camera;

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

  List<CourseJump> _jumps() => courseJumps(
        gates: widget.zones,
        line: [for (final w in widget.line) GatePoint(w.lat, w.lng)],
      );

  /// Move the map to [target], as its tags and controls do: what the map's
  /// key calls when one of its start or finish entries is tapped.
  void jumpTo(CourseJumpTarget target) {
    for (final j in _jumps()) {
      if (j.target == target) return _jumpTo(j);
    }
  }

  /// Fit the camera to [jump]'s bounds, never closer than [kCourseJumpMaxZoom]
  /// on a start or finish, and as the map opens on the whole course.
  void _jumpTo(CourseJump jump) {
    final walk = widget.walkIn;
    final b = jump.target == CourseJumpTarget.course && walk != null
        ? boundsWithWalk(jump.bounds, walk)
        : jump.bounds;
    animateCameraFit(
      context,
      _map,
      _move,
      CameraFit.bounds(
        bounds: LatLngBounds(LatLng(b.south, b.west), LatLng(b.north, b.east)),
        padding: const EdgeInsets.all(28),
        maxZoom:
            jump.target == CourseJumpTarget.course ? 17 : kCourseJumpMaxZoom,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final line = widget.line;
    final checkpoints = widget.checkpoints;
    final zones = widget.zones;
    if (line.length < 2) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final darkBasemap = currentBasemapIsDark(context);
    final pts = [for (final w in line) _ll(w)];
    final marks = checkpointMarks(
      checkpoints: [for (final c in checkpoints) (lat: c.lat, lng: c.lng)],
      line: [for (final w in line) (lat: w.lat, lng: w.lng)],
      shape: widget.shape,
    );
    final jumps = _jumps();
    final lookAround = widget.onLookAround;
    final walk = widget.walkIn;
    // semantics-children: the map's credit line keeps its own node
    return Semantics(
      container: true,
      label: l10n.parksMapCourseLabel(checkpoints.length),
      child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: AspectRatio(
            aspectRatio: widget.aspectRatio,
            child: FlutterMap(
              mapController: _map,
              options: MapOptions(
                backgroundColor: basemapVoidColour(darkBasemap: darkBasemap),
                initialCameraFit: CameraFit.coordinates(
                  coordinates: [
                    ...pts,
                    if (walk != null)
                      for (final p in walk) LatLng(p.lat, p.lng),
                  ],
                  padding: const EdgeInsets.all(28),
                  maxZoom: 17,
                ),
                interactionOptions:
                    const InteractionOptions(flags: InteractiveFlag.none),
                onTap: lookAround == null ? null : (_, __) => lookAround(),
              ),
              children: [
                basemapTileLayer(urlTemplate: currentTileUrl(context)),
                if (walk != null)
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
                  // The boxes take the start and finish pins' place.
                  drawEnds: zones == null,
                  keyPrefix: 'park-course',
                ),
                MarkerLayer(
                  key: const ValueKey('park-course-turn'),
                  markers: [
                    for (final k in marks)
                      if (k.isTurn)
                        Marker(
                          point: LatLng(k.lat, k.lng),
                          width: 160,
                          height: 32,
                          child: Center(
                            child: _TurnMarker(
                              key: const ValueKey('park-course-turnaround'),
                              label: l10n.parksTurnAround,
                              darkBasemap: darkBasemap,
                            ),
                          ),
                        ),
                  ],
                ),
                if (zones case final z?)
                  ...courseGateBoxLayers(
                    start: z.start,
                    finish: z.finish,
                    darkBasemap: darkBasemap,
                    startLabel: l10n.parksLegendStart,
                    finishLabel: l10n.parksLegendFinish,
                    bothLabel: l10n.parksLegendStartFinish,
                    onTap: (which) => jumpTo(switch (which) {
                      GateWhich.start => CourseJumpTarget.start,
                      GateWhich.finish => CourseJumpTarget.finish,
                      null => CourseJumpTarget.startFinish,
                    }),
                    tapLabel: (which) => switch (which) {
                      GateWhich.start => l10n.parksMapJumpStart,
                      GateWhich.finish => l10n.parksMapJumpFinish,
                      null => l10n.parksMapJumpStartFinish,
                    },
                    centreLng: (pts.map((p) => p.longitude).reduce(math.min) +
                            pts.map((p) => p.longitude).reduce(math.max)) /
                        2,
                  ),
                if (jumps.isNotEmpty)
                  Align(
                    alignment: AlignmentDirectional.topEnd,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: IconButton.filledTonal(
                        key: const ValueKey('park-course-jump-course'),
                        tooltip: l10n.parksMapJumpWholeCourse,
                        onPressed: () => jumpTo(CourseJumpTarget.course),
                        icon: const Icon(Icons.zoom_out_map),
                      ),
                    ),
                  ),
                if (lookAround != null)
                  Align(
                    alignment: AlignmentDirectional.bottomEnd,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      // A chip, not a filled button: the page keeps one
                      // filled action, Run this course.
                      child: wrappingActionChip(
                        key: const ValueKey('park-course-look-around'),
                        onPressed: lookAround,
                        leading: const Icon(Icons.open_in_full, size: 18),
                        label: l10n.parksMapLookAround,
                      ),
                    ),
                  ),
                MapAttribution(darkBasemap: darkBasemap),
              ],
            ),
          ),
      ),
    );
  }
}

/// The key under a [ParkCourseMap]: one row per kind of mark the map draws,
/// each read by a screen reader as its own item. With [onJump] the start and
/// finish rows are buttons that take the map there, each padded to a 48 dp
/// hit area without a bigger look.
class ParkCourseMapLegend extends StatelessWidget {
  final List<Waypoint> line;

  /// How many numbered checkpoint markers the map draws.
  final int checkpointCount;

  /// Whether the map marks an out-and-back's turn.
  final bool hasTurn;

  /// The lines the map draws as boxes, so the key names the boxes in place
  /// of the pins; null for none.
  final ({Gate start, Gate finish})? zones;

  /// Whether the map draws the walk to the start.
  final bool hasWalkIn;

  /// Moves the map to a start or finish; null leaves the key as labels only.
  final void Function(CourseJumpTarget target)? onJump;

  const ParkCourseMapLegend({
    super.key,
    required this.line,
    required this.checkpointCount,
    this.hasTurn = false,
    this.zones,
    this.hasWalkIn = false,
    this.onJump,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final darkBasemap = currentBasemapIsDark(context);
    final ends = _endPalette(darkBasemap);
    final ring = mapOverlayOutline(darkBasemap: darkBasemap);
    final shared = startFinishShareSpot(
      start: zones?.start,
      finish: zones?.finish,
      line: [for (final w in line) GatePoint(w.lat, w.lng)],
    );
    Widget row(Widget mark, String label) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(
              child: DecoratedBox(
                key: const ValueKey('park-course-legend-ground'),
                decoration: BoxDecoration(
                  color: courseSwatchGround(darkBasemap: darkBasemap),
                  borderRadius: BorderRadius.circular(AppRadius.xs),
                  boxShadow: courseSwatchEdge(darkBasemap: darkBasemap),
                ),
                child: SizedBox.square(dimension: 22, child: mark),
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(label, style: Theme.of(context).textTheme.bodySmall),
            ),
          ],
        );
    Widget item(Key key, Widget mark, String label, [CourseJumpTarget? jump]) {
      final onJump = this.onJump;
      if (jump == null || onJump == null) {
        return MergeSemantics(key: key, child: row(mark, label));
      }
      return Semantics(
        key: key,
        button: true,
        label: switch (jump) {
          CourseJumpTarget.start => l10n.parksMapJumpStart,
          CourseJumpTarget.finish => l10n.parksMapJumpFinish,
          CourseJumpTarget.startFinish ||
          CourseJumpTarget.course =>
            l10n.parksMapJumpStartFinish,
        },
        onTap: () => onJump(jump),
        excludeSemantics: true,
        child: InkWell(
          onTap: () => onJump(jump),
          borderRadius: BorderRadius.circular(4),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Align(widthFactor: 1, child: row(mark, label)),
          ),
        ),
      );
    }

    // semantics-children: a group name, read once before the controls inside it
    return Semantics(
      container: true,
      label: l10n.parksLegendTitle,
      child: Wrap(
        key: const Key('park-course-legend'),
        spacing: 16,
        runSpacing: 8,
        children: [
          // The boxes replace the pins on the map, so the key names the boxes.
          if (zones != null)
            if (shared)
              item(
                const Key('park-course-legend-start-finish-box'),
                _BoxSwatch(darkBasemap: darkBasemap, which: null),
                l10n.parksLegendStartFinish,
                CourseJumpTarget.startFinish,
              )
            else ...[
              item(
                const Key('park-course-legend-start-box'),
                _BoxSwatch(darkBasemap: darkBasemap, which: GateWhich.start),
                l10n.parksLegendStart,
                CourseJumpTarget.start,
              ),
              item(
                const Key('park-course-legend-finish-box'),
                _BoxSwatch(darkBasemap: darkBasemap, which: GateWhich.finish),
                l10n.parksLegendFinish,
                CourseJumpTarget.finish,
              ),
            ]
          else if (shared)
            item(
              const Key('park-course-legend-start-finish'),
              CourseEndMarker(
                icon: Icons.flag_outlined,
                fill: ends.success,
                ink: ends.onSuccess,
                ring: ring,
              ),
              l10n.parksLegendStartFinish,
              CourseJumpTarget.startFinish,
            )
          else ...[
            item(
              const Key('park-course-legend-start'),
              CourseEndMarker(
                icon: Icons.play_arrow,
                fill: ends.success,
                ink: ends.onSuccess,
                ring: ring,
              ),
              l10n.parksLegendStart,
              CourseJumpTarget.start,
            ),
            item(
              const Key('park-course-legend-finish'),
              CourseEndMarker(
                icon: Icons.flag_outlined,
                fill: ends.danger,
                ink: ends.onDanger,
                ring: ring,
              ),
              l10n.parksLegendFinish,
              CourseJumpTarget.finish,
            ),
          ],
          if (hasWalkIn)
            item(
              const Key('park-course-legend-walk-in'),
              CustomPaint(
                painter: _WalkInSwatchPainter(
                  colour: mapTrackLine(darkBasemap: darkBasemap),
                  casing: ring.withValues(alpha: 0.25),
                ),
              ),
              l10n.parksLegendWalkIn,
            ),
          if (checkpointCount > 0)
            item(
              const Key('park-course-legend-checkpoints'),
              CourseCheckpointTag(
                number: '1',
                fill: ring,
                ink: basemapVoidColour(darkBasemap: darkBasemap),
              ),
              l10n.parksLegendCheckpoints,
            ),
          if (hasTurn)
            item(
              const Key('park-course-legend-turnaround'),
              Center(
                child: Icon(Icons.u_turn_left,
                    size: 18, color: mapOverlayOutline(darkBasemap: darkBasemap)),
              ),
              l10n.parksLegendTurnAround,
            ),
          item(
            const Key('park-course-legend-direction'),
            const Center(child: CourseChevronGlyph(0)),
            l10n.parksLegendDirection,
          ),
        ],
      ),
    );
  }
}

/// The walk to the start as the map draws it, for the key: a dashed line
/// over its faint casing.
class _WalkInSwatchPainter extends CustomPainter {
  final Color colour;
  final Color casing;
  const _WalkInSwatchPainter({required this.colour, required this.casing});

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    canvas.drawLine(
      Offset(0, y),
      Offset(size.width, y),
      Paint()
        ..color = casing
        ..strokeWidth = 5,
    );
    final dash = Paint()
      ..color = colour
      ..strokeWidth = 3;
    for (var x = 0.0; x < size.width; x += 8) {
      canvas.drawLine(
        Offset(x, y),
        Offset(math.min(x + 4, size.width), y),
        dash,
      );
    }
  }

  @override
  bool shouldRepaint(_WalkInSwatchPainter old) =>
      old.colour != colour || old.casing != casing;
}

/// A box as the map draws it, for the key: the fill, its outline and its
/// cased timing line, solid for the start, chequered for the finish, and for
/// a box the start and finish share ([which] null) the start colour with a
/// chequered line across its middle.
class _BoxSwatch extends StatelessWidget {
  final bool darkBasemap;
  final GateWhich? which;
  const _BoxSwatch({required this.darkBasemap, required this.which});

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _BoxSwatchPainter(
      colour: which == GateWhich.finish
          ? mapFinishZoneColour(darkBasemap: darkBasemap)
          : mapStartZoneColour(darkBasemap: darkBasemap),
      chequered: which != GateWhich.start,
      centred: which == null,
      casing: mapOverlayOutline(darkBasemap: darkBasemap),
    ),
  );
}

class _BoxSwatchPainter extends CustomPainter {
  final Color colour;
  final bool chequered;
  final bool centred;
  final Color casing;
  const _BoxSwatchPainter({
    required this.colour,
    required this.chequered,
    required this.centred,
    required this.casing,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final top = size.height * 0.2;
    final bottom = size.height * 0.8;
    final edge = centred ? (top + bottom) / 2 : top;
    final band = Rect.fromLTRB(0, top, size.width, bottom);
    canvas
      ..drawRect(
        band,
        Paint()..color = colour.withValues(alpha: mapZoneFillOpacity),
      )
      ..drawRect(
        band,
        Paint()
          ..color = colour
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      )
      ..drawLine(
        Offset(band.left, edge),
        Offset(band.right, edge),
        Paint()
          ..color = casing
          ..strokeWidth = 4,
      )
      ..drawLine(
        Offset(band.left, edge),
        Offset(band.right, edge),
        Paint()
          ..color = colour
          ..strokeWidth = 2.5,
      );
    if (chequered) {
      final white = Paint()
        ..color = Colors.white
        ..strokeWidth = 2.5;
      for (var x = band.left + 2.5; x < band.right; x += 5) {
        canvas.drawLine(
          Offset(x, edge),
          Offset((x + 2.5).clamp(0, band.right), edge),
          white,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_BoxSwatchPainter old) =>
      old.colour != colour ||
      old.chequered != chequered ||
      old.centred != centred ||
      old.casing != casing;
}

/// Which course a tap on the park overview picks, from every line under the
/// finger ([hits], course indexes in any order). Courses often share a trail,
/// so a tap lands on several: the one drawn on top is picked, the lowest
/// index while none of them is [selected], and a tap where the picked course
/// runs steps to the next one sharing that trail, wrapping round. Null when
/// the tap hit no line.
int? tappedCourse(Iterable<int> hits, int? selected) {
  final under = hits.toSet().toList()..sort();
  if (under.isEmpty) return null;
  final at = selected == null ? -1 : under.indexOf(selected);
  return under[(at + 1) % under.length];
}

/// The unpicked courses on the park map keep their cased line at a narrower
/// width than a run's track; the picked one is a [CourseLine] (decisions
/// § 2919, § 2920).
const double kParkCourseLineWidth = 3;

/// Every course of one park on a map the reader can pan and zoom
/// ([parkCourseLineColour] colours each, which the course cards' strips
/// repeat), with each distinct start marked (decisions § 2612). A tap on a
/// line picks its course ([onSelect]); a picked course is drawn over the
/// others faded, framed alone, and its start says "Start here".
///
/// The map frames every course when it opens and the picked course on a pick,
/// each above what the page says covers its foot ([coveredBottom], the course
/// sheet). Once the reader has moved it by hand (a drag, a pinch, a fling, the
/// zoom buttons, Where I am), a line arriving late never moves the camera;
/// only a pick, an unpick or [ParkCoursesOverviewMapState.frame] does
/// (decisions § 2919).
class ParkCoursesOverviewMap extends StatefulWidget {
  final List<List<Waypoint>> lines;
  final int? selected;
  final ({double lat, double lng})? selectedStart;
  final ValueChanged<int>? onSelect;

  /// How much of the map's foot the page covers right now, so a frame keeps
  /// the course above it.
  final double Function()? coveredBottom;

  /// The picked course's official distance, laps and shape, which place its
  /// distance marks over one pass ([CourseLine]).
  final double? pickedDistanceM;
  final int? pickedLaps;
  final bool pickedOutAndBack;

  /// Whether the reader has moved the map off its frame: true after a drag,
  /// a pinch, a zoom button or Where I am, false once [frame] puts it back.
  /// The page shows its round Whole course while it is true (issue #1631).
  final ValueChanged<bool>? onAwayChanged;

  const ParkCoursesOverviewMap({
    super.key,
    required this.lines,
    this.selected,
    this.selectedStart,
    this.onSelect,
    this.coveredBottom,
    this.pickedDistanceM,
    this.pickedLaps,
    this.pickedOutAndBack = false,
    this.onAwayChanged,
  });

  @override
  State<ParkCoursesOverviewMap> createState() => ParkCoursesOverviewMapState();
}

class ParkCoursesOverviewMapState extends State<ParkCoursesOverviewMap>
    with SingleTickerProviderStateMixin {
  final MapController _map = MapController();
  final LayerHitNotifier<int> _hits = ValueNotifier(null);
  late final AnimationController _move;
  bool _ready = false;
  bool _readerMoved = false;
  bool _away = false;
  ({LatLng at, double accuracyM})? _reader;

  /// Tells the page after the frame, since a frame can be made while the
  /// page builds (a pick changing [ParkCoursesOverviewMap.selected]).
  void _setAway(bool away) {
    if (_away == away) return;
    _away = away;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _away == away) widget.onAwayChanged?.call(away);
    });
  }

  /// Where the camera is: what a widget test reads after a frame.
  @visibleForTesting
  MapCamera get camera => _map.camera;

  /// Whether the reader has moved the map since it opened.
  @visibleForTesting
  bool get readerMoved => _readerMoved;

  @override
  void initState() {
    super.initState();
    _move = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    );
  }

  @override
  void didUpdateWidget(ParkCoursesOverviewMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_ready) return;
    if (oldWidget.selected != widget.selected) {
      frame();
    } else if (!_readerMoved && !_sameLines(oldWidget.lines, widget.lines)) {
      frame();
    }
  }

  static bool _sameLines(List<List<Waypoint>> a, List<List<Waypoint>> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].length != b[i].length) return false;
      if (a[i].isNotEmpty &&
          (a[i].first != b[i].first || a[i].last != b[i].last)) {
        return false;
      }
    }
    return true;
  }

  @override
  void dispose() {
    _move.dispose();
    _hits.dispose();
    _map.dispose();
    super.dispose();
  }

  List<LatLng> _framed() {
    final s = widget.selected;
    final lines = s != null && s >= 0 && s < widget.lines.length
        ? [widget.lines[s]]
        : widget.lines;
    return [
      for (final l in lines)
        for (final w in l) _ll(w),
    ];
  }

  /// What the page covers at the map's sides and foot. Read without a
  /// dependency: the foot follows every drag of the sheet.
  EdgeInsets _covered() {
    final chrome =
        context.getInheritedWidgetOfExactType<MapChromeInsets>()?.insets ??
            EdgeInsets.zero;
    final sheet = widget.coveredBottom?.call() ?? 0;
    return EdgeInsets.only(
      left: chrome.left,
      right: chrome.right,
      // A frame needs some map left above the sheet to land in.
      bottom: (sheet > 0 ? sheet : chrome.bottom)
          .clamp(0, math.max(0.0, _map.camera.size.height - 120)),
    );
  }

  CameraFit _fit(List<LatLng> pts) => CameraFit.coordinates(
        coordinates: pts,
        padding: const EdgeInsets.all(28) + _covered(),
        maxZoom: 16,
      );

  /// Frames the picked course, or every course when none is picked, above
  /// what covers the map's foot: eased, or at once when the reader has asked
  /// for less motion. The way back to the whole course after any move.
  void frame({bool animated = true}) {
    if (!_ready) return;
    final pts = _framed();
    if (pts.isEmpty) return;
    _move.stop();
    _setAway(false);
    final fit = _fit(pts);
    if (!animated || reduceMotion(context)) {
      _map.fitCamera(fit);
      return;
    }
    _animateTo(fit.fit(_map.camera));
  }

  void _animateTo(MapCamera to) {
    final from = _map.camera;
    final curve =
        CurvedAnimation(parent: _move, curve: AppMotion.curveEmphasised);
    void step() {
      final t = curve.value;
      _map.move(
        LatLng(
          from.center.latitude + (to.center.latitude - from.center.latitude) * t,
          from.center.longitude +
              (to.center.longitude - from.center.longitude) * t,
        ),
        from.zoom + (to.zoom - from.zoom) * t,
      );
    }

    _move.addListener(step);
    _move.forward(from: 0).whenCompleteOrCancel(() {
      _move.removeListener(step);
      curve.dispose();
    });
  }

  /// One zoom step in ([delta] 1) or out (-1) about the map's centre: the
  /// reader's own move, so nothing re-frames after it.
  void zoomBy(double delta) {
    if (!_ready) return;
    _readerMoved = true;
    _setAway(true);
    _move.stop();
    final c = _map.camera;
    _map.move(c.center, mapZoomStep(c, delta));
  }

  /// Marks the reader's place and moves the map to it, no further out than
  /// it is, centred in the map left above what covers its foot.
  void showPlace(({double lat, double lng}) point, {double accuracyM = 0}) {
    if (!_ready) return;
    _readerMoved = true;
    _setAway(true);
    _move.stop();
    setState(() => _reader = (at: LatLng(point.lat, point.lng), accuracyM: accuracyM));
    final zoom = math.max(_map.camera.zoom, 15.0);
    final at = _map.camera.withPosition(
      center: LatLng(point.lat, point.lng),
      zoom: zoom,
    );
    final covered = _covered();
    _map.move(
      at.screenOffsetToLatLng(
        Offset(
          (at.size.width + covered.right - covered.left) / 2,
          (at.size.height + covered.bottom) / 2,
        ),
      ),
      zoom,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final darkBasemap = currentBasemapIsDark(context);
    final ends = _endPalette(darkBasemap);
    final ring = mapOverlayOutline(darkBasemap: darkBasemap);
    final lines = widget.lines;
    final drawn = [
      for (var i = 0; i < lines.length; i++)
        if (lines[i].length >= 2) i,
    ];
    if (drawn.isEmpty) return const SizedBox.shrink();
    final selected = widget.selected;
    final starts = <Waypoint>[];
    for (final i in drawn) {
      final s = lines[i].first;
      final near = starts.any((o) =>
          haversineMetres(o.lat, o.lng, s.lat, s.lng) <= kParkStartMergeM);
      if (!near) starts.add(s);
    }
    final start = widget.selectedStart;
    final onSelect = widget.onSelect;
    final reader = _reader;
    // semantics-children: the reader's place keeps its own node
    return Semantics(
      container: true,
      label: l10n.parksMapParkLabel(drawn.length),
      child: FlutterMap(
        mapController: _map,
        options: MapOptions(
          backgroundColor: basemapVoidColour(darkBasemap: darkBasemap),
          initialCameraFit: CameraFit.coordinates(
            coordinates: _framed(),
            padding: const EdgeInsets.all(28),
            maxZoom: 16,
          ),
          // North-up like every other map: the stack has no compass.
          interactionOptions: const InteractionOptions(
            flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
          ),
          onMapReady: () {
            // The sheet knows how much of the map it covers only once it has
            // laid out, and a move made here is undone by flutter_map's size
            // report (decisions § 2916), so the opening frame waits a frame.
            WidgetsBinding.instance.scheduleFrameCallback((_) {
              if (!mounted) return;
              _ready = true;
              frame(animated: false);
            });
          },
          onPositionChanged: (_, hasGesture) {
            if (!hasGesture) return;
            _readerMoved = true;
            _setAway(true);
          },
        ),
        children: [
          basemapTileLayer(urlTemplate: currentTileUrl(context)),
          PolylineLayer(
            key: const ValueKey('park-overview-lines'),
            polylines: [
              for (final i in drawn.reversed)
                if (i != selected)
                  ...solidMapLine(
                    [for (final w in lines[i]) _ll(w)],
                    parkCourseLineColour(i, darkBasemap: darkBasemap)
                        .withValues(alpha: selected == null ? 1 : 0.3),
                    width: kParkCourseLineWidth,
                  ),
            ],
          ),
          if (selected != null && drawn.contains(selected))
            CourseLine(
              points: [for (final w in lines[selected]) _ll(w)],
              colour: parkCourseLineColour(selected, darkBasemap: darkBasemap),
              darkBasemap: darkBasemap,
              unit: activeDistanceUnit,
              officialDistanceM: widget.pickedDistanceM,
              laps: widget.pickedLaps,
              outAndBack: widget.pickedOutAndBack,
              keyPrefix: 'park-overview-picked',
            ),
          if (onSelect != null)
            GestureDetector(
              behavior: HitTestBehavior.deferToChild,
              onTap: () {
                final hit = _hits.value?.hitValues;
                if (hit == null) return;
                final next = tappedCourse(hit, selected);
                if (next != null) onSelect(next);
              },
              child: PolylineLayer<int>(
                key: const ValueKey('park-overview-hits'),
                hitNotifier: _hits,
                minimumHitbox: 14,
                polylines: [
                  for (final i in drawn)
                    Polyline<int>(
                      points: [for (final w in lines[i]) _ll(w)],
                      strokeWidth: 4,
                      color: Colors.transparent,
                      hitValue: i,
                    ),
                ],
              ),
            ),
          // The marks are decoration: a tap on a start marker, or through
          // the Start here tag, reaches the line under it and picks its
          // course, and a drag that starts on one still moves the map.
          if (selected == null)
            IgnorePointer(
              child: MarkerLayer(
                key: const ValueKey('park-overview-starts'),
                markers: [
                  for (final s in starts)
                    Marker(
                      point: _ll(s),
                      width: 24,
                      height: 24,
                      child: CourseEndMarker(
                        icon: Icons.play_arrow,
                        fill: ends.success,
                        ink: ends.onSuccess,
                        ring: ring,
                      ),
                    ),
                ],
              ),
            )
          else if (start != null)
            IgnorePointer(
              child: MarkerLayer(
                key: const ValueKey('park-overview-start-here'),
                markers: [
                  Marker(
                    point: LatLng(start.lat, start.lng),
                    width: 180,
                    height: 56,
                    alignment: Alignment.topCenter,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: _StartHereTag(darkBasemap: darkBasemap),
                    ),
                  ),
                ],
              ),
            ),
          if (reader != null)
            IgnorePointer(
              child: Stack(
                children: [
                  if (reader.accuracyM > 0)
                    CircleLayer(circles: [
                      CircleMarker(
                        point: reader.at,
                        radius: reader.accuracyM,
                        useRadiusInMeter: true,
                        color: ReaderPlaceDot.dotColour.withValues(alpha: 0.15),
                        borderColor:
                            ReaderPlaceDot.dotColour.withValues(alpha: 0.4),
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
                            key: ValueKey('park-reader-place')),
                      ),
                    ),
                  ]),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _StartHereTag extends StatelessWidget {
  final bool darkBasemap;
  const _StartHereTag({required this.darkBasemap});

  @override
  Widget build(BuildContext context) {
    final ink = mapBoxInk(darkBasemap: darkBasemap);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: mapStartZoneColour(darkBasemap: darkBasemap),
          shape: StadiumBorder(
            side: BorderSide(
              width: 2,
              color: mapOverlayOutline(darkBasemap: darkBasemap),
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 2, 10, 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.flag_outlined, size: 18, color: ink),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  AppLocalizations.of(context).parksStartHere,
                  key: const Key('park-overview-start-here-label'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context)
                      .textTheme
                      .labelLarge
                      ?.copyWith(color: ink, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
