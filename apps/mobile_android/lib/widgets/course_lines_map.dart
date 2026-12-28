import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:ui_kit/ui_kit.dart' show AppSemanticColors, wrappingActionChip;

import '../course_gates.dart' show CourseGate, gateArrowTip, gateLineEnds, offsetPoint, GatePoint;
import '../l10n/gen/app_localizations.dart';
import '../screen_names.dart';
import '../screens/course_lines_map_screen.dart';
import 'live_run_map.dart'
    show basemapTileLayer, basemapVoidColour, currentBasemapIsDark, currentTileUrl;
import 'map_attribution.dart';

/// The semantic palette that reads against the basemap under the lines: the
/// dark set's lighter success / danger on a dark basemap, the light set's
/// deeper ones on a light basemap. Keyed on the basemap, not the app theme,
/// because the lines are drawn over tiles (as web's `mapStartColour` /
/// `mapFinishColour` are), and the extension's pairs are the measured ones.
AppSemanticColors _gatePalette(bool darkBasemap) =>
    darkBasemap ? AppSemanticColors.dark : AppSemanticColors.light;

/// The start line's colour: the palette's success green.
Color mapStartColour({required bool darkBasemap}) =>
    _gatePalette(darkBasemap).success;

/// The finish line's colour: the palette's danger red.
Color mapFinishColour({required bool darkBasemap}) =>
    _gatePalette(darkBasemap).danger;

LatLng _ll(GatePoint p) => LatLng(p.lat, p.lng);

/// The start line (green) and the finish line with its direction arrow, one
/// keyed layer per line so a test can find each. Empty for a course with no
/// lines. Shared by [CourseLinesMap] and the race screen's live map.
List<Widget> courseGateLayers({
  required CourseGate? start,
  required CourseGate? finish,
  required bool darkBasemap,
}) {
  List<Polyline> lineOf(CourseGate g, Color color) {
    final (left, right) = gateLineEnds(g);
    final centre = GatePoint(g.lat, g.lng);
    final tip = gateArrowTip(g);
    final barb = (g.halfWidthM * 0.4).clamp(4.0, 12.0);
    final arrow = [
      _ll(centre),
      _ll(tip),
    ];
    final head = [
      _ll(offsetPoint(tip, g.bearingDeg + 150, barb)),
      _ll(tip),
      _ll(offsetPoint(tip, g.bearingDeg - 150, barb)),
    ];
    Polyline stroke(List<LatLng> pts, double w, Color c) => Polyline(
          points: pts,
          strokeWidth: w,
          color: c,
          strokeCap: StrokeCap.round,
          strokeJoin: StrokeJoin.round,
        );
    const casing = Color(0x8C0B0A14);
    return [
      stroke([_ll(left), _ll(right)], 9, casing),
      stroke(arrow, 7, casing),
      stroke(head, 7, casing),
      stroke([_ll(left), _ll(right)], 5, color),
      stroke(arrow, 3, color),
      stroke(head, 3, color),
    ];
  }

  return [
    if (start != null)
      PolylineLayer(
        key: const ValueKey('course-gate-start'),
        polylines: lineOf(start, mapStartColour(darkBasemap: darkBasemap)),
      ),
    if (finish != null)
      PolylineLayer(
        key: const ValueKey('course-gate-finish'),
        polylines: lineOf(finish, mapFinishColour(darkBasemap: darkBasemap)),
      ),
  ];
}

/// What a lines map says it is, by which lines the course has.
String courseLinesMapLabel(
        AppLocalizations l10n, CourseGate? start, CourseGate? finish) =>
    start != null && finish != null
        ? l10n.eventCourseLinesMapBoth
        : start != null
            ? l10n.eventCourseLinesMapStart
            : l10n.eventCourseLinesMapFinish;

/// The view that holds every line and the finish arrow, for the event page's
/// map and the full-screen one alike.
CameraFit courseLinesFit(CourseGate? start, CourseGate? finish) =>
    CameraFit.coordinates(
      coordinates: [
        for (final g in [?start, ?finish]) ...[
          _ll(gateLineEnds(g).$1),
          _ll(gateLineEnds(g).$2),
          _ll(gateArrowTip(g)),
        ],
      ],
      padding: const EdgeInsets.all(28),
      maxZoom: 18,
    );

/// A compact map of one course's start and finish lines. The page scrolls
/// past it under one finger, so it takes no pan or pinch; its Look around
/// chip, or a tap anywhere on it, opens the same lines on a full-screen map
/// that does ([CourseLinesMapScreen]). It draws the lines only, never the
/// route: a racer reads the course row, not a route they may not own
/// (decisions § 1845).
class CourseLinesMap extends StatelessWidget {
  const CourseLinesMap({
    super.key,
    required this.title,
    required this.start,
    required this.finish,
    this.height = 160,
  });

  /// The course's name, the full-screen map's title.
  final String title;
  final CourseGate? start;
  final CourseGate? finish;
  final double height;

  void _lookAround(BuildContext context) {
    // Opening the larger map is an extra: a failure leaves the event page as
    // it was.
    try {
      Navigator.of(context).push(MaterialPageRoute<void>(
        settings: ScreenName.courseLinesMap.settings,
        builder: (_) =>
            CourseLinesMapScreen(title: title, start: start, finish: finish),
      ));
    } catch (e) {
      debugPrint('CourseLinesMap look around failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (start == null && finish == null) return const SizedBox.shrink();
    final darkBasemap = currentBasemapIsDark(context);
    final l10n = AppLocalizations.of(context);
    // semantics-children: the map's credit line and its Look around chip
    // keep their own nodes
    return Semantics(
      container: true,
      label: courseLinesMapLabel(l10n, start, finish),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          height: height,
          child: FlutterMap(
            options: MapOptions(
              backgroundColor: basemapVoidColour(darkBasemap: darkBasemap),
              initialCameraFit: courseLinesFit(start, finish),
              interactionOptions:
                  const InteractionOptions(flags: InteractiveFlag.none),
              onTap: (_, __) => _lookAround(context),
            ),
            children: [
              basemapTileLayer(urlTemplate: currentTileUrl(context)),
              ...courseGateLayers(
                  start: start, finish: finish, darkBasemap: darkBasemap),
              Align(
                alignment: AlignmentDirectional.bottomEnd,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: wrappingActionChip(
                    key: const ValueKey('course-lines-look-around'),
                    onPressed: () => _lookAround(context),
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
