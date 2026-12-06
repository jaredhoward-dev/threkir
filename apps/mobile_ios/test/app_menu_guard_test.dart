import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every overflow menu is ui_kit's `AppMenuButton` (issue #1561): rows with a
/// tinted icon tile and a line saying what each action does, destructive
/// rows last, the button highlighted while open, and one or two actions shown
/// as labelled buttons where a page has room. A hand-built `PopupMenuButton`
/// gets none of that, so one outside the list below fails here.
///
/// The list holds menus that pick one value from a set rather than run an
/// action: their rows carry a check mark, not a description. Counts may only
/// shrink.
const _choiceMenus = <String, int>{
  // The date range over the run list: one range is checked.
  'lib/screens/runs_screen.dart': 1,
  // A club member's role: one role is checked, with Remove under it.
  'lib/screens/club_detail_screen.dart': 1,
  // Which of the three Routes views shows, and the explore list's sort.
  'lib/widgets/explore_map_chrome.dart': 2,
  // The file format under the share card's labelled Export button.
  'lib/widgets/run_share_card.dart': 1,
};

final _menu = RegExp(r'\b(?:PopupMenuButton|MenuAnchor)\s*(?:<[^(]*>)?\(');
final _showMenu = RegExp(r'\bshowMenu\s*(?:<[^(]*>)?\(');

String _codeOnly(String src) => src
    .split('\n')
    .map((l) => l.trimLeft().startsWith('//') ? '' : l)
    .join('\n');

Map<String, int> _found() => {
      for (final f in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .where((f) => !f.path.contains('/l10n/gen/')))
        if (_count(_codeOnly(f.readAsStringSync())) case final n when n > 0)
          f.path: n,
    };

int _count(String code) =>
    _menu.allMatches(code).length + _showMenu.allMatches(code).length;

void main() {
  test('no screen hand-builds an overflow menu', () {
    final found = _found();
    final unreviewed = {
      for (final e in found.entries)
        if ((_choiceMenus[e.key] ?? 0) < e.value) e.key: e.value,
    };
    expect(unreviewed, isEmpty,
        reason: 'use AppMenuButton (or ToolbarActions / a HubTabBody menu, '
            'which use it) so the menu has descriptions, a highlighted '
            'button and the one-or-two-become-buttons rule. A menu that picks '
            'one value from a set may join _choiceMenus with its reason.');
  });

  test('the choice-menu list is not stale', () {
    final found = _found();
    for (final e in _choiceMenus.entries) {
      expect(found[e.key], e.value,
          reason: '${e.key} has fewer choice menus now; lower its count');
    }
  });

  test('the scan counts menus and skips comments', () {
    expect(_count('PopupMenuButton<int>(itemBuilder: b)'), 1);
    expect(_count('MenuAnchor(menuChildren: [])'), 1);
    expect(_count('showMenu<void>(context: c, position: p, items: i)'), 1);
    expect(_count(_codeOnly('// a PopupMenuButton( in a comment')), 0);
    expect(_count('AppMenuButton(actions: a)'), 0);
  });
}
