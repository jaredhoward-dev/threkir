import 'package:core_models/core_models.dart' show Waypoint;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show MapFirstPage;

import '../gate_crossing.dart' show Gate;
import '../l10n/gen/app_localizations.dart';
import '../widgets/live_run_map.dart';

/// What the idle Run page's glance is showing: the runner's place, whether
/// it is a current fix and a weak one, and the course start it holds in view.
typedef RunGlanceView = ({
  double lat,
  double lng,
  bool current,
  bool weak,
  ({double lat, double lng})? keepInView,
});

/// The idle Run page's glance on a map the runner can pan and zoom (issue
/// #1558), opened by the glance's Look around chip or a tap on it: the same
/// place, planned route and course boxes, with the shared control stack
/// (Re-centre and the zoom pair) and the map held north-up. The Run page
/// keeps reading fixes underneath and this map follows them through [view].
/// Back returns to the Run page with nothing changed.
class RunGlanceMapScreen extends StatelessWidget {
  const RunGlanceMapScreen({
    super.key,
    required this.view,
    this.plannedRoute,
    this.offlinePackRouteId,
    this.courseBoxes,
    this.courseWalkIn,
  });

  final ValueListenable<RunGlanceView?> view;
  final List<Waypoint>? plannedRoute;
  final String? offlinePackRouteId;
  final ({Gate start, Gate finish})? courseBoxes;
  final List<({double lat, double lng})>? courseWalkIn;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return MapFirstPage(
      appBar: AppBar(title: Text(l10n.exploreYourPlace)),
      map: ValueListenableBuilder<RunGlanceView?>(
        valueListenable: view,
        builder: (context, v, _) {
          if (v == null) return const SizedBox.expand();
          final keep = v.keepInView;
          return LiveRunMap(
            key: const ValueKey('run-glance-full-map'),
            track: const [],
            currentPosition: Waypoint(lat: v.lat, lng: v.lng),
            plannedRoute: plannedRoute,
            offlinePackRouteId: offlinePackRouteId,
            courseBoxes: courseBoxes,
            courseWalkIn: courseWalkIn,
            keepInView:
                keep == null ? null : Waypoint(lat: keep.lat, lng: keep.lng),
            controlStack: true,
            coarsePosition: !v.current,
            weakPosition: v.weak,
          );
        },
      ),
    );
  }
}
