import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// A [ChoiceChip] that never cuts its label: where the words are wider than
/// the screen, at large text or in a long language, they go onto more lines.
///
/// Material measures a chip's label at the whole width and then lays it out in
/// what the checkmark and the padding leave, with the first height as the
/// ceiling, so a label that only overflows after that fades out even with
/// wrapping on. Here the slot and the padding are part of the label, which
/// leaves the chip nothing to take off. On one line at ordinary text the chip
/// has the size Material gives it (decisions § 3513).
///
/// [leading] holds the slot before the label whether or not the chip is
/// selected. Without it a [checkmark] opens the slot while selected.
///
/// A function and not a widget, so what the tree holds under [key] is the
/// [ChoiceChip] itself.
ChoiceChip wrappingChoiceChip({
  Key? key,
  required String label,
  required bool selected,
  required ValueChanged<bool>? onSelected,
  Widget? leading,
  bool checkmark = true,
}) =>
    ChoiceChip(
      key: key,
      padding: EdgeInsets.zero,
      labelPadding: EdgeInsets.zero,
      showCheckmark: false,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      selected: selected,
      onSelected: onSelected,
      label: _ChipLabel(
        label: label,
        selected: selected,
        enabled: onSelected != null,
        leading: leading,
        checkmark: checkmark,
      ),
    );

/// A [FilterChip] built like [wrappingChoiceChip]. Unlike it, a chip whose
/// [leading] glyph says whether it is on keeps that glyph and draws no check.
FilterChip wrappingFilterChip({
  Key? key,
  required String label,
  required bool selected,
  required ValueChanged<bool>? onSelected,
  Widget? leading,
}) =>
    FilterChip(
      key: key,
      padding: EdgeInsets.zero,
      labelPadding: EdgeInsets.zero,
      showCheckmark: false,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      selected: selected,
      onSelected: onSelected,
      label: _ChipLabel(
        label: label,
        selected: selected,
        enabled: onSelected != null,
        leading: leading,
      ),
    );

/// An [ActionChip] built like [wrappingChoiceChip]. [trailing] is an 18 dp
/// glyph straight after the words, for a chip that opens a list.
ActionChip wrappingActionChip({
  Key? key,
  required String label,
  required VoidCallback? onPressed,
  Widget? leading,
  Widget? trailing,
  TextStyle? labelStyle,
  String? tooltip,
}) =>
    ActionChip(
      key: key,
      padding: EdgeInsets.zero,
      labelPadding: EdgeInsets.zero,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      labelStyle: labelStyle,
      tooltip: tooltip,
      onPressed: onPressed,
      label: _ChipLabel(
        label: label,
        enabled: onPressed != null,
        leading: leading,
        trailing: trailing,
      ),
    );

/// A selected [InputChip] with a remove button, built like
/// [wrappingChoiceChip]. The button stays Material's own, since a chip only
/// passes taps to its label and its delete icon, so the label is told how much
/// room the button takes ([_RoomAtEnd]).
InputChip wrappingInputChip(
  BuildContext context, {
  Key? key,
  required String label,
  required VoidCallback? onPressed,
  required VoidCallback onDeleted,
  required String deleteTooltip,
}) {
  final gap = _gapOf(context);
  // Material's box is as tall as the whole label, so on three lines it would
  // take half the chip. This is its size on one line, up to 2x text.
  final box =
      math.min(MediaQuery.textScalerOf(context).scale(14) / 14 * 20, 40.0);
  return InputChip(
    key: key,
    padding: const EdgeInsetsDirectional.only(end: _edge),
    labelPadding: EdgeInsetsDirectional.only(end: gap),
    deleteIconBoxConstraints: BoxConstraints.tight(Size.square(box)),
    showCheckmark: false,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    selected: true,
    onPressed: onPressed,
    onDeleted: onDeleted,
    deleteButtonTooltipMessage: deleteTooltip,
    label: _RoomAtEnd(
      room: gap + box + _edge,
      child: _ChipLabel(
        label: label,
        selected: true,
        enabled: true,
        checkmark: false,
        padEnd: false,
      ),
    ),
  );
}

/// The chip's padding at its edges.
const double _edge = 8;

