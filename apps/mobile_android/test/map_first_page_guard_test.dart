// A map screen's floating controls and bottom panel go through ui_kit's
// `MapFirstPage`, which owns the system-bar, keyboard and side insets
// (issue #1374, conventions § Mobile map-first pages). Screens that placed
// their own bottom content drew the live spectator's stats under a 3-button
// nav bar (IK-5) and put the privacy-zones Locate button over Clear all
// (IK-3).
//
// Two checks:
//   * A map screen (a `lib/screens` file that builds `FlutterMap(`,
//     `LiveRunMap(` or `MapFirstPage(`) counts its hand-placed bottom
//     controls: a `Positioned(` with a `bottom:`, a Scaffold
//     `floatingActionButton:`, and an `Alignment.bottom…` placement. The
//     counts left are pinned per file in `_handPlaced`, which may only
//     shrink: a rise fails, and so does a fall the map was not lowered for.
//   * A screen in `_migrated` builds `MapFirstPage(` and reads no inset of
//     its own (`SafeArea(`, `MediaQuery.paddingOf` / `viewPaddingOf`, a
//     `.padding.bottom` / `.viewPadding.bottom`), so the template stays the
//     one owner.
//
// And the seven map-page rules (issue #1631, conventions § Map pages, decisions
// § 2989), four of which a scanner can see:
//   * rule 2: a map page's `AppBar(` is titled with `MapBarTitle`, so its
//     name is in the bar from the start (decisions § 2997). `MapFirstPage`
//     itself asserts that no heading above the map is waiting for a scroll;
//   * rule 3: no labelled button (`FilledButton`, `OutlinedButton`,
//     `TextButton`, `ElevatedButton`, a chip, an extended FAB) in a
//     `MapFirstPage` / `MapBrowsePage`'s `controls`, `footer` or `overlays`,
//     counted per file in `_labelledOverMap`, which may only shrink;
//   * rule 1: every screen that builds the template reads no system inset
//     itself and builds no `DraggableScrollableSheet(` of its own, since the
//     template's sheet is the one that clears the nav bar;
//   * rules 4 and 6: Explore's picked card (`_card`, one list of actions per
//     kind of item) offers at most two buttons, one of them filled, for
//     every kind (decisions § 3253);
//   * rule 6: a template page's `panel` fills at most one button, read
//     through the file's own builders (decisions § 3290). A `sheet` is not
//     read: Explore's holds one list of actions per kind of item, checked
//     above;
//   * rule 5: a template page's `appBar` holds no labelled button, so a
//     page action is an icon or an overflow row and an editor's Save is the
//     panel's filled button (decisions § 3297); `_labelledInBar` holds the
//     one bar still owed, with why. It reads an `AppBar(` written
//     in the page call or assigned to a local in the same file, through the
//     file's own builders and the same-file locals an action is held in, one
//     level deep; any other bar (another widget class's, a field's) fails
//     as unread. A bar a child widget class draws, an action reached through
//     a second local or another file, and whether an action floats in the
//     page's body, only the rendered measure sees
//     (`test/map_page_actions.dart`);
//   * rule 7: a file that draws `MapRoundButton`s either hands them to the
//     template's `controls` or seats them with `MapControlSeat`, counted in
//     `_unseated`, which may only shrink.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _handPlaced = <String, int>{
  // None is over the recording map, whose panel and cards MapUnderPanel
  // places: the idle page's Start area and the button in it (a scrolling page
  // with no map under Start), the countdown scrim's Tap to cancel, and the
  // hold-to-stop caption, which hangs on its own button.
  'lib/screens/run_screen.dart': 4,
};

/// Labelled buttons floating over a map (rule 3) per screen, still owed.
/// May only shrink.
const _labelledOverMap = <String, int>{};

/// Labelled buttons kept in a map page's app bar on purpose (rule 5), each
/// with why. May only shrink.
const _labelledInBar = <String, ({int count, String why})>{
  'lib/screens/route_builder_screen.dart': (
    count: 1,
    why: 'Save. As the filled button in the panel it fits upright, but on a '
        'phone on its side at 2x text the taller panel pushes the mode '
        'selector into the search field in every locale; where it goes '
        'instead is an owner choice (followups)',
  ),
};

/// Map pages whose app bar holds something other than the page's name.
const _barWithoutTitle = <String, String>{};

