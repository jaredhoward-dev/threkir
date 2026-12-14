import 'package:flutter/material.dart';

import '../map_browse.dart' show MapLayerId;
import 'live_run_map.dart' show mapClimbLine, mapPinnedLine;

/// A browse map's pin: a dot in its layer's colour with a surface ring,
/// holding a glyph, a done tick or a cluster's count. Explore's pins and the
/// Look around map's course starts are this one widget, so a course reads the
/// same on both.
class MapPinDot extends StatelessWidget {
  const MapPinDot({
    super.key,
    required this.size,
    required this.color,
    this.child,
  });

  final double size;
  final Color color;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(
          color: Theme.of(context).colorScheme.surface,
          width: 2,
        ),
      ),
      child: child,
    ),
  );
}

/// A list row's small dot in its layer's colour, the key to the map's pins.
class MapLayerDot extends StatelessWidget {
  const MapLayerDot({super.key, required this.colour, this.glyph, this.ink});

  final Color colour;
  final IconData? glyph;
  final Color? ink;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 24,
    height: 24,
    child: Center(
      child: Container(
        width: glyph == null ? 14 : 22,
        height: glyph == null ? 14 : 22,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: colour, shape: BoxShape.circle),
        child: glyph == null ? null : Icon(glyph, size: 14, color: ink),
      ),
    ),
  );
}

/// Each Explore layer's pin colour.
Color mapLayerColour(ColorScheme scheme, MapLayerId id, {required bool dark}) =>
    switch (id) {
      MapLayerId.routes => scheme.primary,
      MapLayerId.parks => scheme.tertiary,
      MapLayerId.races => mapPinnedLine(darkBasemap: dark),
      MapLayerId.events => mapClimbLine(darkBasemap: dark),
      _ => scheme.secondary,
    };
