import 'dart:math' as math;

import 'package:core_models/core_models.dart' show DistanceUnit, kMetresPerMile;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:ui_kit/ui_kit.dart' show AppSemanticColors;

import '../course_gates.dart' show GatePoint, startFinishShareSpot;
import '../course_line_geometry.dart';
import '../preferences.dart' show UnitFormat;
import 'live_run_map.dart'
    show basemapVoidColour, mapCourseLineCasing, mapOverlayOutline;

/// A numbered checkpoint on a [CourseLine]: where it is, the text its tag
/// shows ("3", or "1, 2" where two checkpoints share a spot) and an [id] the
/// layer keys its marker by (`<keyPrefix>-checkpoint-<id>`).
class CourseLineCheckpoint {
  final LatLng point;
  final String label;
  final String id;
  const CourseLineCheckpoint({
    required this.point,
    required this.label,
    required this.id,
  });
}

/// A course drawn as a line to follow, not a filled shape (issue #1601,
/// decisions § 2920), for a `FlutterMap`'s children: a narrow line in
/// [colour] over a dark casing, growing with zoom from 3.5 dp at the zoom the
/// whole course frames at to 6 dp two levels in; when [picked], direction
/// chevrons and distance marks ("1 km" / "1 mi" in the reader's [unit])
/// placed by screen distance so they never crowd (`course_line_geometry`), the
/// marks beside the line once the reader's text is too large to sit on it;
/// and its [checkpoints], dots on the line until the camera gives neighbours
/// room for their numbers, when they become tags, with half a zoom level of
/// hysteresis. With [drawEnds], the start marker and, where the course does
/// not finish where it starts, the finish marker. It reads the camera, so
/// every placement is recomputed on every camera change, cached per zoom.
///
/// [framedZoom] is the zoom the line's width is 3.5 dp at; null fits the
/// line to the map's own size as the course maps frame it (28 dp padding).
/// [officialDistanceM], [laps] and [outAndBack] place the distance marks over
/// one pass of the course; a null unit draws no marks.
class CourseLine extends StatefulWidget {
  final List<LatLng> points;
  final Color colour;
  final bool darkBasemap;
  final bool picked;
  final List<CourseLineCheckpoint> checkpoints;
  final DistanceUnit? unit;
  final double? officialDistanceM;
  final int? laps;
  final bool outAndBack;
  final bool drawEnds;
  final double? framedZoom;

  /// Prefix of the layers' and markers' keys; null keys nothing.
  final String? keyPrefix;

  const CourseLine({
    super.key,
    required this.points,
    required this.colour,
    required this.darkBasemap,
    this.picked = true,
    this.checkpoints = const [],
    this.unit,
    this.officialDistanceM,
    this.laps,
    this.outAndBack = false,
    this.drawEnds = false,
    this.framedZoom,
    this.keyPrefix,
  });

  @override
  State<CourseLine> createState() => _CourseLineState();
}

class _CourseLineState extends State<CourseLine> {
  List<LatLng>? _forPoints;
  Size? _forSize;
  double _framedZoom = 0;
  double? _forZoom;
  TextScaler? _forScaler;
  DistanceUnit? _forUnit;
  final Map<int, CoursePillSize> _pillSizes = {};
  final Map<String, CoursePillSize> _tagSizes = {};
  List<CourseChevron> _chevrons = const [];
  List<CourseDistanceMark> _marks = const [];
  double _numbersZoom = double.negativeInfinity;
  double _onePxZoom = double.negativeInfinity;
  bool _numbersShown = false;

  Key? _key(String part) {
    final prefix = widget.keyPrefix;
    return prefix == null ? null : ValueKey('$prefix-$part');
  }

  List<CoursePoint> get _line =>
      [for (final p in widget.points) (lat: p.latitude, lng: p.longitude)];

