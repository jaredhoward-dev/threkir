import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final Finder _controls = find.byWidgetPredicate((w) =>
    w is ButtonStyleButton ||
    w is IconButton ||
    w is FloatingActionButton ||
    w is RawChip);

/// The filled buttons a page draws outside its dialogs and sheets (issue
/// #1631, rule 6). A tonal button is a [FilledButton] too, so the fill is
/// read from the button's own default style.
List<FilledButton> filledPrimaries(WidgetTester tester) {
  final filled = <FilledButton>[];
  for (final element
      in find.byWidgetPredicate((w) => w is FilledButton).evaluate()) {
    if (element.findAncestorWidgetOfExactType<Dialog>() != null ||
        element.findAncestorWidgetOfExactType<BottomSheet>() != null) {
      continue;
    }
    final button = element.widget as FilledButton;
    final fill =
        button.defaultStyleOf(element).backgroundColor?.resolve(const {});
    if (fill == Theme.of(element).colorScheme.primary) filled.add(button);
  }
  return filled;
}

/// The page's own buttons and chips drawn over [map] (issue #1631, rule 5).
/// The map's round stack is the map's, so it is left out.
List<Widget> pageControlsOver(WidgetTester tester, Finder map) {
  final area = tester.getRect(map);
  final own = find.descendant(of: map, matching: _controls).evaluate().toSet();
  final over = <Widget>[];
  for (final element in _controls.evaluate()) {
    if (own.contains(element)) continue;
    final box = element.renderObject;
    if (box is! RenderBox || !box.attached) continue;
    if ((box.localToGlobal(Offset.zero) & box.size).overlaps(area)) {
      over.add(element.widget);
    }
  }
  return over;
}
