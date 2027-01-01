import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:ui_kit/ui_kit.dart' show AppRadius;

import 'live_run_map.dart' show basemapVoidColour, mapOverlayOutline;

/// Names the dashed walk to a course's start on a map with no key: a pill
/// beside the line, in screen space, so it stays upright when the map turns.
///
/// It takes a place inside [clear] where it is whole and covers none of
/// [avoid], the one crossing the walk and the course least, and keeps it
/// until the camera makes it a bad one. With no such place it is not drawn.
/// Nothing on the map takes a tap through it, and it takes none.
class CourseWalkTag extends StatefulWidget {
  const CourseWalkTag({
    super.key,
    required this.walk,
    required this.course,
    required this.label,
    required this.darkBasemap,
    required this.clear,
    required this.avoid,
  });

  final List<LatLng> walk;
  final List<LatLng> course;
  final String label;
  final bool darkBasemap;

  /// How much of each edge of the map the host covers.
  final EdgeInsets Function(MapCamera camera) clear;

  /// The boxes of the marks already on the map, for the camera showing.
  final List<Rect> Function(MapCamera camera) avoid;

  @override
  State<CourseWalkTag> createState() => _CourseWalkTagState();
}

/// A walk drawn shorter than this has no room to be named.
const double _minWalkPx = 24;
const double _gapPx = 8;
const double _maxWidthFraction = 0.6;
const EdgeInsets _padding = EdgeInsets.fromLTRB(6, 2, 8, 2);
const double _iconSize = 14;
const double _iconGap = 4;
const double _border = 1.5;

/// The sides of its point the tag may stand on, as the point's place in it.
const List<Alignment> _sides = [
  Alignment.centerLeft,
  Alignment.centerRight,
  Alignment.topCenter,
  Alignment.bottomCenter,
  Alignment.topLeft,
  Alignment.topRight,
  Alignment.bottomLeft,
  Alignment.bottomRight,
];

/// How far apart along the visible walk the places tried for the tag are.
const double _stepPx = 24;

typedef _Seat = ({double fraction, Alignment side});

class _CourseWalkTagState extends State<CourseWalkTag> {
  _Seat? _seat;
  double? _seatZoom;

  TextStyle? _style(BuildContext context) =>
      Theme.of(context).textTheme.labelSmall?.copyWith(
            height: 1.3,
            fontWeight: FontWeight.w700,
            color: mapOverlayOutline(darkBasemap: widget.darkBasemap),
          );

