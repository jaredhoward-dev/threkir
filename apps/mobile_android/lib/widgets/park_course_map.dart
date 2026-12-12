import 'dart:math' as math;

import 'package:core_models/core_models.dart' show GlobalSegmentRow, Waypoint;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show BoxParentData, RenderShiftedBox;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppMotion, AppSemanticColors, ChartPalette, ReaderPlaceDot;

import '../course_gates.dart';
import '../course_jump.dart';
import '../gate_crossing.dart' show Gate;
import '../l10n/gen/app_localizations.dart';
import '../l10n/list_format.dart';
import '../park_courses.dart'
    show CheckpointMark, CourseCheckpoint, checkpointMarks, regionName;
import '../park_map.dart'
    show
        FitFrame,
        ParkMapBounds,
        ParkMapPoint,
        PlaceGroup,
        PlaceLevel,
        fitView,
        groupByPlace;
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

  final casing = mapOverlayOutline(darkBasemap: darkBasemap);
  Color colourOf(GateWhich? w) => w == GateWhich.finish
      ? mapFinishZoneColour(darkBasemap: darkBasemap)
      : mapStartZoneColour(darkBasemap: darkBasemap);
  final edges = <Polyline>[];
  for (final p in boxes.parts) {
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
      key: const ValueKey('park-course-boxes'),
      polygons: [
        for (final p in boxes.parts)
          Polygon(
            points: [for (final q in p.box) _gp(q)],
            color: colourOf(p.which).withValues(alpha: mapZoneFillOpacity),
            borderColor: colourOf(p.which),
            borderStrokeWidth: 2,
          ),
      ],
    ),
    PolylineLayer(
        key: const ValueKey('park-course-box-edges'), polylines: edges),
    MarkerLayer(
      key: const ValueKey('park-course-box-markers'),
      markers: [
        for (final mk in boxes.markers)
          Marker(
            point: _gp(mk.at),
            width: 190,
            // A tag that is a button gets a 48 dp tall hit area around it.
            height: onTap == null ? 34 : 48,
            alignment: mk.at.lng <= centreLng
                ? Alignment.centerRight
                : Alignment.centerLeft,
            child: Align(
              alignment: mk.at.lng <= centreLng
                  ? Alignment.centerLeft
                  : Alignment.centerRight,
              child: _BoxMarker(
                key: ValueKey('park-course-box-${mk.which?.name ?? 'both'}'),
                which: mk.which,
                label: switch (mk.which) {
                  GateWhich.start => startLabel,
                  GateWhich.finish => finishLabel,
                  null => bothLabel,
                },
                darkBasemap: darkBasemap,
                onTap: onTap == null ? null : () => onTap(mk.which),
                tapLabel: tapLabel?.call(mk.which),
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
  if (MediaQuery.disableAnimationsOf(context)) {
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
                      child: ActionChip(
                        key: const ValueKey('park-course-look-around'),
                        onPressed: lookAround,
                        avatar: const Icon(Icons.open_in_full, size: 18),
                        label: Text(l10n.parksMapLookAround),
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
              child: SizedBox.square(dimension: 22, child: mark),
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

/// One park on the parks map (decisions § 2612): where `parkMarkerPoint`
/// puts it, its name, its `region_code` and how many courses it has.
@immutable
class ParkMapPin {
  final String id;
  final String name;
  final String regionCode;

  /// Null until the courses are read, or when that read failed: the chip
  /// then shows no count rather than "0 courses".
  final int? courseCount;
  final ParkMapPoint point;

  /// The signed-in reader has a collection tick here (decisions § 2939): a
  /// check in the chip and Done in its name, as web's pill.
  final bool done;

  const ParkMapPin({
    required this.id,
    required this.name,
    required this.regionCode,
    required this.courseCount,
    required this.point,
    this.done = false,
  });
}

/// Every park on one map: a chip per park with its name and a "{n} courses"
/// tag over a dot on the spot, which opens the park (decisions § 2663), and
/// where chips would overlap, one marker per place ([groupByPlace], issue
/// #1548). Frames the pins until the reader moves the map, and reports every
/// settled view so the page can count the parks in it.
class ParksMap extends StatefulWidget {
  final List<ParkMapPin> pins;
  final ValueChanged<String> onOpen;

  /// Every settled view, and whether the reader moved the map to it (a drag,
  /// pinch or fling) rather than a fit or a tap.
  final void Function(ParkMapBounds view, bool byReader)? onView;

  /// A tap on a group of parks on one spot, which no zoom parts.
  final ValueChanged<List<String>>? onSpot;

  /// How much of the map's foot the page covers right now (its list sheet),
  /// so a fit keeps the parks above it.
  final double Function()? coveredBottom;

  const ParksMap({
    super.key,
    required this.pins,
    required this.onOpen,
    this.onView,
    this.onSpot,
    this.coveredBottom,
  });

  @override
  State<ParksMap> createState() => ParksMapState();
}

class ParksMapState extends State<ParksMap> {
  final MapController _map = MapController();
  bool _ready = false;
  bool _readerMoved = false;

  /// Whether the reader has moved the map since the last report.
  bool _gestured = false;
  ({LatLng at, double accuracyM})? _reader;

  /// Where the camera is: what a widget test reads after a frame.
  @visibleForTesting
  MapCamera get camera => _map.camera;

  /// Marks the reader's place and moves the map to it, no further out than
  /// it is.
  void showPlace(ParkMapPoint point, {double accuracyM = 0}) {
    if (!_ready) return;
    _readerMoved = true;
    _gestured = true;
    setState(
        () => _reader = (at: LatLng(point.lat, point.lng), accuracyM: accuracyM));
    _centre(point, math.max(_map.camera.zoom, _kParksLocateZoom));
    _report();
  }

  /// One zoom step in ([delta] 1) or out (-1) about the map's centre.
  void zoomBy(double delta) {
    if (!_ready) return;
    _readerMoved = true;
    _gestured = true;
    final c = _map.camera;
    _map.move(c.center, (c.zoom + delta).clamp(2, 18).toDouble());
    _report();
  }

  /// Back to every park the map holds, after the reader has moved it.
  void frameAll() {
    if (!_ready) return;
    _gestured = true;
    _frame();
    _report();
  }

  /// Fits the map to some parks (a list row's state); one spot is centred.
  void fitParks(List<ParkMapPoint> points) {
    if (!_ready || points.isEmpty) return;
    _readerMoved = true;
    final camera = fitView(points, _fitFrame(0, _kParkRowFitMaxZoom));
    if (camera == null) {
      _centre(points.first, math.max(_map.camera.zoom, _kParkRowFitMaxZoom - 2));
    } else {
      _map.move(LatLng(camera.center.lat, camera.center.lng), camera.zoom);
    }
    _report();
  }

  double _coveredBottom() => widget.coveredBottom?.call() ?? 0;

  /// Moves [point] to the middle of the map left above the sheet, at [zoom].
  void _centre(ParkMapPoint point, double zoom) {
    final at = _map.camera.withPosition(
      center: LatLng(point.lat, point.lng),
      zoom: zoom,
    );
    _map.move(
      at.screenOffsetToLatLng(
        Offset(at.size.width / 2, at.size.height / 2 + _coveredBottom() / 2),
      ),
      zoom,
    );
  }

  /// The map as [fitView] frames it: room for a marker's chip above its
  /// point and half a chip each side, above whatever covers its foot.
  FitFrame _fitFrame(double minZoom, double maxZoom) {
    final size = _map.camera.size;
    final scaler = MediaQuery.textScalerOf(context);
    final chipMax = math.max(
      0.0,
      math.min(
        scaler.scale(kParkChipMaxWidth),
        size.width - 2 * kParkChipEdgeInset,
      ),
    );
    final chipHeight =
        parkChipHeight(Theme.of(context).textTheme.labelLarge, scaler);
    final side = chipMax / 2 + kParkChipEdgeInset;
    return (
      width: size.width,
      height: size.height,
      padding: (
        top: chipHeight + _kParkStemHeight + _kParkDotSize + kParkChipEdgeInset,
        right: side,
        bottom: _coveredBottom() + 2 * kParkChipEdgeInset,
        left: side,
      ),
      tileSize: 256,
      minZoom: minZoom,
      maxZoom: maxZoom,
    );
  }

  @override
  void didUpdateWidget(ParksMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_ready && !_samePins(oldWidget.pins, widget.pins)) {
      if (!_readerMoved) _frame();
      _report();
    }
  }

  static bool _samePins(List<ParkMapPin> a, List<ParkMapPin> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].point != b[i].point ||
          a[i].done != b[i].done) {
        return false;
      }
    }
    return true;
  }

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  void _frame() {
    final pins = widget.pins;
    if (pins.isEmpty) return;
    if (pins.length == 1) {
      _centre(pins.first.point, 10);
      return;
    }
    _map.fitCamera(
      CameraFit.coordinates(
        coordinates: [for (final p in pins) LatLng(p.point.lat, p.point.lng)],
        padding: EdgeInsets.fromLTRB(56, 56, 56, 56 + _coveredBottom()),
        maxZoom: 12,
      ),
    );
  }

  /// Reports the view after the frame: a camera change can land inside a
  /// build (new pins arriving), where the page may not set its state.
  void _report() {
    if (widget.onView == null || !_ready) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final onView = widget.onView;
      if (!mounted || onView == null) return;
      final b = _map.camera.visibleBounds;
      final byReader = _gestured;
      _gestured = false;
      onView(
        (south: b.south, west: b.west, north: b.north, east: b.east),
        byReader,
      );
    });
  }

  /// A group's tap: exactly its parks, at least one zoom step closer
  /// ([fitView]), so the group splits; parks on one spot, which no zoom
  /// parts, go to [ParksMap.onSpot] to be listed instead.
  void _openGroup(List<ParkMapPin> group) {
    if (!_ready) return;
    final camera = fitView(
      [for (final p in group) p.point],
      _fitFrame(
        math.min(_map.camera.zoom + 1, _kParkPinsUngroupZoom),
        _kParkPinsUngroupZoom,
      ),
    );
    if (camera == null) {
      widget.onSpot?.call([for (final p in group) p.id]);
      return;
    }
    _readerMoved = true;
    // The reader's own move: a list the sheet was holding gives way.
    _gestured = true;
    _map.move(LatLng(camera.center.lat, camera.center.lng), camera.zoom);
    _report();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final darkBasemap = currentBasemapIsDark(context);
    final reader = _reader;
    // semantics-children: each pin is its own button inside the map's name
    return Semantics(
      container: true,
      label: l10n.parksMapLabel,
      child: FlutterMap(
        mapController: _map,
        options: MapOptions(
          backgroundColor: basemapVoidColour(darkBasemap: darkBasemap),
          initialCenter: const LatLng(38, -78),
          initialZoom: 5,
          interactionOptions: const InteractionOptions(
            flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
          ),
          onMapReady: () {
            // flutter_map reports the map's size to its layers in a callback
            // after this one, with the camera the map was built at; a move
            // made here is undone in the tile layer by that report, which
            // prunes the move's tiles and reloads the opening view's
            // (decisions § 2916). So the frame waits for the next frame.
            WidgetsBinding.instance.scheduleFrameCallback((_) {
              if (!mounted) return;
              _ready = true;
              _frame();
              _report();
            });
          },
          onPositionChanged: (_, hasGesture) {
            if (hasGesture) {
              _readerMoved = true;
              _gestured = true;
            }
          },
          onMapEvent: (e) {
            if (e is MapEventMoveEnd ||
                e is MapEventFlingAnimationEnd ||
                e is MapEventDoubleTapZoomEnd ||
                e is MapEventScrollWheelZoom) {
              _report();
            }
          },
        ),
        children: [
          basemapTileLayer(urlTemplate: currentTileUrl(context)),
          _ParkPinsLayer(
            pins: widget.pins,
            onOpen: widget.onOpen,
            onOpenGroup: _openGroup,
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
                            key: ValueKey('parks-reader-place')),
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

/// The template's nearby zoom for a locate (`openCamera` 'here').
const double _kParksLocateZoom = 12;

/// From this zoom up every park gets its own chip, even two on one spot: a
/// crowded group's tap zooms to here at most, so it always parts.
const double _kParkPinsUngroupZoom = 14;

/// The closest a list row's fit to a state's parks comes.
const double _kParkRowFitMaxZoom = 12;

/// The parks map's markers (issue #1508, decisions § 2663, design B "one chip
/// family"): a 48 dp pill chip over an 8 dp stem and a 10 dp dot on the exact
/// spot. A park's chip is at most this wide at 1.0x text, its name cut with an
/// ellipsis first; the width grows with the text size up to the map's width.
const double kParkChipMaxWidth = 168;
const double _kParkChipHeight = 48;
const double _kParkStemHeight = 8;
const double _kParkDotSize = 10;

/// A done park's check in its chip (decisions § 2945), and the space after it.
const double _kParkDoneSize = 18;
const double _kParkDoneGap = 4;

/// A chip stays at least this far inside the map's left and right edges; its
/// stem and dot stay on the true point.
const double kParkChipEdgeInset = 8;

/// The edge clamp never slides a chip so far that its stem leaves the chip's
/// flat underside: at most half the chip less this inset on the 48 dp chip
/// (16 dp into its 24 dp radius, 1.4 dp from flat), the web's rule
/// (decisions § 2663). A taller chip has rounder ends, so the inset grows
/// with it ([parkChipStemInset]).
const double kParkChipStemInset = 16;

/// How near the end of a chip [chipHeight] tall its stem may sit: a third
/// of the height, [kParkChipStemInset] on the 48 dp chip, so the stem meets
/// the same fraction of the rounding at any text size (2.4 dp from flat on
/// an 82 dp chip, where a fixed 16 dp would sit 8.5 dp up the curve).
@visibleForTesting
double parkChipStemInset(double chipHeight) =>
    chipHeight * kParkChipStemInset / _kParkChipHeight;

/// How tall a marker chip is at [scaler]: the 48 dp floor, or its tallest
/// content once the text outgrows it, a line of the chip text (the name, or
/// the count in the crowd's 32 dp disc) in [base], `labelLarge`'s 14 dp step
/// at w800 as the chips set it. The chips have
/// no vertical padding, so this is the height they lay out at, the web's
/// `markerBox` rule (decisions § 2663).
@visibleForTesting
double parkChipHeight(TextStyle? base, TextScaler scaler) {
  final line = TextPainter(
    text: TextSpan(
      text: 'Hg',
      style: base?.copyWith(fontWeight: FontWeight.w800) ??
          const TextStyle(fontWeight: FontWeight.w800),
    ),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: 1,
  )..layout();
  final height = line.height;
  line.dispose();
  return math.max(_kParkChipHeight, math.max(32.0, height));
}

/// The air left between two chips the grouping keeps apart, as on the web
/// (its 176 px box is the 168 px chip plus this).
const double _kParkChipGap = 8;

/// How far the chip of a marker at [pointX] slides sideways, its dot left on
/// the point (decisions § 2663, the Dart twin of web's `chipEdgeShift`):
/// centred when it fits, else pushed to [kParkChipEdgeInset] from the nearer
/// edge, and centred in the map when wider than the room between the
/// margins; never more than half the chip less the stem inset for a chip
/// [chipHeight] tall ([parkChipStemInset]), so a park whose point is off
/// screen keeps its chip off screen too.
@visibleForTesting
double parkChipShift(
  double pointX,
  double chipWidth,
  double viewWidth, {
  double chipHeight = _kParkChipHeight,
}) {
  final left = pointX - chipWidth / 2;
  const lo = kParkChipEdgeInset;
  final hi = viewWidth - kParkChipEdgeInset - chipWidth;
  final target = hi < lo
      ? (viewWidth - chipWidth) / 2
      : math.min(hi, math.max(lo, left));
  final limit =
      math.max(0.0, chipWidth / 2 - parkChipStemInset(chipHeight));
  return math.min(limit, math.max(-limit, target - left));
}

/// Whether a park whose point projects to [offset] on a map [size] big takes
/// part in this frame's grouping: anywhere within one map's width or height
/// of the screen (decisions § 2699). The pins layer regroups on every camera
/// frame, and the grouping is quadratic in the parks it is given, so grouping
/// every park in the catalogue cost 1.5 ms a frame on a laptop at 500 parks
/// zoomed in, and 26 ms at 2,000, nearly all of it on parks nowhere near the
/// screen. A park a full map away from the screen cannot put its own chip on
/// it (a chip is never wider than the map and slides at most half its width
/// off its point), so leaving it out can only change the count of a crowd that
/// reaches out past the edge, which the tap-to-zoom recounts.
@visibleForTesting
bool parkPinNearView(Offset offset, Size size) =>
    offset.dx >= -size.width &&
    offset.dx <= 2 * size.width &&
    offset.dy >= -size.height &&
    offset.dy <= 2 * size.height;

/// The parks' markers at the map's current zoom: a chip per park where it has
/// room, and where chips would overlap, one chip per place (a country, a US
/// census region, a state, or nearby parks inside one state) that zooms in
/// on it ([groupByPlace], issue #1548). Each sits on its anchor, the park
/// nearest the middle of its parks, never on an average of them. Rebuilds with the
/// camera, so only the parks near the view are grouped ([parkPinNearView]).
class _ParkPinsLayer extends StatelessWidget {
  final List<ParkMapPin> pins;
  final ValueChanged<String> onOpen;
  final ValueChanged<List<ParkMapPin>> onOpenGroup;

  const _ParkPinsLayer({
    required this.pins,
    required this.onOpen,
    required this.onOpenGroup,
  });

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final viewWidth = camera.size.width;
    // The widest chip: 168 dp scaled with the text, never wider than the map
    // less its edge insets, so the name ellipsizes before a chip leaves it.
    final chipMax = math.max(
      0.0,
      math.min(
        scaler.scale(kParkChipMaxWidth),
        viewWidth - 2 * kParkChipEdgeInset,
      ),
    );
    // The chip's real height, as the web's box follows its content: the
    // 48 dp floor until the text outgrows it.
    final chipHeight =
        parkChipHeight(Theme.of(context).textTheme.labelLarge, scaler);
    final markerHeight = chipHeight + _kParkStemHeight + _kParkDotSize;
    // The marker box holds its chip slid as far as the clamp ever slides it
    // (half the chip less the stem inset either way) and no further, so the
    // map culls a marker once its chip would be wholly off screen.
    final markerWidth = math.max(
      chipMax,
      2 * (chipMax - parkChipStemInset(chipHeight)),
    );
    final near = <(ParkMapPin, Offset)>[
      for (final p in pins)
        if (camera.latLngToScreenOffset(LatLng(p.point.lat, p.point.lng))
            case final at when parkPinNearView(at, camera.size))
          (p, at),
    ];
    final ordered = [for (final (p, _) in near) p];
    // Grouped where each marker is drawn once slid in from the edges, a
    // park's chip taken at the widest a chip may be and a group at its
    // bubble's width (decisions § 2663, issue #1556).
    final List<PlaceGroup> groups = camera.zoom >= _kParkPinsUngroupZoom
        ? [
            for (var i = 0; i < ordered.length; i++)
              (level: PlaceLevel.park, key: null, members: [i], anchor: i),
          ]
        : groupByPlace(
            [
              for (final (p, at) in near)
                (
                  id: p.id,
                  name: p.name,
                  regionCode: p.regionCode,
                  courses: p.courseCount,
                  at: (x: at.dx, y: at.dy),
                ),
            ],
            (
              width: chipMax + _kParkChipGap,
              height: markerHeight + 2,
              groupWidth: chipHeight + _kParkChipGap,
            ),
            slide: (x, width) => parkChipShift(
              x,
              width - _kParkChipGap,
              viewWidth,
              chipHeight: chipHeight,
            ),
          );
    Marker marker(LatLng point, Widget chip, Color dot) => Marker(
          point: point,
          width: markerWidth,
          height: markerHeight,
          alignment: Alignment.topCenter,
          child: _ParkMarker(
            pointX: camera.latLngToScreenOffset(point).dx,
            viewWidth: viewWidth,
            dot: dot,
            chip: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: chipMax),
              child: chip,
            ),
          ),
        );
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final l10n = AppLocalizations.of(context);
    return MarkerLayer(
      key: const ValueKey('parks-map-pins'),
      markers: [
        for (final g in groups)
          if (g.members.length == 1)
            () {
              final pin = ordered[g.members.first];
              return marker(
                LatLng(pin.point.lat, pin.point.lng),
                _ParkPinChip(
                  key: ValueKey('parks-map-pin-${pin.id}'),
                  pin: pin,
                  onTap: () => onOpen(pin.id),
                ),
                semantic.success,
              );
            }()
          else
            () {
              final members = [for (final i in g.members) ordered[i]];
              final lead = members.first;
              final at = ordered[g.anchor];
              return marker(
                LatLng(at.point.lat, at.point.lng),
                _ParkGroupChip(
                  key: ValueKey('parks-map-group-${lead.id}'),
                  count: members.length,
                  place: placeName(l10n, g.level, g.key),
                  spot: members.every((p) => p.point == lead.point),
                  onTap: () => onOpenGroup(members),
                ),
                theme.colorScheme.primary,
              );
            }(),
      ],
    );
  }
}

/// One marker's column, anchored at its bottom centre on the point: the chip,
/// slid sideways just enough to stay on the map ([_EdgeClamp]), then the stem
/// and the dot, which never move off the point.
class _ParkMarker extends StatelessWidget {
  final double pointX;
  final double viewWidth;
  final Color dot;
  final Widget chip;

  const _ParkMarker({
    required this.pointX,
    required this.viewWidth,
    required this.dot,
    required this.chip,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        _EdgeClamp(pointX: pointX, viewWidth: viewWidth, child: chip),
        ExcludeSemantics(
          child: Container(
            width: 2,
            height: _kParkStemHeight,
            color: scheme.onSurface.withValues(alpha: 0.28),
          ),
        ),
        ExcludeSemantics(
          child: Container(
            width: _kParkDotSize,
            height: _kParkDotSize,
            decoration: BoxDecoration(
              color: dot,
              shape: BoxShape.circle,
              border: Border.all(color: scheme.surface, width: 2),
              boxShadow: [
                BoxShadow(
                  color: scheme.shadow.withValues(alpha: 0.3),
                  offset: const Offset(0, 1),
                  blurRadius: 3,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Lays its chip out at its own width and centres it over the marker's point,
/// then slides it by [parkChipShift] to stay [kParkChipEdgeInset] inside a map
/// [viewWidth] wide (issue #1508: chips ran off the screen).
class _EdgeClamp extends SingleChildRenderObjectWidget {
  final double pointX;
  final double viewWidth;

  const _EdgeClamp({
    required this.pointX,
    required this.viewWidth,
    required Widget super.child,
  });

  @override
  _RenderEdgeClamp createRenderObject(BuildContext context) =>
      _RenderEdgeClamp(pointX, viewWidth);

  @override
  void updateRenderObject(BuildContext context, _RenderEdgeClamp r) {
    r
      ..pointX = pointX
      ..viewWidth = viewWidth;
  }
}

class _RenderEdgeClamp extends RenderShiftedBox {
  _RenderEdgeClamp(this._pointX, this._viewWidth) : super(null);

  double _pointX;
  set pointX(double v) {
    if (v == _pointX) return;
    _pointX = v;
    markNeedsLayout();
  }

  double _viewWidth;
  set viewWidth(double v) {
    if (v == _viewWidth) return;
    _viewWidth = v;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final c = child;
    if (c == null) {
      size = constraints.smallest;
      return;
    }
    c.layout(constraints.loosen(), parentUsesSize: true);
    size = constraints.constrain(Size(constraints.maxWidth, c.size.height));
    final w = c.size.width;
    final centred = (size.width - w) / 2;
    final shift =
        parkChipShift(_pointX, w, _viewWidth, chipHeight: c.size.height);
    final dx =
        math.min(math.max(centred + shift, 0.0), math.max(0.0, size.width - w));
    (c.parentData! as BoxParentData).offset = Offset(dx, 0);
  }
}

/// The edge both marker chips draw: the theme's line token at full
/// strength. On a tile as light as the light chip's white fill, or as dark as
/// the dark chip's, the edge is the only thing separating chip from map, so it
/// is a boundary and owes 3:1 against every tile (decisions § 2663): the line
/// token reads 3.607:1 / 5.822:1 over white / black tiles in light and
/// 4.935:1 / 4.255:1 in dark, where the `onSurface@0.10` it replaced read
/// 1.224:1 on a white tile in light and 1.617:1 on a black one in dark.
/// Measured in park_course_map_test.dart.
@visibleForTesting
Color parkChipEdge(ColorScheme scheme) => scheme.outlineVariant;

/// The chip both marker kinds share: a 48 dp pill on the surface with a
/// hairline edge and a soft two-layer shadow, which shrinks to 0.97 while
/// pressed and wears a focus ring (2 dp surface gap, 2 dp primary) when a
/// keyboard reaches it.
class _MarkerChip extends StatefulWidget {
  final Color fill;
  final Color edge;
  final EdgeInsetsGeometry padding;
  final String label;
  final VoidCallback onTap;
  final Widget child;

  const _MarkerChip({
    required this.fill,
    required this.edge,
    required this.padding,
    required this.label,
    required this.onTap,
    required this.child,
  });

  @override
  State<_MarkerChip> createState() => _MarkerChipState();
}

class _MarkerChipState extends State<_MarkerChip> {
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      label: widget.label,
      onTap: widget.onTap,
      excludeSemantics: true,
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1,
        duration: reduceMotion ? Duration.zero : AppMotion.brief,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: widget.fill,
            shape: StadiumBorder(side: BorderSide(color: widget.edge)),
            shadows: [
              if (_focused) ...[
                BoxShadow(color: scheme.surface, spreadRadius: 2),
                BoxShadow(color: scheme.primary, spreadRadius: 4),
              ],
              BoxShadow(
                color: scheme.shadow.withValues(alpha: 0.06),
                offset: const Offset(0, 1),
                blurRadius: 2,
              ),
              BoxShadow(
                color: scheme.shadow.withValues(alpha: 0.10),
                offset: const Offset(0, 6),
                blurRadius: 16,
              ),
            ],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: widget.onTap,
              onHighlightChanged: (v) => setState(() => _pressed = v),
              onFocusChange: (v) => setState(() => _focused = v),
              customBorder: const StadiumBorder(),
              child: ConstrainedBox(
                constraints:
                    const BoxConstraints(minHeight: _kParkChipHeight),
                child: Padding(
                  padding: widget.padding,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [widget.child],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The name the parks map gives a place of [groupByPlace] and
/// `summarisePlaces`: a country, a US census region or a state. Null for an
/// area or a park, which the map names by its count or its own name. Twin of
/// web's `placeName` (place_names.svelte.ts).
String? placeName(AppLocalizations l10n, PlaceLevel level, String? key) {
  if (key == null) return null;
  switch (level) {
    case PlaceLevel.country:
      return key == 'US' ? l10n.parksPlaceUs : key;
    case PlaceLevel.censusRegion:
      return switch (key) {
        'northeast' => l10n.parksPlaceNortheast,
        'midwest' => l10n.parksPlaceMidwest,
        'south' => l10n.parksPlaceSouth,
        'west' => l10n.parksPlaceWest,
        _ => key,
      };
    case PlaceLevel.region:
      return regionName(key);
    case PlaceLevel.area:
    case PlaceLevel.park:
      return null;
  }
}

/// Parks too close to draw apart at this zoom: a count bubble, the count in a
/// primary disc on a 48 dp chip, whose name says the place they share; a tap
/// zooms in on them, or lists them when they are on one [spot]. A bubble, not
/// a pill named by its place: a pill as wide as a park's name let only two
/// markers across a phone, so neighbouring states merged and their parks went
/// unmarked (issue #1556).
class _ParkGroupChip extends StatelessWidget {
  final int count;
  final String? place;
  final bool spot;
  final VoidCallback onTap;

  const _ParkGroupChip({
    super.key,
    required this.count,
    required this.place,
    required this.spot,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final place = this.place;
    return _MarkerChip(
      fill: scheme.surface,
      edge: parkChipEdge(scheme),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      label: spot
          ? l10n.parksMapGroupListLabel(count)
          : place != null
              ? l10n.parksMapPlaceGroupLabel(count, place)
              : l10n.parksMapGroupLabel(count),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: scheme.primary,
          shape: const StadiumBorder(),
        ),
        child: Text(
          '$count',
          maxLines: 1,
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w800,
            color: scheme.onPrimary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

/// A park: its name on one line, cut with an ellipsis before the chip grows
/// past [kParkChipMaxWidth], and a "{n} courses" tag; opens the park. There
/// is no selected look: a park opens as a full page over the map, so an
/// inverted chip would only flash through the route's transition
/// (decisions § 2663).
class _ParkPinChip extends StatelessWidget {
  final ParkMapPin pin;
  final VoidCallback onTap;

  const _ParkPinChip({
    super.key,
    required this.pin,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = AppSemanticColors.of(context);
    final base = theme.textTheme.labelLarge;
    final count = pin.courseCount;
    final courses = count == null ? null : l10n.parksCourseCount(count);
    final label = courses == null
        ? pin.name
        : l10n.parksMapMarkerLabel(pin.name, courses);
    return _MarkerChip(
      fill: scheme.surface,
      edge: parkChipEdge(scheme),
      padding: EdgeInsetsDirectional.only(start: pin.done ? 10 : 14, end: 6),
      label: pin.done
          ? formatList(l10n, [label, l10n.collectionsUnitDone],
              kind: ListKind.plain)
          : label,
      onTap: onTap,
      // The name gives way first, the tag only once the name is gone, so
      // neither ever overflows the chip.
      child: Flexible(
        child: LayoutBuilder(
          builder: (context, box) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (pin.done) ...[
                Icon(
                  Icons.check_circle,
                  key: ValueKey('parks-map-pin-done-${pin.id}'),
                  size: _kParkDoneSize,
                  color: semantic.success,
                ),
                const SizedBox(width: _kParkDoneGap),
              ],
              Flexible(
                child: Text(
                  pin.name,
                  key: ValueKey('parks-map-pin-name-${pin.id}'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: base?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.14,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              if (courses != null) ...[
                const SizedBox(width: 8),
                Container(
                  constraints: BoxConstraints(
                    minHeight: 30,
                    // Less the gap, and the check when there is one, so the
                    // tag never pushes the row past the chip.
                    maxWidth: math.max(
                      0.0,
                      box.maxWidth -
                          8 -
                          (pin.done ? _kParkDoneSize + _kParkDoneGap : 0),
                    ),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: ShapeDecoration(
                    // The soft success tint: success over the surface, as web's
                    // --color-success-light.
                    color: Color.alphaBlend(
                      semantic.success.withValues(alpha: 0.12),
                      scheme.surface,
                    ),
                    shape: const StadiumBorder(),
                  ),
                  // A Row, not `alignment:`, which would make the tag take
                  // every pixel offered and leave the name none.
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          courses,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: semantic.success,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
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
  ({LatLng at, double accuracyM})? _reader;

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

  double _coveredBottom() {
    final covered = widget.coveredBottom?.call() ?? 0;
    // A frame needs some map left above the sheet to land in.
    return covered.clamp(0, math.max(0.0, _map.camera.size.height - 120));
  }

  CameraFit _fit(List<LatLng> pts) => CameraFit.coordinates(
        coordinates: pts,
        padding: EdgeInsets.fromLTRB(28, 28, 28, 28 + _coveredBottom()),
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
    final fit = _fit(pts);
    if (!animated || MediaQuery.disableAnimationsOf(context)) {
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
    _move.stop();
    final c = _map.camera;
    _map.move(c.center, (c.zoom + delta).clamp(2, 18).toDouble());
  }

  /// Marks the reader's place and moves the map to it, no further out than
  /// it is, centred in the map left above what covers its foot.
  void showPlace(({double lat, double lng}) point, {double accuracyM = 0}) {
    if (!_ready) return;
    _readerMoved = true;
    _move.stop();
    setState(() => _reader = (at: LatLng(point.lat, point.lng), accuracyM: accuracyM));
    final zoom = math.max(_map.camera.zoom, 15.0);
    final at = _map.camera.withPosition(
      center: LatLng(point.lat, point.lng),
      zoom: zoom,
    );
    _map.move(
      at.screenOffsetToLatLng(
        Offset(at.size.width / 2, at.size.height / 2 + _coveredBottom() / 2),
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
            if (hasGesture) _readerMoved = true;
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