/// System-inset reads left in a file that builds the template (rule 1),
/// still owed. May only shrink.
/// (`park_courses_screen.dart`'s one is `ParkCourseScreen`'s action bar, a
/// detail page in the same file, not the park map.)
const _readsInset = <String, int>{
  'lib/screens/park_courses_screen.dart': 1,
};

/// `MapRoundButton`s seated by hand rather than in the template's `controls`
/// or by `MapControlSeat` (rule 7), per file. May only shrink.
const _unseated = <String, int>{};

const _migrated = <String>{
  'lib/screens/explore_screen.dart',
  'lib/screens/group_run_pin_screen.dart',
  'lib/screens/live_spectator_screen.dart',
  'lib/screens/privacy_zones_screen.dart',
  'lib/screens/route_builder_screen.dart',
};

int _close(String s, int open) {
  var depth = 0;
  for (var i = open; i < s.length; i++) {
    final c = s[i];
    if (c == '(') depth++;
    if (c == ')') {
      depth--;
      if (depth == 0) return i;
    }
  }
  return s.length - 1;
}

String _stripComments(String s) =>
    s.split('\n').map((l) => l.trimLeft().startsWith('//') ? '' : l).join('\n');

final _mapWidget = RegExp(r'\b(?:FlutterMap|LiveRunMap|MapFirstPage)\(');

int handPlacedIn(String s) {
  var n = 0;
  final counted = <(int, int)>[];
  for (final m in RegExp(r'\bPositioned\(').allMatches(s)) {
    final end = _close(s, m.end - 1);
    if (RegExp(r'\bbottom:').hasMatch(s.substring(m.end, end))) {
      n++;
      counted.add((m.end, end));
    }
  }
  n += RegExp(r'\bfloatingActionButton:').allMatches(s).length;
  // An alignment inside a counted bottom `Positioned` places the same
  // control within its box; it is not a second placement.
  n += RegExp(r'\bAlignment(?:Directional)?\.bottom')
      .allMatches(s)
      .where((a) => !counted.any((r) => a.start > r.$1 && a.start < r.$2))
      .length;
  return n;
}

final _ownInset = RegExp(
    r'\bSafeArea\(|MediaQuery\.(?:paddingOf|viewPaddingOf)\(|'
    r'\.(?:viewPadding|padding)\.bottom\b');

