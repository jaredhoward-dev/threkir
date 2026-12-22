import 'package:core_models/core_models.dart';

import 'l10n/gen/app_localizations.dart';
import 'preferences.dart' show UnitFormat;

/// What the Run page's top chip says about a followed route, read off the
/// route model's one answer so the chip, the banner and the voice cannot tell
/// the runner different things (issue #1636 § 2 and § 8).
/// [name] is the park course the figure belongs to, when it is a course's.
typedef RouteChipText = ({String label, String? hint, String? name});

/// Null when there is nothing true to say: no route, or the route is complete
/// and "to go" has retired.
RouteChipText? routeChipText(
  AppLocalizations l10n,
  RouteProgress? progress,
  DistanceUnit unit,
) {
  if (progress == null) return null;
  String short(double m) => UnitFormat.shortDistance(m, unit);
  String long(double m) => UnitFormat.distance(m, unit);
  switch (progress.state) {
    case RouteState.complete:
      return null;
    case RouteState.approaching:
      return (label: l10n.runRouteToRoute(short(progress.offRouteM)), hint: null, name: null);
    case RouteState.offRoute:
      final left = progress.back?.remainingM ?? progress.remainingM;
      return (
        label: l10n.runRouteToRoute(short(progress.offRouteM)),
        hint: left == null ? null : l10n.runRouteThenRemaining(long(left)),
        name: null,
      );
    case RouteState.following:
      final left = progress.remainingM;
      if (left == null) return null;
      final lap = progress.lap;
      final approx = progress.basis == ProgressBasis.estimated;
      final String label;
      if (lap > 1) {
        label = approx
            ? l10n.runRouteLapRemainingApprox(lap, long(left))
            : l10n.runRouteLapRemaining(lap, long(left));
      } else {
        label = approx
            ? l10n.runRouteRemainingApprox(long(left))
            : l10n.runRouteRemaining(long(left));
      }
      return (
        label: label,
        hint: progress.basis == ProgressBasis.held ? l10n.runRouteOnHold : null,
        name: null,
      );
  }
}
