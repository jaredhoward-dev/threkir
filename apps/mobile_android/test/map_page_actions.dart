// What a template map page's buttons must look like on the rendered screen
// (issue #1631 rules 5 and 6): the one filled button is the one the test
// names, or there is none; no labelled button floats over the map or sits in
// the app bar, so each is in the panel or the sheet; and nothing is a
// floating action button.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

bool _labelled(Widget w) =>
    w is FilledButton ||
    w is OutlinedButton ||
    w is TextButton ||
    w is ElevatedButton;

Finder _outsideDialogs(bool Function(Widget) test) => find.byElementPredicate(
      (e) =>
          test(e.widget) && e.findAncestorWidgetOfExactType<Dialog>() == null,
    );

/// [filled] finds the screen's one filled button; null when it has none.
/// A tonal button counts as filled here, so a page that adds one says so.
void expectMapPageActions(WidgetTester tester, {required Finder? filled}) {
  final fills = _outsideDialogs((w) => w is FilledButton);
  if (filled == null) {
    expect(fills, findsNothing, reason: 'this state has no primary action');
  } else {
    expect(fills, findsOneWidget, reason: 'one filled primary per screen');
    expect(filled, findsOneWidget);
    expect(tester.widget(fills), same(tester.widget(filled)));
  }
  expect(find.byType(FloatingActionButton), findsNothing);
  final below = <Element>{
    for (final key in const ['map-first-panel', 'map-first-sheet'])
      ...find
          .descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byWidgetPredicate(_labelled),
          )
          .evaluate(),
  };
  for (final e in _outsideDialogs(_labelled).evaluate()) {
    expect(below, contains(e),
        reason: '${e.widget.runtimeType} is over the map or in the app bar; '
            'a page action is a row in the overflow menu, and content is in '
            'the panel or the sheet');
  }
}
