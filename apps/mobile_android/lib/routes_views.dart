import 'package:flutter/widgets.dart';
import 'package:ui_kit/ui_kit.dart' show FilterBar;

/// The Routes tab's views: Mine (the runner's own and saved routes), Explore
/// routes (public routes on a map) or Explore segments (the segment catalogue
/// as a list). One row of chips names and switches all three (decisions
/// § 3162).
///
/// The segment catalogue was a Fitness tab of its own until issue #1374
/// (owner decision 1) folded it into Routes, so one value names the view, and
/// a link can open it through the shell's channel
/// (`fitness_surface_requests.dart`).
enum RoutesShow {
  mine,
  routes,
  segments;

  bool get isExplore => this != RoutesShow.mine;
}

/// What the Routes tab hands each Explore body: the chips that switch its
/// views, and whether the body is the view showing (only then does its menu
/// go to the hub's ⋮). Null when the body is mounted on its own.
@immutable
class RoutesExploreChrome {
  const RoutesExploreChrome({required this.views, required this.showing});

  /// Builds the chip row; `last` is whether no other control row follows it.
  final FilterBar Function({required bool last}) views;

  final bool showing;
}
