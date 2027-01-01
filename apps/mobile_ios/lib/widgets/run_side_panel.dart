import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Under this height the recording screen cannot stack its stats panel, one
/// row of map controls, the map credit and the top band over each other.
const double _shortScreen = 480;

/// The narrowest the stats panel is laid out for, at 2x text.
const double _minPanel = 320;

/// The least of the map worth keeping beside it: a row of its controls.
const double _minMap = 240;

/// How wide the recording screen's stats panel is when it stands at the end
/// of the map rather than along its foot, or 0 where it belongs at the foot.
/// A phone on its side is too short for the panel under the map: it left the
/// top band (the next turn, "to go", every warning) no height at all. A map
/// page's sheet stands beside its map on the same screens
/// ([mapSheetSideWidth]).
double runSidePanelWidth(BoxConstraints screen) {
  final width = screen.maxWidth, height = screen.maxHeight;
  if (!width.isFinite || height >= _shortScreen || width <= height) return 0;
  if (width < _minPanel + _minMap) return 0;
  return math.max(_minPanel, math.min(420, width * 0.42));
}

/// Whether the whole screen is one of those: too short to stack a bar over
/// another above the page (a phone on its side).
bool isShortScreen(BuildContext context) =>
    runSidePanelWidth(BoxConstraints.tight(MediaQuery.sizeOf(context))) > 0;

/// How wide a map page's sheet is when it stands at the start of the map
/// rather than over its foot, or 0 where it belongs at the foot: half the map,
/// on the screens where the recording page stands its stats beside the map.
/// Every map page with a sheet takes this one rule (`MapFirstSheet.sideWidth`).
double mapSheetSideWidth(BoxConstraints map) =>
    runSidePanelWidth(map) > 0 ? map.maxWidth / 2 : 0;
