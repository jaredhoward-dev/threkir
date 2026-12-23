import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../l10n/gen/app_localizations.dart';
import '../session_outline.dart';

/// The session player's progress: one segment per movement, grouped under its
/// block's name, rests left out. Each status has its own shape or mark as well
/// as its colour, and the whole strip is one node to a screen reader, so it
/// hears a sentence instead of a row of ticks.
class SessionProgressStrip extends StatelessWidget {
  const SessionProgressStrip({super.key, required this.progress});

  final SessionProgress progress;

  static String semanticsLabel(AppLocalizations l10n, SessionProgress p) => [
        p.currentNumber > 0
            ? l10n.sessionRunProgressSemantics(
                p.currentNumber, p.total, p.done, p.skipped)
            : l10n.sessionRunSummarySemantics(p.done, p.skipped, p.notReached),
        if (p.partial > 0) l10n.sessionRunPartialSemantics(p.partial),
      ].join(' ');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nameStyle = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    // At a large text size the names beside each other would all be cut, so
    // only the block the run is in keeps its name, on a line of its own.
    final large = MediaQuery.textScalerOf(context).scale(14) / 14 > 1.3;
    final here = progress.blocks
        .where((b) =>
            b.movements.any((m) => m.status == MovementStatus.current))
        .firstOrNull;
    return Semantics(
      label: semanticsLabel(AppLocalizations.of(context), progress),
      image: true,
      container: true,
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppSpace.sm,
            children: [
              for (final block in progress.blocks)
                Expanded(
                  // A block of one keeps room for its name beside a long one.
                  flex: math.max(
                      block.movements.length, (progress.total / 4).ceil()),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Segments(block.movements),
                      if (!large && block.name != null) ...[
                        const SizedBox(height: AppSpace.xs),
                        Text(
                          block.name!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: nameStyle,
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
          if (large && here?.name != null) ...[
            const SizedBox(height: AppSpace.xs),
            Text(here!.name!, style: nameStyle),
          ],
        ],
      ),
    );
  }
}

/// A block's segments; one with more movements than fit runs onto a second
/// line rather than shrinking them to slivers.
class _Segments extends StatelessWidget {
  const _Segments(this.movements);

  static const _gap = 3.0;
  static const _minWidth = 12.0;

  final List<MovementProgress> movements;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      final fit = math.max(1, ((width + _gap) / (_minWidth + _gap)).floor());
      final perLine = math.min(fit, movements.length);
      final segment = math.max(
          0.0, ((width - _gap * (perLine - 1)) / perLine).floorToDouble());
      return Wrap(
        spacing: _gap,
        runSpacing: _gap,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final m in movements)
            SizedBox(
              width: segment,
              height: 24,
              child: Center(
                child: MovementMark(
                  key: ValueKey('session-segment-${m.id}'),
                  status: m.status,
                  part: m.steps.isEmpty ? 0 : m.completedSteps / m.steps.length,
                  size: Size(
                    segment,
                    switch (m.status) {
                      MovementStatus.current => 24,
                      MovementStatus.upcoming => 14,
                      _ => 18,
                    },
                  ),
                ),
              ),
            ),
        ],
      );
    });
  }
}

/// One movement's status as a mark: filled with a tick when done, filled part
/// of the way up when partly done, dashed with a dash when skipped, thickly
/// outlined when current, a thin outline when still to come.
class MovementMark extends StatelessWidget {
  const MovementMark({
    super.key,
    required this.status,
    required this.size,
    this.part = 0.5,
  });

  final MovementStatus status;
  final Size size;

  /// How much of a [MovementStatus.partial] movement was done, 0 to 1.
  final double part;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final semantic = AppSemanticColors.of(context);
    return CustomPaint(
      size: size,
      painter: _MarkPainter(
        status: status,
        part: part.clamp(0.0, 1.0),
        success: semantic.success,
        onSuccess: semantic.onSuccess,
        current: scheme.primary,
        currentFill: scheme.primary.withValues(alpha: 0.18),
        muted: scheme.onSurfaceVariant,
        mutedFill: scheme.surfaceContainerHighest,
        outline: scheme.outline,
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter({
    required this.status,
    required this.part,
    required this.success,
    required this.onSuccess,
    required this.current,
    required this.currentFill,
    required this.muted,
    required this.mutedFill,
    required this.outline,
  });

  final MovementStatus status;
  final double part;
  final Color success;
  final Color onSuccess;
  final Color current;
  final Color currentFill;
  final Color muted;
  final Color mutedFill;
  final Color outline;

  @override
  void paint(Canvas canvas, Size size) {
    final strokeWidth = status == MovementStatus.current ? 3.0 : 1.5;
    final rrect = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(strokeWidth / 2),
      const Radius.circular(4),
    );
    final fill = Paint();
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    final glyph = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final centre = size.center(Offset.zero);
    final unit = math.min(size.width, size.height) / 2 * 0.5;

    switch (status) {
      case MovementStatus.done:
        canvas.drawRRect(rrect, fill..color = success);
        canvas.drawPath(
          Path()
            ..moveTo(centre.dx - unit, centre.dy)
            ..lineTo(centre.dx - unit * 0.2, centre.dy + unit * 0.75)
            ..lineTo(centre.dx + unit, centre.dy - unit * 0.7),
          glyph..color = onSuccess,
        );
      case MovementStatus.partial:
        canvas
          ..save()
          ..clipRRect(rrect)
          ..drawRect(
            Rect.fromLTRB(
                0, size.height * (1 - part), size.width, size.height),
            fill..color = success,
          )
          ..restore()
          ..drawRRect(rrect, stroke..color = success);
      case MovementStatus.skipped:
        canvas.drawRRect(rrect, fill..color = mutedFill);
        final path = Path()..addRRect(rrect);
        for (final metric in path.computeMetrics()) {
          for (var d = 0.0; d < metric.length; d += 5) {
            canvas.drawPath(
                metric.extractPath(d, d + 2.5), stroke..color = muted);
          }
        }
        canvas.drawLine(centre.translate(-unit * 0.8, 0),
            centre.translate(unit * 0.8, 0), glyph..color = muted);
      case MovementStatus.current:
        canvas
          ..drawRRect(rrect, fill..color = currentFill)
          ..drawRRect(rrect, stroke..color = current);
      case MovementStatus.upcoming:
        canvas.drawRRect(rrect, stroke..color = outline);
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) =>
      old.status != status ||
      old.part != part ||
      old.success != success ||
      old.current != current ||
      old.outline != outline ||
      old.muted != muted;
}