  Size _sizeOf(BuildContext context, double maxWidth) {
    final beside = _padding.horizontal + _iconSize + _iconGap + 2 * _border;
    final painter = TextPainter(
      text: TextSpan(
        text: widget.label,
        style: DefaultTextStyle.of(context).style.merge(_style(context)),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: math.max(1, maxWidth - beside));
    final size = Size(
      painter.width.ceilToDouble() + beside,
      math.max(painter.height, _iconSize).ceilToDouble() +
          _padding.vertical +
          2 * _border,
    );
    painter.dispose();
    return size;
  }

  static Rect _rectAt(Offset p, Alignment side, Size size) {
    final centre = p -
        Offset(
          side.x * (size.width / 2 + _gapPx),
          side.y * (size.height / 2 + _gapPx),
        );
    return Rect.fromCenter(
        center: centre, width: size.width, height: size.height);
  }

  static Offset _along(List<Offset> line, double fraction) {
    var total = 0.0;
    for (var i = 1; i < line.length; i++) {
      total += (line[i] - line[i - 1]).distance;
    }
    var left = total * fraction;
    for (var i = 1; i < line.length; i++) {
      final step = (line[i] - line[i - 1]).distance;
      if (step > 0 && left <= step) {
        return Offset.lerp(line[i - 1], line[i], left / step)!;
      }
      left -= step;
    }
    return line.last;
  }

  /// Places along the part of [line] inside [view], as fractions of the whole
  /// line, the middle of that part first.
  static List<double> _fractionsIn(List<Offset> line, Rect view) {
    final at = <double>[];
    var before = 0.0;
    for (var i = 1; i < line.length; i++) {
      final a = line[i - 1], b = line[i];
      final length = (b - a).distance;
      if (length > 0 && Rect.fromPoints(a, b).inflate(1).overlaps(view)) {
        final steps = math.min(2000, (length / _stepPx).ceil());
        for (var k = 0; k < steps; k++) {
          final t = (k + 0.5) / steps;
          if (view.contains(Offset.lerp(a, b, t)!)) at.add(before + length * t);
        }
      }
      before += length;
    }
    final middle = (at.length - 1) / 2;
    final order = [for (var i = 0; i < at.length; i++) i]
      ..sort((a, b) => (a - middle).abs().compareTo((b - middle).abs()));
    return [for (final i in order) at[i] / before];
  }

  /// The stretches of [line] that come inside [view].
  static List<(Offset, Offset)> _seen(List<Offset> line, Rect view) => [
        for (var i = 1; i < line.length; i++)
          if (Rect.fromPoints(line[i - 1], line[i]).inflate(1).overlaps(view))
            (line[i - 1], line[i]),
      ];

  /// How much of [line] runs under [rect], in pixels, read every 6 px or so.
  static double _under(List<(Offset, Offset)> line, Rect rect) {
    var px = 0.0;
    for (final (a, b) in line) {
      if (!Rect.fromPoints(a, b).inflate(1).overlaps(rect)) continue;
      final length = (b - a).distance;
      final steps = math.min(2000, math.max(1, (length / 6).ceil()));
      for (var k = 0; k < steps; k++) {
        if (rect.contains(Offset.lerp(a, b, (k + 0.5) / steps)!)) {
          px += length / steps;
        }
      }
    }
    return px;
  }

  List<LatLng>? _boundsOf;
  LatLngBounds? _bounds;

  /// Whether the box round the walk comes inside [view]: four corners to
  /// place, however long the walk is.
  bool _near(MapCamera camera, Rect view) {
    if (!identical(widget.walk, _boundsOf)) {
      _bounds = LatLngBounds.fromPoints(widget.walk);
      _boundsOf = widget.walk;
    }
    final bounds = _bounds!;
    final corners = [
      for (final p in [
        bounds.northWest,
        bounds.northEast,
        bounds.southEast,
        bounds.southWest,
      ])
        camera.latLngToScreenOffset(p),
    ];
    return Rect.fromPoints(corners[0], corners[2])
        .expandToInclude(Rect.fromPoints(corners[1], corners[3]))
        .inflate(1)
        .overlaps(view);
  }

  Rect? _place(BuildContext context, MapCamera camera) {
    final view =
        widget.clear(camera).deflateRect(Offset.zero & camera.nonRotatedSize);
    if (!_near(camera, view)) return null;
    final walk = [for (final p in widget.walk) camera.latLngToScreenOffset(p)];
    var bounds = Rect.fromPoints(walk.first, walk.first);
    for (final p in walk) {
      bounds = bounds.expandToInclude(Rect.fromPoints(p, p));
    }
    if (bounds.longestSide < _minWalkPx) return null;
    final seen = _seen(walk, view);
    if (seen.isEmpty) return null;
    final size =
        _sizeOf(context, camera.nonRotatedSize.width * _maxWidthFraction);
    final avoid = widget.avoid(camera);
    Rect? whole(_Seat seat) {
      final rect = _rectAt(_along(walk, seat.fraction), seat.side, size);
      final fits = rect.left >= view.left &&
          rect.right <= view.right &&
          rect.top >= view.top &&
          rect.bottom <= view.bottom;
      return fits && !avoid.any(rect.overlaps) ? rect : null;
    }

    final held = _seat;
    final heldZoom = _seatZoom;
    if (held != null &&
        heldZoom != null &&
        (camera.zoom - heldZoom).abs() < 0.5) {
      final rect = whole(held);
      if (rect != null) return rect;
    }
    final lines = [
      ...seen,
      ..._seen([
        for (final p in widget.course) camera.latLngToScreenOffset(p),
      ], view),
    ];
    Rect? best;
    _Seat? seat;
    var bestPx = double.infinity;
    for (final fraction in _fractionsIn(walk, view)) {
      for (final side in _sides) {
        final rect = whole((fraction: fraction, side: side));
        if (rect == null) continue;
        final px = _under(lines, rect);
        if (px < bestPx) {
          bestPx = px;
          best = rect;
          seat = (fraction: fraction, side: side);
        }
      }
      if (bestPx == 0) break;
    }
    _seat = seat;
    _seatZoom = camera.zoom;
    return best;
  }

  @override
  Widget build(BuildContext context) {
    try {
      final camera = MapCamera.of(context);
      final rect = _place(context, camera);
      if (rect == null) return const SizedBox.shrink();
      return IgnorePointer(
        child: Stack(
          children: [
            Positioned.fromRect(rect: rect, child: _pill(context)),
          ],
        ),
      );
    } catch (e) {
      debugPrint('course walk tag failed: $e');
      return const SizedBox.shrink();
    }
  }

  Widget _pill(BuildContext context) {
    final ink = mapOverlayOutline(darkBasemap: widget.darkBasemap);
    return ExcludeSemantics(
      child: DecoratedBox(
        key: const ValueKey('course-walk-tag'),
        decoration: BoxDecoration(
          color: basemapVoidColour(darkBasemap: widget.darkBasemap),
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: ink, width: _border),
        ),
        child: Padding(
          padding: _padding + const EdgeInsets.all(_border),
          child: Row(
            children: [
              Icon(Icons.directions_walk, size: _iconSize, color: ink),
              const SizedBox(width: _iconGap),
              Expanded(
                child: Text(
                  widget.label,
                              style: _style(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
