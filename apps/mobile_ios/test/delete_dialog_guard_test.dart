// ignore_for_file: avoid_relative_lib_imports
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/confirm_destructive.dart';
import 'worst_case_layout.dart';

/// Every delete is asked for through `lib/widgets/confirm_destructive.dart`
/// (decisions § 3226). A plain `AlertDialog` does not scroll, so on a narrow
/// phone at a large text size its body is cut off, and that body says what is
/// about to be lost.
///
/// A dialog counts as a delete when one of its buttons is drawn as dangerous
/// or labelled with a destroying verb. One with more than a yes and a no (a
/// field, a third way out) may build its own, and must scroll.
///
/// Every other `AlertDialog` must scroll too, whatever it asks (decisions
/// § 3371): a question the runner cannot read to its end is cut off whether or
/// not it deletes anything. Only `scrollable: true` counts. A
/// `SingleChildScrollView` in `content:` gets what the title and the buttons
/// leave, which at 2x text can be nothing. A picker is an `OptionDialog`, never
/// a `SimpleDialog` (decisions § 3379).
void main() {
  Iterable<(String, String)> dialogs() sync* {
    for (final f in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      if (f.path.contains('/l10n/') ||
          f.path.endsWith('widgets/confirm_destructive.dart') ||
          f.path.endsWith('widgets/destructive_alert_dialog.dart')) {
        continue;
      }
      final src = f.readAsStringSync();
      for (final m in RegExp(r'\b(?:Destructive)?AlertDialog\(').allMatches(src)) {
        final line = '\n'.allMatches(src.substring(0, m.start)).length + 1;
        yield ('${f.path}:$line', _span(src, m.end - 1));
      }
    }
  }

  test('no delete dialog is built as a plain AlertDialog', () {
    final bad = [
      for (final (at, src) in dialogs())
        if (_problem(src) case final why?) '$at $why',
    ];
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  // In light the accent's type and the error red are nearly one colour, so a
  // Cancel in the accent beside a Delete in red reads as two red answers.
  // DestructiveAlertDialog gives every other button the ordinary text colour.
  test('a dialog with a button in the error colour is a DestructiveAlertDialog',
      () {
    final plain = <String>[];
    var marked = 0;
    for (final f in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      final src = f.readAsStringSync();
      for (final m
          in RegExp(r'\b(Destructive)?AlertDialog\(').allMatches(src)) {
        if (!_hasRedButton(_span(src, m.end - 1))) continue;
        if (m.group(1) != null) {
          marked++;
        } else {
          plain.add(f.path);
        }
      }
    }
    expect(plain, isEmpty,
        reason: 'use DestructiveAlertDialog '
            '(lib/widgets/destructive_alert_dialog.dart):\n${plain.join('\n')}');
    expect(marked, greaterThan(8), reason: 'the scan lost its dialogs');
  });

  test('the red-button scan reads buttons, not error text', () {
    expect(
        _hasRedButton('(actions: [TextButton(style: TextButton.styleFrom('
            'foregroundColor: Theme.of(c).colorScheme.error))])'),
        isTrue);
    expect(
        _hasRedButton('(content: OutlinedButton(style: OutlinedButton.styleFrom('
            'minimumSize: size, foregroundColor: Theme.of(c).colorScheme.error)))'),
        isTrue);
    expect(
        _hasRedButton('(content: Text(e, style: TextStyle('
            'color: Theme.of(c).colorScheme.error)), actions: [TextButton()])'),
        isFalse);
  });

  test('every AlertDialog can scroll its text', () {
    final all = dialogs().toList();
    expect(all.length, greaterThan(40), reason: 'the scan lost its dialogs');
    final bad = [
      for (final (at, src) in all)
        if (!_scrolls(src)) at,
    ];
    expect(bad, isEmpty,
        reason: 'add `scrollable: true`, and draw a list inside it as a '
            'Column:\n${bad.join('\n')}');
  });

  test('no picker is a SimpleDialog, whose title does not scroll', () {
    final bad = [
      for (final f in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart')))
        if (RegExp(r'\bSimpleDialog\(').hasMatch(f.readAsStringSync())) f.path,
    ];
    expect(bad, isEmpty,
        reason: 'use OptionDialog (lib/widgets/option_dialog.dart), whose '
            'title scrolls with its options:\n${bad.join('\n')}');
  });

  test('the scan finds a plain one, and passes the others', () {
    String dialog(String extra, String actions) =>
        'AlertDialog($extra title: Text(l10n.t), content: Text(l10n.b), '
        'actions: [$actions])';
    const no = 'TextButton(onPressed: () => Navigator.pop(c, false), '
        'child: Text(l10n.cancel))';
    const red = 'TextButton(onPressed: () => Navigator.pop(c, true), '
        'style: TextButton.styleFrom(foregroundColor: '
        'Theme.of(c).colorScheme.error), child: Text(l10n.go))';
    const verb = 'FilledButton(onPressed: () => Navigator.pop(c, true), '
        'child: Text(l10n.gearDelete))';
    const calm = 'FilledButton(onPressed: () => Navigator.pop(c, true), '
        'child: Text(l10n.save))';

    expect(_problem(dialog('', '$no, $red')), isNotNull);
    expect(_problem(dialog('', '$no, $verb')), isNotNull);
    expect(_problem(dialog('scrollable: true,', '$no, $red')), isNotNull,
        reason: 'a yes and a no belong to the shared dialog');
    expect(_problem(dialog('', '$no, $calm')), isNull);
    expect(_problem(dialog('', '$no, $calm, $red')), isNotNull);
    expect(_problem(dialog('scrollable: true,', '$no, $calm, $red')), isNull);

    expect(_scrolls(dialog('', '$no, $calm')), isFalse);
    expect(_scrolls(dialog('scrollable: true,', '$no, $calm')), isTrue);
    expect(_scrolls(dialog('scrollable: false,', '$no, $calm')), isFalse);
    expect(_scrolls('AlertDialog(content: SingleChildScrollView(child: x))'),
        isFalse);
  });

  test('the scan still sees the dialogs it is about', () {
    expect(dialogs().where((d) => _isDelete(d.$2)).length, greaterThan(4));
  });

  worstCaseTestWidgets('the shared dialog with the longest delete body',
      (tester, locale) async {
    final body = _longestBody(locale);
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => confirmDestructive(
            context,
            title: AppLocalizations.of(context).privacyZonesClearAllTitle,
            body: body,
            confirmLabel: AppLocalizations.of(context).privacyZonesClearAll,
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await expectDialogReadable(tester, body);
  });
}

final _danger =
    RegExp(r'colorScheme\.error\b|\)\.danger\b|\)\.onDanger\b');
final _verb = RegExp(
    r'\bText\(\s*_?l10n\.\w*(?:Delete|Remove|Discard|Erase|Unsend|Forget|Revoke|ClearConfirm|ClearAll)\w*');

String _actions(String dialog) {
  final at = dialog.indexOf(RegExp(r'\bactions:'));
  return at < 0 ? '' : dialog.substring(at);
}

/// A button in `actions:`, or one stacked in the content, drawn as dangerous.
bool _hasRedButton(String dialog) =>
    _danger.hasMatch(_actions(dialog)) ||
    RegExp(r'foregroundColor:[^,;]*(?:colorScheme\.error|\.danger)\b')
        .hasMatch(dialog);

bool _isDelete(String dialog) {
  final actions = _actions(dialog);
  return _danger.hasMatch(actions) || _verb.hasMatch(actions);
}

String? _problem(String dialog) {
  if (!_isDelete(dialog)) return null;
  final actions = _actions(dialog);
  final buttons = RegExp(r'\b(?:Text|Filled|Outlined|Elevated)Button(?:\.(?!styleFrom)\w+)?\(')
      .allMatches(actions)
      .length;
  final plainBody = RegExp(r'\bcontent:\s*(?:const\s+)?Text\(').hasMatch(dialog);
  if (buttons == 2 && plainBody && RegExp(r'\bfalse\)').hasMatch(actions)) {
    // Its safe answer is not "back out", which the shared dialog's always is.
    if (dialog.contains('l10n.runNoDistanceSaveTimeOnly')) return null;
    return 'use confirmDestructive';
  }
  return _scrolls(dialog) ? null : 'needs scrollable: true';
}

bool _scrolls(String dialog) => dialog.contains('scrollable: true');

String _span(String src, int open) {
  var depth = 0;
  for (var i = open; i < src.length; i++) {
    if (src[i] == '(') depth++;
    if (src[i] == ')' && --depth == 0) return src.substring(open, i + 1);
  }
  return src.substring(open);
}

/// The longest text any call passes as the shared dialog's body.
String _longestBody(Locale locale) {
  final tag = [locale.languageCode, ?locale.countryCode].join('_');
  final arb = jsonDecode(File('lib/l10n/app_$tag.arb').readAsStringSync())
      as Map<String, dynamic>;
  var longest = '';
  for (final f in Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart') && !f.path.contains('/l10n/'))) {
    final src = f.readAsStringSync();
    for (final m in RegExp(r'\bconfirmDestructive\(').allMatches(src)) {
      final call = _span(src, m.end - 1);
      final body = RegExp(r'\bbody:([\s\S]*?)(?:confirmLabel:|$)')
          .firstMatch(call)
          ?.group(1);
      for (final k in RegExp(r'\.(\w+)').allMatches(body ?? '')) {
        final text = arb[k.group(1)];
        if (text is String && text.length > longest.length) longest = text;
      }
    }
  }
  expect(longest.length, greaterThan(80));
  return longest;
}