  void _fitFramedZoom(MapCamera camera) {
    final size = camera.size;
    if (identical(_forPoints, widget.points) && _forSize == size) return;
    _forSize = size;
    _framedZoom = widget.framedZoom ??
        CameraFit.coordinates(
          coordinates: widget.points,
          padding: const EdgeInsets.all(kCourseFramePaddingPx),
          maxZoom: 17,
        ).fit(camera).zoom;
  }

  String _markLabel(int label, DistanceUnit unit) => UnitFormat.thresholdDistance(
        label * (unit == DistanceUnit.mi ? kMetresPerMile : 1000),
        unit,
        0,
      );

  void _place(double zoom) {
    final scaler = MediaQuery.textScalerOf(context);
    final resized = _forScaler != scaler || _forUnit != widget.unit;
    if (resized) {
      _forScaler = scaler;
      _forUnit = widget.unit;
      _pillSizes.clear();
      _tagSizes.clear();
    }
    final walk = !identical(_forPoints, widget.points);
    if (walk) {
      final at = [
        for (final c in widget.checkpoints)
          (lat: c.point.latitude, lng: c.point.longitude),
      ];
      _numbersZoom = checkpointNumbersZoom(at);
      _onePxZoom = checkpointNumbersZoom(at, minGapPx: 1);
      _numbersShown = zoom >= _numbersZoom;
    } else {
      _numbersShown = checkpointNumbersShown(
          shown: _numbersShown, zoom: zoom, numbersZoom: _numbersZoom);
    }
    if (walk || resized || _forZoom != zoom) {
      _forZoom = zoom;
      final line = _line;
      _chevrons = placeCourseChevrons(line, zoom: zoom);
      final unit = widget.unit;
      _marks = unit == null
          ? const []
          : placeCourseDistanceMarks(
              line,
              zoom: zoom,
              unitMetres: unit == DistanceUnit.mi ? kMetresPerMile : 1000,
              officialDistanceM: widget.officialDistanceM,
              laps: widget.laps,
              outAndBack: widget.outAndBack,
              pillSize: (label) => _pillSizes[label] ??=
                  CourseDistancePill.sizeOf(context, _markLabel(label, unit)),
            );
    }
    _forPoints = widget.points;
  }

  Marker _markMarker(CourseDistanceMark m, DistanceUnit unit) {
    final size = _pillSizes[m.label]!;
    final width = math.max(56.0, size.width);
    final height = math.max(kCourseMarkOnLineHeightPx, size.height);
    return Marker(
      point: LatLng(m.lat, m.lng),
      width: width,
      height: height,
      alignment: Alignment(2 * m.dx / width, 2 * m.dy / height),
      child: Center(
        child: CourseDistancePill(label: _markLabel(m.label, unit)),
      ),
    );
  }

