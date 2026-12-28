import 'dart:math' as math;

import 'package:flutter/material.dart';

/// An icon with an unread or waiting count on its corner, for an icon button.
///
/// Material's `Badge` keeps its centre where it is as the text size grows, so
/// at twice the text size it is twice as tall over the icon it counts for.
/// Here the count takes at most 1.3x of the text size and what it grows by
/// goes away from the icon: it covers no more of it than at 1.0x, where it
/// stands exactly where Material puts it (decisions § 3513).
///
/// The button's name says the exact count; the badge stops at [maxCount].
class CountedIcon extends StatelessWidget {
  const CountedIcon({
    super.key,
    required this.icon,
    required this.count,
    this.maxCount = 99,
    this.urgent = false,
    this.pinned = false,
  });

  final IconData icon;

  /// Zero draws the icon alone.
  final int count;
  final int maxCount;

  /// Draws the count in the error colour: it needs a decision, not patience.
  final bool urgent;

  /// Fills the button's 48 dp seat and holds the count inside its end edge,
  /// growing toward the start. For the last button of a row, where Material's
  /// place is past the edge of the screen from two digits up. There is no room
  /// above it, so the icon moves down by what the text size adds.
  final bool pinned;

  static const double _maxScale = 1.3;

  @override
  Widget build(BuildContext context) {
    final badge = MediaQuery.withClampedTextScaling(
      maxScaleFactor: _maxScale,
      child: Badge.count(
        count: count,
        maxCount: maxCount,
        isLabelVisible: count > 0,
        backgroundColor: urgent ? Theme.of(context).colorScheme.error : null,
      ),
    );
    if (!pinned) {
      final size = IconTheme.of(context).size ?? 24;
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(icon),
          PositionedDirectional(
            start: size - 12,
            bottom: size - 12,
            child: badge,
          ),
        ],
      );
    }
    final style = Theme.of(context).textTheme.labelSmall;
    final scaler =
        MediaQuery.textScalerOf(context).clamp(maxScaleFactor: _maxScale);
    final line =
        scaler.scale(style?.fontSize ?? 11) * (style?.height ?? 16 / 11);
    final grown = math.max(0.0, line - 16);
    return SizedBox.square(
      dimension: kMinInteractiveDimension,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            top: 2 * grown,
            child: Center(child: Icon(icon)),
          ),
          PositionedDirectional(top: 0, end: 2, child: badge),
        ],
      ),
    );
  }
}
