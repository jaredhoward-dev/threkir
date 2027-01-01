import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every field has a visible label that stays when it is filled in
/// (conventions § Every field has a visible label, decisions § 3379). A hint
/// is gone once the runner types, and a `Semantics(label:)` names the field
/// for a screen reader only.
///
/// A field in `lib/` passes when its `InputDecoration` has a `labelText:` or a
/// `label:`, when it takes its decoration from a ui_kit `NamedField`, or when a
/// `Text` or `SectionHeader` sits directly above it. Any other is in [_judged],
/// with why it needs neither.
void main() {
  test('every field shows a label that outlives its hint', () {
    final found = _unlabelled();
    final bad = [
      for (final e in found.entries)
        if (!_judged.containsKey(e.key)) '${e.key} (line ${e.value.join(', ')})',
    ];
    expect(bad, isEmpty,
        reason: 'give each a labelText (keep an example in hintText), or a '
            'Text above it:\n${bad.join('\n')}');
  });

  test('every judged field is still there and still needs judging', () {
    final found = _unlabelled();
    for (final MapEntry(:key, value: (count, _)) in _judged.entries) {
      expect(found[key]?.length, count,
          reason: '$key moved, gained a label, or has a new neighbour');
    }
  });

  test('the scan sees the fields it is about', () {
    var fields = 0;
    for (final (_, src) in _sources()) {
      fields += _field.allMatches(src).length;
    }
    expect(fields, greaterThan(150));
  });

  test('the scan tells a label from a hint', () {
    List<String> scan(String src) => [
          for (final m in _field.allMatches(src))
            if (!_labelled(src, m)) _name(_span(src, m.end - 1)),
        ];
    expect(scan('TextField(controller: a, decoration: '
        'InputDecoration(hintText: l10n.x))'), ['a']);
    expect(scan('TextField(controller: a)'), ['a']);
    expect(scan('TextField(controller: a, decoration: '
        'InputDecoration(labelText: l10n.x))'), isEmpty);
    expect(
        scan('TextField(controller: a, decoration: InputDecoration('
            'suffixIcon: Tip(label: l10n.x)))'),
        ['a'],
        reason: 'a label inside the decoration is not the field\'s');
    expect(
        scan('InputDecoration deco() => InputDecoration(hintText: l10n.x);\n'
            'TextField(controller: a, decoration: deco())'),
        ['a']);
    expect(
        scan('InputDecoration deco() => InputDecoration(labelText: l10n.x);\n'
            'TextField(controller: a, decoration: deco())'),
        isEmpty);
    expect(
        scan('Text(l10n.x),\nconst SizedBox(height: 8),\n'
            'TextField(controller: a)'),
        isEmpty);
    expect(
        scan('Text(l10n.x),\nconst SizedBox(height: 8),\n'
            '// semantics-children: why\n'
            'Semantics(\nlabel: l10n.x,\nchild: TextField(controller: a))'),
        isEmpty);
    expect(
        scan('Semantics(label: l10n.x, child: TextField(controller: a))'),
        ['a']);
    expect(scan('Text(l10n.x),\nTile(),\nTextField(controller: a)'), ['a']);
    expect(
        scan('PromptedField(\nprompt: l10n.x(y),\n'
            'field: TextField(controller: a))'),
        isEmpty);
    expect(
        scan('NamedField(\nlabel: l10n.x(y),\n'
            'decoration: InputDecoration(hintText: l10n.z),\n'
            'builder: (decoration) => '
            'TextField(controller: a, decoration: decoration))'),
        isEmpty);
    expect(
        scan('NamedField(\nlabel: l10n.x,\nbuilder: (decoration) => '
            'TextField(controller: a))'),
        ['a'],
        reason: 'the field drops the decoration that holds its label');
  });
}

const _search = 'a search box: the icon and the results say what it is';
const _composer = 'a one-box composer whose send button says what it is';

/// Fields with no label of their own, keyed `<path in lib/>::<controller, or
/// value for a dropdown>`, with how many share the key. A row here is a claim
/// that a sighted runner can still tell what a filled-in field is.
const _judged = <String, (int, String)>{
  'screens/help_screen.dart::_query': (1, _search),
  'screens/nearby_area_screen.dart::_searchCtl': (1, _search),
  'screens/plan_library_screen.dart::_searchCtrl': (1, _search),
  'screens/privacy_zones_screen.dart::_searchCtl': (1, _search),
  'screens/routine_public_library_screen.dart::(unnamed)': (1, _search),
  'widgets/exercise_catalogue_picker.dart::_search': (1, _search),
  'screens/club_detail_screen.dart::_postCtrl': (1, _composer),
  'screens/club_detail_screen.dart::_replyCtrl': (1, _composer),
  'widgets/chat_composer.dart::controller': (1, _composer),
  'widgets/run_social_section.dart::controller': (1, _composer),
  'screens/route_detail_screen.dart::_controller': (
    1,
    'adds one tag to the chips beside it and empties again',
  ),
  'screens/add_run_screen.dart::ctl': (1, _durationBox),
  'screens/run_detail_screen.dart::ctl': (1, _durationBox),
  'screens/devices_screen.dart::ctrl': (1, _dialogTitle),
  'screens/settings_preferences_screen.dart::controller': (2, _dialogTitle),
  'screens/routine_detail_screen.dart::_publishingTo.isEmpty': (
    1,
    'the line above its row says what the club is picked for',
  ),
  'screens/settings_safety_screen.dart::_overdueMinutes': (
    1,
    'the subtitle of a ListTile whose title names it',
  ),
  'widgets/exercise_catalogue_picker.dart::_category': (1, _besideLabel),
  'widgets/goal_editor_sheet.dart::controller': (1, _besideLabel),
  'screens/runs_screen.dart::_viewMonth.month': (1, _calendarPart),
  'screens/runs_screen.dart::_viewMonth.year': (1, _calendarPart),
  'widgets/segments_panel.dart::value': (
    1,
    'a leaderboard filter that always shows its choice in words',
  ),
};

