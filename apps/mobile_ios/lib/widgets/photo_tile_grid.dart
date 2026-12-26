import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// The grid of the run, route and club photo galleries: a square photo with
/// its caption under it, in tiles as tall as the tallest caption needs.
///
/// A fixed ratio left 27 dp under the photo, so a caption of two lines, or of
/// one at 2x text, ran past its tile (decisions § 3379).
class PhotoTileGridDelegate extends SliverGridDelegate {
  PhotoTileGridDelegate(BuildContext context, Iterable<String?> captions)
      : captions = [
          for (final c in captions)
            if (c != null && c.isNotEmpty) c,
        ],
        _style = DefaultTextStyle.of(context).style.merge(captionStyle(context)),
        _scaler = MediaQuery.textScalerOf(context),
        _direction = Directionality.of(context);

  final List<String> captions;
  final TextStyle _style;
  final TextScaler _scaler;
  final TextDirection _direction;

  static const _maxTileWidth = 180.0;
  static const _gap = 8.0;

  /// Between a photo and its caption.
  static const double captionGap = 4;
  static const int captionLines = 3;

  static TextStyle? captionStyle(BuildContext context) {
    final theme = Theme.of(context);
    return theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
  }

  double _captionHeight(double width) {
    var tallest = 0.0;
    for (final caption in captions) {
      final painter = TextPainter(
        text: TextSpan(text: caption, style: _style),
        textDirection: _direction,
        textScaler: _scaler,
        maxLines: captionLines,
        ellipsis: '\u2026',
      )..layout(maxWidth: width);
      tallest = math.max(tallest, painter.height);
      painter.dispose();
    }
    return tallest == 0 ? 0 : (captionGap + tallest).ceilToDouble();
  }

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final extent = constraints.crossAxisExtent;
    final count = math.max(1, (extent / (_maxTileWidth + _gap)).ceil());
    final width = math.max(0.0, extent - _gap * (count - 1)) / count;
    final height = width + _captionHeight(width);
    return SliverGridRegularTileLayout(
      crossAxisCount: count,
      mainAxisStride: height + _gap,
      crossAxisStride: width + _gap,
      childMainAxisExtent: height,
      childCrossAxisExtent: width,
      reverseCrossAxis: axisDirectionIsReversed(constraints.crossAxisDirection),
    );
  }

  @override
  bool shouldRelayout(PhotoTileGridDelegate old) =>
      !listEquals(captions, old.captions) ||
      _style != old._style ||
      _scaler != old._scaler ||
      _direction != old._direction;
}
