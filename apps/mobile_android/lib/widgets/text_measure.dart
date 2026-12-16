import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The width of the widest of [labels] on one line in [style], at the reader's
/// text size: what decides how many columns a row of named cells can have.
double widestLabel(
    BuildContext context, Iterable<String> labels, TextStyle? style) {
  var widest = 0.0;
  for (final label in labels) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    widest = math.max(widest, painter.width);
    painter.dispose();
  }
  return widest;
}
