import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../entry_field_fit.dart';
import 'text_measure.dart';

/// One number field of an [EntryFieldGrid].
typedef EntryField = ({
  TextEditingController controller,
  String label,
  bool decimal,
});

/// The number fields of one gym set: as many to a row as their names and a
/// typed "102.5" fit, the rest on rows below.
///
/// Four `Expanded` boxes in one row left 37 dp for text on a phone, so the
/// names were cut, and being hints they were gone once a value was typed. The
/// names are labels here, always above their values, and the widest of them
/// sets how many boxes share a row in every language and at every text size.
class EntryFieldGrid extends StatelessWidget {
  final List<EntryField> fields;
  final VoidCallback? onChanged;

  /// What an empty field stands for, by its controller.
  final Map<TextEditingController, String> hints;

  const EntryFieldGrid({
    super.key,
    required this.fields,
    this.onChanged,
    this.hints = const {},
  });

  static const double _gap = 8;
  static const double _inset = 10;

  /// What a value such as "102.5" needs at 1.0x, with the field's insets.
  static const double _valueWidth = 64;

  /// Material draws a raised label at this share of its style's size.
  static const double _raisedLabelScale = 0.75;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final labelStyle =
        theme.inputDecorationTheme.labelStyle ?? theme.textTheme.bodyLarge;
    final floor = math.max(
      scaler.scale(_valueWidth),
      widestLabel(context, [for (final f in fields) f.label], labelStyle) *
              _raisedLabelScale +
          2 * _inset +
          8,
    );
    return LayoutBuilder(builder: (context, constraints) {
      final perRow = fieldsPerRow(
        count: fields.length,
        maxWidth: constraints.maxWidth,
        minFieldWidth: floor,
        gap: _gap,
      );
      return Column(
        children: [
          for (var i = 0; i < fields.length; i += perRow) ...[
            if (i > 0) const SizedBox(height: _gap + 4),
            Row(
              children: [
                for (var j = i; j < i + perRow; j++) ...[
                  if (j > i) const SizedBox(width: _gap),
                  // An empty cell keeps a short last row in the columns above.
                  Expanded(
                    child: j < fields.length
                        ? _field(fields[j])
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ],
        ],
      );
    });
  }

  Widget _field(EntryField f) => TextField(
        controller: f.controller,
        keyboardType: TextInputType.numberWithOptions(decimal: f.decimal),
        textInputAction: TextInputAction.next,
        decoration: InputDecoration(
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: _inset, vertical: 10),
          labelText: f.label,
          hintText: hints[f.controller],
          floatingLabelBehavior: FloatingLabelBehavior.always,
        ),
        onChanged: onChanged == null ? null : (_) => onChanged!(),
      );
}
