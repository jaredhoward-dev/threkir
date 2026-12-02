import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';

import 'track_preview.dart' show projectTrack;

/// Every course line of a park in one static thumbnail, projected into one
/// shared frame so the courses sit where they do relative to each other.
/// Mirrors web `ParkCourseLinesThumb.svelte`: no tiles, so it costs no tile
/// request and owes no basemap credit, and a card can build dozens of them
/// at once (a live map per card is what got the app killed on the Courses
/// view, decisions § 2696). Decoration beside a card that names the park in
/// text, so it is hidden from assistive tech. With no line of two points it
/// shows the park glyph, as web does.
class ParkCourseLinesThumb extends StatelessWidget {
  final List<List<Waypoint>> lines;
  final double aspect;

  const ParkCourseLinesThumb({super.key, required this.lines, this.aspect = 2});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final drawn = [
      for (final l in lines)
        if (l.length >= 2) l,
    ];
    return ExcludeSemantics(
      child: AspectRatio(
        aspectRatio: aspect,
        child: ColoredBox(
          color: scheme.surfaceContainerHighest,
          child: drawn.isEmpty
              ? Center(
                  child: Icon(
                    Icons.park_outlined,
                    size: 40,
                    color: scheme.outline,
                  ),
                )
              : CustomPaint(
                  key: const ValueKey('park-course-lines-thumb'),
                  painter: ParkCourseLinesPainter(
                    lines: drawn,
                    casing: scheme.surface,
                    line: scheme.primary.withValues(alpha: 0.85),
                  ),
                  size: Size.infinite,
                ),
        ),
      ),
    );
  }
}

/// Paints [lines] the way web's thumbnail SVG does: a viewBox whose short
/// axis is 100 units, a 6-unit inset, a 4.5-unit casing under a 2.2-unit
/// line, every line through one [projectTrack] call so they share a frame.
@visibleForTesting
class ParkCourseLinesPainter extends CustomPainter {
  static const double _pad = 6;
  static const double _viewBoxShort = 100;

  final List<List<Waypoint>> lines;
  final Color casing;
  final Color line;

  ParkCourseLinesPainter({
    required this.lines,
    required this.casing,
    required this.line,
  });

  static (double, double) _viewBox(Size size) {
    final aspect = size.width / size.height;
    return (
      aspect >= 1 ? _viewBoxShort * aspect : _viewBoxShort,
      aspect < 1 ? _viewBoxShort / aspect : _viewBoxShort,
    );
  }

  /// Each line's points in canvas pixels, in the order given.
  List<List<Offset>> project(Size size) {
    if (lines.isEmpty || size.width <= 0 || size.height <= 0) return const [];
    final (vbW, vbH) = _viewBox(size);
    final pxPerVb = size.width / vbW;
    final projected =
        projectTrack([for (final l in lines) ...l], vbW, vbH, pad: _pad);
    if (projected.isEmpty) return const [];
    final out = <List<Offset>>[];
    var at = 0;
    for (final l in lines) {
      out.add([
        for (final o in projected.sublist(at, at + l.length))
          Offset(o.dx * pxPerVb, o.dy * pxPerVb),
      ]);
      at += l.length;
    }
    return out;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final projected = project(size);
    if (projected.isEmpty) return;
    final pxPerVb = size.width / _viewBox(size).$1;
    final paths = [for (final pts in projected) Path()..addPolygon(pts, false)];
    final under = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.5 * pxPerVb
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = casing;
    final over = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2 * pxPerVb
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = line;
    for (final p in paths) {
      canvas.drawPath(p, under);
    }
    for (final p in paths) {
      canvas.drawPath(p, over);
    }
  }

  @override
  bool shouldRepaint(covariant ParkCourseLinesPainter old) =>
      old.lines != lines || old.casing != casing || old.line != line;
}