const _dialogTitle = 'the only field of a dialog whose title names it';
const _durationBox = 'one of three boxes under a visible "Duration", each with '
    'its unit after the value';
const _besideLabel = 'its name is a Text beside it, in the same row';
const _calendarPart = 'a month or a year of the calendar under it';

final _field = RegExp(
    r'\b(?:TextField|TextFormField|DropdownButtonFormField|DropdownButton|DropdownMenu)'
    r'(?:<[^>(]*>)?\(');

final _comment = RegExp(r'^[ \t]*//.*$', multiLine: true);

Iterable<(String, String)> _sources() sync* {
  final files = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart') && !f.path.contains('/l10n/'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final f in files) {
    yield (
      f.path.substring('lib/'.length),
      f.readAsStringSync().replaceAll(_comment, ''),
    );
  }
}

Map<String, List<int>> _unlabelled() {
  final found = <String, List<int>>{};
  for (final (path, src) in _sources()) {
    for (final m in _field.allMatches(src)) {
      if (_labelled(src, m)) continue;
      final line = '\n'.allMatches(src.substring(0, m.start)).length + 1;
      (found['$path::${_name(_span(src, m.end - 1))}'] ??= []).add(line);
    }
  }
  return found;
}

bool _labelled(String src, Match field) {
  final args = _args(_span(src, field.end - 1));
  var decoration = args['decoration'];
  final built = RegExp(r'^(\w+)\(').firstMatch(decoration ?? '')?.group(1);
  if (built != null && built != 'InputDecoration') {
    final at = src.indexOf('InputDecoration $built(');
    final body = at < 0 ? -1 : src.indexOf('InputDecoration(', at);
    decoration = body < 0 ? null : src.substring(body);
  }
  if (decoration != null) {
    final open = decoration.indexOf('InputDecoration(');
    if (open >= 0) {
      final own = _args(
          _span(decoration, open + 'InputDecoration'.length));
      if (own.containsKey('labelText') || own.containsKey('label')) return true;
    }
  }
  final before = src.substring(0, field.start);
  if (decoration == 'decoration' &&
      RegExp(r'\bNamedField\(\s*label: [^;]*,\s*builder: \(decoration\) => $')
          .hasMatch(before)) {
    return true;
  }
  return _labelAbove(before);
}

/// Whether [before], the source up to a field, ends with a `Text` or a
/// `SectionHeader` and the gap under it, once the wrappers that draw nothing
/// are taken off.
bool _labelAbove(String before) {
  if (RegExp(r'\bPromptedField\(\s*prompt: [^;]*,\s*field: $').hasMatch(before)) {
    return true;
  }
  final s = before.replaceAll(_comment, '').replaceFirst(
      RegExp(r'\b(?:Semantics\((?:\s*\w+: [\w.()]+,)*\s*child:'
          r'|FieldColumn\(\s*children: \[)\s*$'),
      '');
  final gap = RegExp(r',\s*const SizedBox\(height: [\w.]+\),\s*$').firstMatch(s);
  if (gap == null || s[gap.start - 1] != ')') return false;
  var depth = 0;
  for (var i = gap.start - 1; i >= 0; i--) {
    if (s[i] == ')') depth++;
    if (s[i] == '(' && --depth == 0) {
      return RegExp(r'\b(?:Text|SectionHeader)$').hasMatch(s.substring(0, i));
    }
  }
  return false;
}

String _name(String call) {
  final args = _args(call);
  final source = args['controller'] ?? args['value'] ?? args['initialValue'];
  return RegExp(r'^[\w.]+').stringMatch(source ?? '') ?? '(unnamed)';
}

/// The named arguments of a call, its own only: a nested call's are inside
/// their argument's text.
Map<String, String> _args(String call) {
  final out = <String, String>{};
  var depth = 0;
  var from = 1;
  void take(int end) {
    final m = RegExp(r'^\s*(?://.*\n\s*)*(\w+):\s*([\s\S]*)$')
        .firstMatch(call.substring(from, end));
    if (m != null) {
      out[m.group(1)!] =
          m.group(2)!.trim().replaceFirst(RegExp(r'^const\s+'), '');
    }
  }

  for (var i = 0; i < call.length; i++) {
    final c = call[i];
    if ('([{'.contains(c)) depth++;
    if (')]}'.contains(c) && --depth == 0) take(i);
    if (c == ',' && depth == 1) {
      take(i);
      from = i + 1;
    }
  }
  return out;
}

String _span(String src, int open) {
  var depth = 0;
  for (var i = open; i < src.length; i++) {
    if (src[i] == '(') depth++;
    if (src[i] == ')' && --depth == 0) return src.substring(open, i + 1);
  }
  return src.substring(open);
}
