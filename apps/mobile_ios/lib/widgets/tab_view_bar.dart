import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppInsets, AppSpace, ChoiceChipOption, FilterBar, buildChoiceChip;

/// The chips that switch what a Fitness tab shows, as Races & courses does:
/// Routes' My routes · Explore · Segments and Gym's Log · Gym routines ·
/// Session plans · Records. A row of its own at the top of the tab in every
/// view, so a chip stays under the thumb when the view changes.
///
/// [last] is whether no other control row follows it.
FilterBar tabViewBar<T extends Enum>({
  required BuildContext context,
  required Key key,
  required String label,
  required List<ChoiceChipOption<T>> options,
  required T selected,
  required ValueChanged<T> onSelected,
  bool last = true,
}) =>
    FilterBar(
      key: key,
      padding: EdgeInsets.fromLTRB(AppInsets.gutter, AppSpace.sm,
          AppInsets.gutter, last ? AppSpace.xs : 0),
      chipsLabel: label,
      chips: [
        for (final o in options)
          KeyedSubtree(
            key: ValueKey('tab-view-${o.value.name}'),
            child: buildChoiceChip<T>(context, o, selected, onSelected),
          ),
      ],
    );