  /// The numbered tags, grown with the reader's text as far as the closest
  /// two have room at [zoom].
  List<Marker> _tagMarkers(double zoom, {required Color fill, required Color ink}) {
    final base = [
      for (final k in widget.checkpoints)
        CourseCheckpointTag.baseSizeOf(k.label),
    ];
    final full = [
      for (final k in widget.checkpoints)
        _tagSizes[k.label] ??= CourseCheckpointTag.sizeOf(context, k.label),
    ];
    final growth = checkpointTagGrowth(
      zoom: zoom,
      onePxZoom: _onePxZoom,
      base: widestTagSize(base),
      full: widestTagSize(full),
    );
    return [
      for (final (i, k) in widget.checkpoints.indexed)
        if (grownTagSize(base[i], full[i], growth) case final size)
          Marker(
            point: k.point,
            width: size.width,
            height: size.height,
            child: CourseCheckpointTag(
              key: _key('checkpoint-${k.id}'),
              number: k.label,
              fill: fill,
              ink: ink,
            ),
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final points = widget.points;
    if (points.length < 2) return const SizedBox.shrink();
    final camera = MapCamera.of(context);
    final zoom = camera.zoom;
    _fitFramedZoom(camera);
    if (widget.picked || widget.checkpoints.isNotEmpty) _place(zoom);
    _forPoints = points;
    final dark = widget.darkBasemap;
    final width = courseLineWidth(zoom, _framedZoom);
    final ring = mapOverlayOutline(darkBasemap: dark);
    final voidColour = basemapVoidColour(darkBasemap: dark);
    final ends = dark ? AppSemanticColors.dark : AppSemanticColors.light;
    final unit = widget.unit;
    return Stack(
      children: [
        PolylineLayer(
          key: _key('line'),
          polylines: [
            Polyline(
              points: points,
              strokeWidth: courseLineCasingWidth(width),
              color: mapCourseLineCasing,
              strokeCap: StrokeCap.round,
              strokeJoin: StrokeJoin.round,
            ),
            Polyline(
              points: points,
              strokeWidth: width,
              color: widget.colour,
              strokeCap: StrokeCap.round,
              strokeJoin: StrokeJoin.round,
            ),
          ],
        ),
        if (widget.picked)
          MarkerLayer(
            key: _key('chevrons'),
            markers: [
              for (final c in _chevrons)
                Marker(
                  point: LatLng(c.lat, c.lng),
                  width: 18,
                  height: 18,
                  child: CourseChevronGlyph(c.angleRadians),
                ),
            ],
          ),
        if (widget.picked && unit != null)
          MarkerLayer(
            key: _key('marks'),
            markers: [
              for (final m in _marks)
                _markMarker(m, unit),
            ],
          ),
        if (widget.checkpoints.isNotEmpty)
          MarkerLayer(
            key: _key('checkpoints'),
            markers: [
              if (_numbersShown)
                ..._tagMarkers(zoom, fill: ring, ink: voidColour)
              else
                for (final k in widget.checkpoints)
                  Marker(
                    point: k.point,
                    width: 8,
                    height: 8,
                    child: CourseCheckpointDot(
                        key: _key('checkpoint-dot-${k.id}')),
                  ),
            ],
          ),
        if (widget.drawEnds)
          MarkerLayer(
            key: _key('ends'),
            markers: [
              if (!_endsShared)
                Marker(
                  point: points.last,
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
                point: points.first,
                width: 24,
                height: 24,
                child: CourseEndMarker(
                  icon: _endsShared ? Icons.flag_outlined : Icons.play_arrow,
                  fill: ends.success,
                  ink: ends.onSuccess,
                  ring: ring,
                ),
              ),
            ],
          ),
      ],
    );
  }

  /// Whether the line's two ends are one spot, the rule the course maps'
  /// keys and jumps read ([startFinishShareSpot]).
  bool get _endsShared => startFinishShareSpot(
        line: [
          for (final p in widget.points) GatePoint(p.latitude, p.longitude),
        ],
      );
}

/// The eight unblurred offset shadows that give a white glyph a 1 px dark
/// edge, because `Icon` has no stroke.
const List<Shadow> courseGlyphOutline = [
  Shadow(color: mapCourseLineCasing, offset: Offset(1, 0)),
  Shadow(color: mapCourseLineCasing, offset: Offset(-1, 0)),
  Shadow(color: mapCourseLineCasing, offset: Offset(0, 1)),
  Shadow(color: mapCourseLineCasing, offset: Offset(0, -1)),
  Shadow(color: mapCourseLineCasing, offset: Offset(1, 1)),
  Shadow(color: mapCourseLineCasing, offset: Offset(-1, -1)),
  Shadow(color: mapCourseLineCasing, offset: Offset(1, -1)),
  Shadow(color: mapCourseLineCasing, offset: Offset(-1, 1)),
];

/// A direction chevron: a white arrowhead with a dark edge, turned by
/// [angle] (radians, screen space) from pointing east.
class CourseChevronGlyph extends StatelessWidget {
  final double angle;
  const CourseChevronGlyph(this.angle, {super.key});

  @override
  Widget build(BuildContext context) => Transform.rotate(
        angle: angle,
        child: const Icon(
          Icons.play_arrow,
          size: 16,
          color: Colors.white,
          shadows: courseGlyphOutline,
        ),
      );
}

/// A distance mark: a small white pill with a dark edge reading "1 km".
class CourseDistancePill extends StatelessWidget {
  final String label;
  const CourseDistancePill({super.key, required this.label});

  static const EdgeInsets _padding = EdgeInsets.fromLTRB(5, 1, 5, 1);

  static TextStyle? _style(BuildContext context) =>
      Theme.of(context).textTheme.labelSmall?.copyWith(
            height: 1.3,
            fontWeight: FontWeight.w700,
            color: mapCourseLineCasing,
          );

  /// The size the pill reading [label] takes at the reader's text size.
  static CoursePillSize sizeOf(BuildContext context, String label) {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: DefaultTextStyle.of(context).style.merge(_style(context)),
      ),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final size = _padding.inflateSize(painter.size);
    painter.dispose();
    return (width: size.width.ceilToDouble(), height: size.height.ceilToDouble());
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: DecoratedBox(
          decoration: const ShapeDecoration(
            color: Colors.white,
            shape: StadiumBorder(
              side: BorderSide(color: mapCourseLineCasing, width: 1),
            ),
          ),
          child: Padding(
            padding: _padding,
            child: Text(
              label,
              maxLines: 1,
              style: _style(context),
            ),
          ),
        ),
      );
}

/// A checkpoint with no room for its number: a 5 dp white dot on the line
/// with the casing's dark edge.
class CourseCheckpointDot extends StatelessWidget {
  const CourseCheckpointDot({super.key});

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          border: Border.all(color: mapCourseLineCasing, width: 1.5),
        ),
      );
}

