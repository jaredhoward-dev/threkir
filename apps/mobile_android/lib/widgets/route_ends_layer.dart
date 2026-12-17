import 'package:core_models/core_models.dart' show Waypoint;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:ui_kit/ui_kit.dart' show AppSemanticColors;

import '../course_gates.dart' show GatePoint, startFinishShareSpot;
import '../l10n/gen/app_localizations.dart';
import 'course_line.dart' show CourseEndMarker;
import 'live_run_map.dart' show mapOverlayOutline;

/// A followed route's start and finish as the runner meets them, in the
/// course maps' own markers: two discs, or one where the route ends where it
/// starts. L3: a failure costs this layer and nothing under it.
class RouteEndsLayer extends StatelessWidget {
  const RouteEndsLayer({
    super.key,
    required this.route,
    required this.darkBasemap,
    this.reversed = false,
  });

  final List<Waypoint> route;
  final bool darkBasemap;

  /// The runner is covering the line from its last point to its first, so the
  /// finish is where the line was drawn from.
  final bool reversed;

  @override
  Widget build(BuildContext context) {
    try {
      final ends = [
        for (final w in route)
          if (w.lat.isFinite && w.lng.isFinite) w,
      ];
      if (ends.length < 2) return const SizedBox.shrink();
      final l10n = AppLocalizations.of(context);
      final palette =
          darkBasemap ? AppSemanticColors.dark : AppSemanticColors.light;
      final ring = mapOverlayOutline(darkBasemap: darkBasemap);
      final shared = startFinishShareSpot(
        line: [for (final w in ends) GatePoint(w.lat, w.lng)],
      );
      final start = reversed ? ends.last : ends.first;
      final finish = reversed ? ends.first : ends.last;
      Marker end(String key, Waypoint at, String label, IconData icon,
              Color fill, Color ink) =>
          Marker(
            point: LatLng(at.lat, at.lng),
            width: 24,
            height: 24,
            child: Semantics(
              key: ValueKey('route-end-$key'),
              excludeSemantics: true,
              label: label,
              child: CourseEndMarker(
                  icon: icon, fill: fill, ink: ink, ring: ring),
            ),
          );
      return MarkerLayer(
        rotate: true,
        markers: [
          if (shared)
            end('both', start, l10n.parksLegendStartFinish,
                Icons.flag_outlined, palette.success, palette.onSuccess)
          else ...[
            end('finish', finish, l10n.parksLegendFinish, Icons.flag_outlined,
                palette.danger, palette.onDanger),
            end('start', start, l10n.parksLegendStart, Icons.play_arrow,
                palette.success, palette.onSuccess),
          ],
        ],
      );
    } catch (e) {
      debugPrint('live run map: route ends failed: $e');
      return const SizedBox.shrink();
    }
  }
}
