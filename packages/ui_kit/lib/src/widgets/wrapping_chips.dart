import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../motion.dart';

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

/// A plain [Chip], a label nobody presses, built like [wrappingChoiceChip].
/// With [onDeleted] it has the remove button of [wrappingInputChip].
Chip wrappingChip(
  BuildContext context, {
  Key? key,
  required String label,
  Widget? leading,
  TextStyle? labelStyle,
  VisualDensity? visualDensity,
  VoidCallback? onDeleted,
}) {
  final remove = onDeleted == null ? null : _RemoveButton.of(context);
  final words = _ChipLabel(
    label: label,
    enabled: true,
    leading: leading,
    padEnd: remove == null,
  );
  return Chip(
    key: key,
    padding: remove?.chipPadding ?? EdgeInsets.zero,
    labelPadding: remove?.labelPadding ?? EdgeInsets.zero,
    labelStyle: labelStyle,
    visualDensity: visualDensity,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    onDeleted: onDeleted,
    deleteIcon: remove?.icon(Icons.clear),
    deleteIconBoxConstraints: remove?.boxConstraints,
    label: remove == null ? words : remove.beside(words),
  );
}

/// A selected [InputChip] with a remove button, built like
/// [wrappingChoiceChip]. The button stays Material's own, since a chip only
/// passes taps to its label and its delete icon, so the label is told how much
/// room the button takes ([_RemoveButton]).
InputChip wrappingInputChip(
  BuildContext context, {
  Key? key,
  required String label,
  required VoidCallback? onPressed,
  required VoidCallback onDeleted,
  required String deleteTooltip,
}) {
  final remove = _RemoveButton.of(context);
  return InputChip(
    key: key,
    padding: remove.chipPadding,
    labelPadding: remove.labelPadding,
    deleteIcon: remove.icon(Icons.clear),
    deleteIconBoxConstraints: remove.boxConstraints,
    showCheckmark: false,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    selected: true,
    onPressed: onPressed,
    onDeleted: onDeleted,
    deleteButtonTooltipMessage: deleteTooltip,
    label: remove.beside(_ChipLabel(
      label: label,
      selected: true,
      enabled: true,
      checkmark: false,
      padEnd: false,
    )),
  );
}

/// The measures of a chip's remove button. The x is drawn where Material puts
/// it and takes taps over [kMinInteractiveDimension] of the chip's end.
///
/// Material gives the button the chip's end padding, its box and the padding
/// right of the label, which is after the words only when reading left to
/// right: 36 dp at ordinary text, 28 the other way. So the box takes the whole
/// width by itself. That would push the x away from the words, so what it adds
/// lies over the end of the label instead ([_RoomAtEnd.lap]). Material also
/// stops the button at about half of the chip, which keeps the words of a short
/// one in reach, so a chip under about 88 dp has a smaller target.
class _RemoveButton {
  factory _RemoveButton.of(BuildContext context) {
    final gap = _gapOf(context);
    // Material's glyph box is as tall as the whole label, so on three lines it
    // would take half the chip. This is its size on one line, up to 2x text.
    final glyph =
        math.min(MediaQuery.textScalerOf(context).scale(14) / 14 * 20, 40.0);
    final box = math.max(glyph, kMinInteractiveDimension - _edge);
    return _RemoveButton._(
      glyph: glyph,
      box: box,
      labelGap: math.max(0, gap + glyph - box),
      drawn: gap + glyph,
    );
  }

  const _RemoveButton._({
    required this.glyph,
    required this.box,
    required this.labelGap,
    required this.drawn,
  });

  final double glyph;
  final double box;
  final double labelGap;

  /// The width the button is drawn in, after the words and before the edge.
  final double drawn;

  EdgeInsetsGeometry get chipPadding =>
      const EdgeInsetsDirectional.only(end: _edge);

  EdgeInsetsGeometry get labelPadding =>
      EdgeInsetsDirectional.only(end: labelGap);

  BoxConstraints get boxConstraints =>
      BoxConstraints.tightFor(width: box, height: math.max(glyph, 32));

  Widget icon(IconData data) => Align(
        alignment: AlignmentDirectional.centerEnd,
        child: SizedBox.square(
          dimension: glyph,
          child: Icon(data, size: 18),
        ),
      );

  Widget beside(Widget label) => _RoomAtEnd(
        room: drawn + _edge,
        lap: labelGap + box - drawn,
        child: label,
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
                  switchInCurve: AppMotion.curveStandard,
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

/// Keeps [room] free after a chip's label for the chip's remove button, and
/// lets the button reach [lap] over the end of the label.
///
/// A chip measures its label at the whole width, then lays it out in what the
/// button leaves with the measured height as both floor and ceiling. The
/// button's share comes off here while measuring, so the two agree; the second
/// pass, the one with a floor, has already had it taken off. In both passes
/// the label says it is [lap] narrower than it is drawn.
class _RoomAtEnd extends SingleChildRenderObjectWidget {
  const _RoomAtEnd({
    required this.room,
    required this.lap,
    required Widget super.child,
  });

  final double room;
  final double lap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderRoomAtEnd(room, lap, Directionality.of(context));

  @override
  void updateRenderObject(
          BuildContext context, _RenderRoomAtEnd renderObject) =>
      renderObject
        ..room = room
        ..lap = lap
        ..textDirection = Directionality.of(context);
}

class _RenderRoomAtEnd extends RenderShiftedBox {
  _RenderRoomAtEnd(this._room, this._lap, this._textDirection) : super(null);

  double _room;
  set room(double value) {
    if (value == _room) return;
    _room = value;
    markNeedsLayout();
  }

  double _lap;
  set lap(double value) {
    if (value == _lap) return;
    _lap = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  double _less(double width) => math.max(0.0, width - _room);

  // The tolerance keeps rounding from giving the second pass less width than
  // the first, which would break a line the measured height has no room for.
  BoxConstraints _forChild(BoxConstraints c) =>
      c.minHeight > 0 || !c.hasBoundedWidth
          ? c.copyWith(maxWidth: c.maxWidth + _lap + precisionErrorTolerance)
          : c.copyWith(minWidth: 0, maxWidth: _less(c.maxWidth));

  Size _sizeFor(BoxConstraints c, Size child) =>
      c.constrain(Size(math.max(0.0, child.width - _lap), child.height));

  @override
  double computeMinIntrinsicHeight(double width) =>
      super.computeMinIntrinsicHeight(_less(width));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      super.computeMaxIntrinsicHeight(_less(width));

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _sizeFor(constraints, child!.getDryLayout(_forChild(constraints)));

  @override
  double? computeDryBaseline(
          BoxConstraints constraints, TextBaseline baseline) =>
      child!.getDryBaseline(_forChild(constraints), baseline);

  @override
  void performLayout() {
    final child = this.child!;
    child.layout(_forChild(constraints), parentUsesSize: true);
    size = _sizeFor(constraints, child.size);
    (child.parentData! as BoxParentData).offset = Offset(
        _textDirection == TextDirection.rtl
            ? size.width - child.size.width
            : 0,
        0);
  }
}