/// A checkpoint's numbered tag: a dot widened to a stadium when two
/// checkpoints share it; not a status pill.
class CourseCheckpointTag extends StatelessWidget {
  /// The numbers it stands for: one, or several checkpoints close enough to
  /// share a marker (`checkpointMarks`).
  final String number;
  final Color fill;
  final Color ink;

  const CourseCheckpointTag({
    super.key,
    required this.number,
    required this.fill,
    required this.ink,
  });

  static TextStyle? _style(BuildContext context) => Theme.of(context)
      .textTheme
      .labelSmall
      ?.copyWith(fontWeight: FontWeight.w700);

  /// The size of the tag reading [number] at ordinary text.
  static CoursePillSize baseSizeOf(String number) =>
      (width: 14.0 + 8 * number.length, height: 22);

  /// The size it takes at the reader's text size, never under [baseSizeOf].
  static CoursePillSize sizeOf(BuildContext context, String number) {
    final painter = TextPainter(
      text: TextSpan(
        text: number,
        style: DefaultTextStyle.of(context).style.merge(_style(context)),
      ),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final base = baseSizeOf(number);
    final height = math.max(base.height, painter.height.ceilToDouble() + 6);
    final width = math.max(
        math.max(base.width, height), painter.width.ceilToDouble() + 10);
    painter.dispose();
    return (width: width, height: height);
  }

  @override
  Widget build(BuildContext context) {
    final style = _style(context)?.copyWith(color: ink);
    return DecoratedBox(
      decoration: ShapeDecoration(color: fill, shape: const StadiumBorder()),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(number, style: style),
        ),
      ),
    );
  }
}

/// A course's start or finish: a filled disc with a [ring] and an icon.
class CourseEndMarker extends StatelessWidget {
  final IconData icon;
  final Color fill;
  final Color ink;
  final Color ring;

  const CourseEndMarker({
    super.key,
    required this.icon,
    required this.fill,
    required this.ink,
    required this.ring,
  });

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          shape: BoxShape.circle,
          border: Border.all(color: ring, width: 2),
        ),
        child: Center(child: Icon(icon, size: 14, color: ink)),
      );
}
