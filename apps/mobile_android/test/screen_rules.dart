import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show MapRoundButton;

final Finder _controls = find.byWidgetPredicate((w) =>
    w is ButtonStyleButton ||
    w is IconButton ||
    w is FloatingActionButton ||
    w is RawChip);

/// A button with words on it: what a card may hold two of (issue #1631,
/// rule 4), and what a page does not float or put in its app bar (rule 5).
bool labelledButton(Widget w) =>
    w is FilledButton ||
    w is OutlinedButton ||
    w is TextButton ||
    w is ElevatedButton;

/// The filled buttons a page draws outside its dialogs and sheets (issue
/// #1631, rule 6), under the theme the test pumped: pump `AppTheme`, since a
/// theme can repaint a tonal button and a bare `MaterialApp` cannot show it.
/// A tonal button is a [FilledButton] too, so an enabled one is read from the
/// `Material` it draws: anything but the theme's tonal fill counts. Disabled,
/// both variants draw the same grey, so the variant is read from the button's
/// own default style instead.
List<FilledButton> filledPrimaries(WidgetTester tester) {
  final filled = <FilledButton>[];
  for (final element
      in find.byWidgetPredicate((w) => w is FilledButton).evaluate()) {
    if (element.findAncestorWidgetOfExactType<Dialog>() != null ||
        element.findAncestorWidgetOfExactType<BottomSheet>() != null) {
      continue;
    }
    final button = element.widget as FilledButton;
    final tonalFill = Theme.of(element).colorScheme.secondaryContainer;
    if (!button.enabled) {
      final rest = button.defaultStyleOf(element).backgroundColor?.resolve({});
      if (rest != tonalFill) filled.add(button);
      continue;
    }
    Material? surface;
    void visit(Element child) {
      if (surface != null) return;
      final widget = child.widget;
      if (widget is Material) {
        surface = widget;
      } else {
        child.visitChildren(visit);
      }
    }

    element.visitChildren(visit);
    if (surface?.color != tonalFill) filled.add(button);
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

/// What [map] itself draws for the reader to press besides its round stack
/// (issue #1631, rule 3): a labelled button, a chip, a bare icon button.
List<Widget> controlsOnMapBesidesTheStack(WidgetTester tester, Finder map) => [
      for (final element
          in find.descendant(of: map, matching: _controls).evaluate())
        if (element.findAncestorWidgetOfExactType<MapRoundButton>() == null)
          element.widget,
    ];

/// The open sheet over a 3-button navigation bar: its surface runs on to the
/// foot of the screen, its last line scrolls clear of the bar, and it fills
/// [filled] buttons (none for a sheet whose rows are its own action).
Future<void> expectSheetClearsNavBar(WidgetTester tester, String name,
    {int filled = 0}) async {
  final sheet = find.byType(BottomSheet);
  expect(sheet, findsOneWidget, reason: '$name is open');
  final height = tester.view.physicalSize.height / tester.view.devicePixelRatio;
  final bar = tester.view.viewPadding.bottom / tester.view.devicePixelRatio;
  expect(bar, greaterThan(0), reason: 'measured over a navigation bar');
  expect(tester.getRect(sheet).bottom, closeTo(height, 0.5), reason: name);
  final lists = find.descendant(of: sheet, matching: find.byType(Scrollable));
  for (final e in lists.evaluate()) {
    final position = ((e as StatefulElement).state as ScrollableState).position;
    if (position.axis != Axis.vertical) continue;
    // A lazy list's end is an estimate until its last rows are built.
    for (var i = 0; i < 20; i++) {
      final end = position.maxScrollExtent;
      if (position.pixels == end) break;
      position.jumpTo(end);
      await tester.pump();
    }
  }
  final shown =
      find.descendant(of: sheet, matching: find.byType(Text)).hitTestable();
  expect(shown, findsWidgets, reason: name);
  for (final e in find.descendant(of: sheet, matching: find.byType(Text)).evaluate()) {
    expect(tester.getRect(find.byWidget(e.widget)).bottom,
        lessThanOrEqualTo(height - bar + 0.5),
        reason: '$name: "${(e.widget as Text).data}" is under the bar');
  }
  expect(
      find
          .descendant(
              of: sheet, matching: find.byWidgetPredicate((w) => w is FilledButton))
          .evaluate()
          .length,
      filled,
      reason: name);
}