/// Material's own rule for the space each side of the label: 8 dp, down to 4
/// at 2x text.
double _gapOf(BuildContext context) {
  final grown = MediaQuery.textScalerOf(context).scale(14) / 14 - 1;
  return 8 - 4 * grown.clamp(0.0, 1.0);
}

/// The check a selected chip draws, in the theme's contrast-tested colour. An
/// [Icon], so a slot that held another glyph swaps to it with no cross-fade.
Icon chipCheck(BuildContext context, {double size = 18}) => Icon(
      Icons.check,
      size: size,
      color: Theme.of(context).chipTheme.checkmarkColor,
    );

class _ChipLabel extends StatelessWidget {
  const _ChipLabel({
    required this.label,
    this.selected = false,
    required this.enabled,
    this.leading,
    this.trailing,
    this.checkmark = true,
    this.padEnd = true,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final Widget? leading;
  final Widget? trailing;
  final bool checkmark;

  /// False where the chip pads its own end, past a remove button.
  final bool padEnd;

  /// Material's slot is as wide as the label is tall. Past this it would take
  /// the room the words need and hold the same 18 dp glyph.
  static const double _maxSlot = 24;

  /// The size of a [trailing] glyph, which holds a small label's chip open.
  static const double _trailing = 18;

  @override
  Widget build(BuildContext context) {
    // 16 is the size Material draws its own check at ordinary text.
    final leading = this.leading ??
        (selected && checkmark ? chipCheck(context, size: 16) : null);
    final style = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);
    final scheme = Theme.of(context).colorScheme;
    final trailing = this.trailing;
    final gap = _gapOf(context);

    final line = TextPainter(
      text: TextSpan(text: label, style: style),
      textScaler: scaler,
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();
    final tall =
        trailing == null ? line.height : math.max(line.height, _trailing);
    final slot = math.min(tall, _maxSlot);
    line.dispose();

    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        leading == null ? _edge + gap : _edge,
        _edge,
        padEnd ? _edge + gap : 0,
        _edge,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[
            SizedBox.square(
              dimension: slot,
              child: IconTheme.merge(
                data: IconThemeData(
                  size: 18,
                  color: !enabled
                      ? scheme.onSurface
                      : selected
                          ? scheme.onSecondaryContainer
                          : scheme.primary,
                ),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 150),
                  switchInCurve: Curves.fastOutSlowIn,
                  child: leading,
                ),
              ),
            ),
            SizedBox(width: gap),
          ],
          Flexible(
            // The chip's own default is one unwrapped line.
            child: DefaultTextStyle(style: style, child: Text(label)),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Keeps [room] free after a chip's label for the chip's remove button.
///
/// A chip measures its label at the whole width, then lays it out in what the
/// button leaves with the measured height as both floor and ceiling. The
/// button's share comes off here while measuring, so the two agree; the second
/// pass, the one with a floor, has already had it taken off.
class _RoomAtEnd extends SingleChildRenderObjectWidget {
  const _RoomAtEnd({required this.room, required Widget super.child});

  final double room;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderRoomAtEnd(room);

  @override
  void updateRenderObject(
          BuildContext context, _RenderRoomAtEnd renderObject) =>
      renderObject.room = room;
}

class _RenderRoomAtEnd extends RenderProxyBox {
  _RenderRoomAtEnd(this._room);

  double _room;
  set room(double value) {
    if (value == _room) return;
    _room = value;
    markNeedsLayout();
  }

  double _less(double width) => math.max(0.0, width - _room);

  BoxConstraints _forChild(BoxConstraints c) =>
      c.minHeight > 0 || !c.hasBoundedWidth
          ? c
          : c.copyWith(minWidth: 0, maxWidth: _less(c.maxWidth));

  @override
  double computeMinIntrinsicHeight(double width) =>
      super.computeMinIntrinsicHeight(_less(width));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      super.computeMaxIntrinsicHeight(_less(width));

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(child!.getDryLayout(_forChild(constraints)));

  @override
  void performLayout() {
    final child = this.child!;
    child.layout(_forChild(constraints), parentUsesSize: true);
    size = constraints.constrain(child.size);
  }
}