Map<String, String> _screens() => {
      for (final f in Directory('lib/screens')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart')))
        f.path.replaceAll(r'\', '/'): _stripComments(f.readAsStringSync()),
    };

final _pageCall = RegExp(r'\b(?:MapFirstPage|MapBrowsePage)\(');

/// The text of [slot]'s value in the call opening at [open] (its `(`), or
/// null when the call has no such argument.
String? slotIn(String s, int open, String slot) {
  final end = _close(s, open);
  var depth = 0;
  for (var i = open + 1; i < end; i++) {
    final c = s[i];
    if ('([{'.contains(c)) depth++;
    if (')]}'.contains(c)) depth--;
    if (depth != 0 || !s.startsWith('$slot:', i)) continue;
    if (i > 0 && RegExp(r'\w').hasMatch(s[i - 1])) continue;
    var d = 0;
    final from = i + slot.length + 1;
    for (var j = from; j < end; j++) {
      final c2 = s[j];
      if ('([{'.contains(c2)) d++;
      if (')]}'.contains(c2)) d--;
      if (d == 0 && c2 == ',') return s.substring(from, j);
    }
    return s.substring(from, end);
  }
  return null;
}

/// [text] with the bodies of the file's own builders it calls appended, one
/// level deep, so a slot handed `_wholeCourse(l10n)` is read through.
String _withBuilders(String s, String text) {
  final out = StringBuffer(text);
  for (final m in RegExp(r'\b(_\w+)\(').allMatches(text)) {
    final def = RegExp('\\b${m.group(1)}\\([^;{]*?\\)\\s*(?:=>|\\{)')
        .firstMatch(s);
    if (def == null) continue;
    final open = s.indexOf(RegExp(r'[{(]'), def.end - 1);
    out.write(s.substring(def.end, _close2(s, open)));
  }
  return out.toString();
}

int _close2(String s, int open) {
  final o = s[open];
  final c = o == '{' ? '}' : ')';
  var depth = 0;
  for (var i = open; i < s.length; i++) {
    if (s[i] == o) depth++;
    if (s[i] == c) {
      depth--;
      if (depth == 0) return i;
    }
  }
  return s.length - 1;
}

final _labelled = RegExp(r'\b(?:FilledButton|OutlinedButton|TextButton|'
    r'ElevatedButton|ActionChip|FilterChip|ChoiceChip|InputChip|'
    r'wrapping(?:Action|Filter|Choice|Input)Chip)\b|'
    r'\bFloatingActionButton\.extended\b');

/// Labelled buttons in the template's floating slots, per page call.
int labelledOverMapIn(String s) {
  var n = 0;
  for (final m in _pageCall.allMatches(s)) {
    for (final slot in const ['controls', 'footer', 'overlays']) {
      final text = slotIn(s, m.end - 1, slot);
      if (text == null) continue;
      n += _labelled.allMatches(_withBuilders(s, text)).length;
    }
  }
  return n;
}

/// `MapRoundButton`s outside any template `controls` slot, in a file that
/// does not seat its own stack with `MapControlSeat`.
int unseatedIn(String s) {
  if (s.contains('MapControlSeat.')) return 0;
  final seated = <(int, int)>[];
  for (final m in _pageCall.allMatches(s)) {
    final end = _close(s, m.end - 1);
    final text = slotIn(s, m.end - 1, 'controls');
    if (text == null) continue;
    final at = s.indexOf(text, m.end);
    if (at >= 0 && at < end) seated.add((at, at + text.length));
  }
  return RegExp(r'\bMapRoundButton\(')
      .allMatches(s)
      .where((b) => !seated.any((r) => b.start >= r.$1 && b.start < r.$2))
      .length;
}

final _anyButton = RegExp(r'\b(?:FilledButton|OutlinedButton|TextButton|'
    r'ElevatedButton|IconButton)\b(?:\.\w+)?\(');
final _filledButton = RegExp(r'\bFilledButton(?:\.icon)?\(');

/// The action lists of a picked card's builder [name] in [s]: the `[ … ]`
/// of each `=> [` arm of its switch, as (buttons, filled buttons).
List<(int, int)> cardActionsIn(String s, String name) {
  final def = RegExp('\\bWidget $name\\([^{;]*\\{').firstMatch(s);
  if (def == null) return const [];
  final body = s.substring(def.end, _close2(s, def.end - 1));
  final out = <(int, int)>[];
  for (final m in RegExp(r'=>\s*\[').allMatches(body)) {
    var depth = 0;
    var end = body.length;
    for (var i = m.end - 1; i < body.length; i++) {
      if (body[i] == '[') depth++;
      if (body[i] == ']' && --depth == 0) {
        end = i;
        break;
      }
    }
    final arm = body.substring(m.end, end);
    out.add((
      _anyButton.allMatches(arm).length,
      _filledButton.allMatches(arm).length,
    ));
  }
  return out;
}

/// Filled buttons in the `panel` of each template page call in [s], the slot
/// read through the file's own builders.
List<int> panelFilledIn(String s) => [
      for (final m in _pageCall.allMatches(s))
        if (slotIn(s, m.end - 1, 'panel') case final text?)
          _filledButton.allMatches(_withBuilders(s, text)).length,
    ];

final _appBarCall = RegExp(r'(?<![\w.])AppBar\(');

/// [text] with what the file assigns to each bare name in it appended, one
/// level deep, so an action held in a local (`actions: [save]`) is read.
String _withLocals(String s, String text) {
  final out = StringBuffer(text);
  final seen = <String>{};
  for (final m
      in RegExp(r'(?<![\w.$])([a-z_]\w*)\b(?!\s*[(:])').allMatches(text)) {
    final name = m.group(1)!;
    if (!seen.add(name)) continue;
    for (final def in RegExp('\\b$name\\s*=(?![=>])').allMatches(s)) {
      var depth = 0;
      var end = def.end;
      for (; end < s.length; end++) {
        final c = s[end];
        if ('([{'.contains(c)) depth++;
        if (')]}'.contains(c)) depth--;
        if (depth < 0 || (depth == 0 && c == ';')) break;
      }
      out.write(' ${s.substring(def.end, end)}');
    }
  }
  return out.toString();
}

int _labelledInBarText(String s, String bar) =>
    _labelled.allMatches(_withBuilders(s, _withLocals(s, bar))).length;

/// Labelled buttons in the `appBar` of each template page call in [s]: the
/// `AppBar(` written there, or the one a local of that name is assigned,
/// with the file's own builders and the locals its actions are held in read
/// through. Null for a bar that is neither (another widget class's, a
/// field's), which the scanner cannot read.
List<int?> labelledInBarIn(String s) => [
      for (final m in _pageCall.allMatches(s))
        if (slotIn(s, m.end - 1, 'appBar')?.trim() case final slot?)
          switch (RegExp(r'^\w+$').hasMatch(slot)
              ? RegExp('\\b$slot\\s*=\\s*AppBar\\(').firstMatch(s)
              : null) {
            final local? => _labelledInBarText(
                s, s.substring(local.end, _close(s, local.end - 1))),
            null when _appBarCall.matchAsPrefix(slot) != null =>
              _labelledInBarText(s, slot),
            null => null,
          },
    ];

Map<String, String> _lib() => {
      for (final f in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart')))
        f.path.replaceAll(r'\', '/'): _stripComments(f.readAsStringSync()),
    };

List<String> _shrinkOnly(
  Map<String, int> allowed,
  Map<String, int> now,
  String what,
) =>
    [
      for (final MapEntry(:key, :value) in now.entries)
        if ((allowed[key] ?? 0) < value)
          '$key has $value $what (allowed ${allowed[key] ?? 0})',
      for (final MapEntry(:key, :value) in allowed.entries)
        if ((now[key] ?? 0) < value)
          '$key is down to ${now[key] ?? 0} $what: lower its allowance',
    ];

void main() {
  test('hand-placed bottom controls on map screens only go down', () {
    final now = <String, int>{};
    for (final MapEntry(key: path, value: s) in _screens().entries) {
      if (!_mapWidget.hasMatch(s)) continue;
      final n = handPlacedIn(s);
      if (n > 0) now[path] = n;
    }
    final problems = <String>[
      for (final MapEntry(:key, :value) in now.entries)
        if ((_handPlaced[key] ?? 0) < value)
          '$key places $value bottom control(s) by hand (allowed '
              '${_handPlaced[key] ?? 0}): put map controls in MapFirstPage\'s '
              'controls / footer and bottom content in its panel or sheet',
      for (final MapEntry(:key, :value) in _handPlaced.entries)
        if ((now[key] ?? 0) < value)
          '$key is down to ${now[key] ?? 0}: lower _handPlaced to match',
    ];
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('a migrated map screen builds MapFirstPage and reads no inset itself',
      () {
    final screens = _screens();
    final problems = <String>[
      for (final path in _migrated)
        if (screens[path] case final s?) ...[
          if (!s.contains('MapFirstPage(') && !s.contains('MapBrowsePage('))
            '$path no longer builds MapFirstPage',
          for (final m in _ownInset.allMatches(s))
            '$path reads an inset itself (${m.group(0)}); MapFirstPage owns it',
        ] else
          '$path is gone: drop it from _migrated',
    ];
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('no labelled button floats over a map (rule 3)', () {
    final now = <String, int>{
      for (final MapEntry(key: path, value: s) in _lib().entries)
        if (labelledOverMapIn(s) case final n when n > 0) path: n,
    };
    final problems = _shrinkOnly(
      _labelledOverMap,
      now,
      "labelled button(s) in a map page's controls, footer or overlays: "
          'make it a round MapRoundButton in controls (Whole course), an '
          "app-bar overflow action, or the sheet's content",
    );
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('every template map page leaves the system bars to the template '
      '(rule 1)', () {
    final screens = _screens();
    final problems = <String>[
      ..._shrinkOnly(
        _readsInset,
        {
          for (final MapEntry(key: path, value: s) in screens.entries)
            if (_pageCall.hasMatch(s) && _ownInset.allMatches(s).isNotEmpty)
              path: _ownInset.allMatches(s).length,
        },
        'system-inset read(s) beside the map template, which owns the inset',
      ),
      for (final MapEntry(key: path, value: s) in screens.entries)
        if (_pageCall.hasMatch(s) && s.contains('DraggableScrollableSheet('))
          '$path builds its own DraggableScrollableSheet: use MapFirstSheet, '
              'which clears the nav bar',
    ];
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('every control stack takes the one seat (rule 7)', () {
    final now = <String, int>{
      for (final MapEntry(key: path, value: s) in _lib().entries)
        if (unseatedIn(s) case final n when n > 0) path: n,
    };
    final problems = _shrinkOnly(
      _unseated,
      now,
      "MapRoundButton(s) seated by hand: pass them to MapFirstPage's "
          'controls, or seat the stack with MapControlSeat and '
          'MapChromeInsets',
    );
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test("Explore's picked card has at most two buttons, one filled, for "
      'every kind of item (rules 4 and 6)', () {
    final arms = cardActionsIn(
        _stripComments(
            File('lib/screens/explore_screen.dart').readAsStringSync()),
        '_card');
    expect(arms.length, greaterThanOrEqualTo(6),
        reason: 'the card builds one action list per kind of item');
    for (final (buttons, filled) in arms) {
      expect(buttons, inInclusiveRange(1, 2),
          reason: 'a picked card has at most two buttons; a third action '
              "goes behind the card's title or in the page it opens");
      expect(filled, 1, reason: 'one filled primary button on the card');
    }
    const card = 'Widget _card(L l, Item item) {\n'
        '  final actions = switch (item) {\n'
        '    A() => [FilledButton.icon(a), IconButton(b)],\n'
        '    B() => [FilledButton(a), FilledButton.tonal(b), '
        'OutlinedButton(c)],\n'
        '  };\n  return Card(actions: actions);\n}\n';
    expect(cardActionsIn(card, '_card'), [(2, 1), (3, 1)]);
    expect(cardActionsIn(card, '_other'), isEmpty);
  });

  test("a map page's panel fills at most one button (rule 6)", () {
    final problems = <String>[
      for (final MapEntry(key: path, value: s) in _lib().entries)
        for (final filled in panelFilledIn(s))
          if (filled > 1)
            "$path fills $filled buttons in a map page's panel: one is the "
                'primary, the rest are outlined or text',
    ];
    expect(problems, isEmpty, reason: problems.join('\n'));
    const page = 'MapFirstPage(map: m, panel: _panel(l), '
        'sheet: Column(children: [FilledButton(a), FilledButton(b)]))\n'
        'Widget _panel(L l) {\n  return Row(children: [FilledButton.icon(r), '
        'FilledButton(s), FilledButton.tonal(t), OutlinedButton(d)]);\n}\n';
    expect(panelFilledIn(page), [2]);
    expect(panelFilledIn('MapFirstPage(map: m, panel: FilledButton(a))'), [1]);
    expect(panelFilledIn('MapFirstPage(map: m, sheet: FilledButton(a))'),
        isEmpty);
  });

  test("a map page's app bar holds no labelled button (rule 5)", () {
    final now = <String, int>{};
    final unread = <String>[];
    for (final MapEntry(key: path, value: s) in _lib().entries) {
      final bars = labelledInBarIn(s);
      if (bars.contains(null)) unread.add(path);
      final n = bars.nonNulls.fold(0, (a, b) => a + b);
      if (n > 0) now[path] = n;
    }
    expect(unread, isEmpty,
        reason: 'write the AppBar in the page call or in a local of the same '
            'file, where this guard can read it');
    final problems = _shrinkOnly(
      {for (final e in _labelledInBar.entries) e.key: e.value.count},
      now,
      "labelled button(s) in a map page's app bar: a page action is an "
          "AppBarAction (an icon or an overflow row) and an editor's Save is "
          "the panel's filled button",
    );
    expect(problems, isEmpty, reason: problems.join('\n'));
    for (final e in _labelledInBar.entries) {
      expect(e.value.why.trim(), isNotEmpty, reason: '${e.key} says why');
    }
    expect(
        labelledInBarIn('MapFirstPage(appBar: AppBar(title: MapBarTitle(t), '
            'actions: [AppBarActions(actions: [AppBarAction(icon: i)]), '
            'TextButton(onPressed: _save, child: Text(s))]), map: m)'),
        [1]);
    expect(
        labelledInBarIn('final bar = AppBar(actions: [_save(l)]);\n'
            'return MapFirstPage(appBar: bar, map: m, '
            'panel: FilledButton(a));\n'
            'Widget _save(L l) {\n  return OutlinedButton.icon(a);\n}\n'),
        [1]);
    expect(
        labelledInBarIn('MapFirstPage(appBar: AppBar(title: MapBarTitle(t), '
            'actions: [IconButton(a), AppMenuButton(actions: x)]), map: m, '
            'panel: TextButton(b))'),
        [0]);
    expect(labelledInBarIn('MapFirstPage(appBar: widget.bar, map: m)'), [null]);
    expect(labelledInBarIn('MapBrowsePage(map: m, sheet: s)'), isEmpty);
  });

  test('the app bar reader fails a bar it cannot read and follows a local',
      () {
    expect(
        labelledInBarIn('MapFirstPage(appBar: TrailAppBar(title: t, '
            'actions: [TextButton(onPressed: _save, child: Text(s))]), '
            'map: m)'),
        [null]);
    expect(
        labelledInBarIn('MapFirstPage(appBar: PreferredSize(child: '
            'AppBar(title: t)), map: m)'),
        [null]);
    expect(
        labelledInBarIn('final save = TextButton(onPressed: _save, '
            'child: Text(s));\n'
            'return MapFirstPage(appBar: AppBar(title: MapBarTitle(t), '
            'actions: [save]), map: m);\n'),
        [1]);
    expect(
        labelledInBarIn('final actions = [_save(l)];\n'
            'final bar = AppBar(title: MapBarTitle(t), actions: actions);\n'
            'return MapFirstPage(appBar: bar, map: m);\n'
            'Widget _save(L l) => FilledButton(a);\n'),
        [1]);
    expect(
        labelledInBarIn('final l10n = AppLocalizations.of(context);\n'
            'final more = AppBarAction(icon: i);\n'
            'return MapFirstPage(appBar: AppBar(title: '
            'MapBarTitle(l10n.title), actions: [AppBarActions(actions: '
            '[more])]), map: m, panel: TextButton(b));\n'),
        [0]);
  });

  test('the rule scanners see what they are meant to', () {
    const page = 'MapFirstPage(map: m, controls: [MapRoundButton(a), '
        'MapRoundButton(b)], footer: Align(child: FilledButton.tonalIcon(x)), '
        'sheet: s)';
    expect(labelledOverMapIn(page), 1);
    expect(unseatedIn(page), 0);
    expect(labelledOverMapIn('MapFirstPage(map: m, footer: _whole(l))\n'
        'Widget _whole(L l) => OutlinedButton(onPressed: f);'), 1);
    expect(labelledOverMapIn('MapFirstPage(map: m, sheet: TextButton(x))'), 0);
    expect(unseatedIn('Stack(children: [MapRoundButton(a)])'), 1);
    expect(
        unseatedIn('Padding(padding: MapControlSeat.end, '
            'child: MapRoundButton(a))'),
        0);
  });

  test('rule 2: a map page is named in its app bar', () {
    final missing = <String>[];
    final stale = {..._barWithoutTitle.keys};
    for (final MapEntry(key: path, value: s) in _screens().entries) {
      if (!RegExp(r'\bMapFirstPage\(').hasMatch(s)) continue;
      if (s.contains('MapBarTitle(')) continue;
      if (!stale.remove(path)) missing.add(path);
    }
    expect(missing, isEmpty,
        reason: 'title the AppBar with MapBarTitle: a map never scrolls a '
            'heading away');
    expect(stale, isEmpty, reason: 'drop the exemption');
  });

  test('the counter sees each placement it is meant to', () {
    expect(handPlacedIn('Positioned(left: 0, bottom: 0, child: x)'), 1);
    expect(handPlacedIn('Positioned(top: 12, child: f(bottom: 3))'), 1);
    expect(handPlacedIn('Positioned(top: 12, left: 12, child: x)'), 0);
    expect(handPlacedIn('Scaffold(floatingActionButton: fab)'), 1);
    expect(handPlacedIn('Align(alignment: AlignmentDirectional.bottomEnd)'), 1);
    expect(
        handPlacedIn('Positioned(top: 8, bottom: 0, '
            'child: Align(alignment: Alignment.bottomCenter, child: x))'),
        1);
    expect(
        handPlacedIn('Positioned(top: 8, left: 0, '
            'child: Align(alignment: Alignment.bottomCenter, child: x))'),
        1);
  });
}
