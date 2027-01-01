// ignore_for_file: avoid_relative_lib_imports
import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' hide Route;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/l10n/gen/app_localizations_de.dart';
import '../lib/widgets/board_flag_dialog.dart';
import '../lib/widgets/park_course_fix_dialogs.dart';
import '../lib/widgets/park_course_report_sheet.dart';
import '../lib/widgets/plan_details_sheet.dart';
import 'app_font.dart';
import 'prompt_whole.dart';

/// An outlined field draws its `labelText` on one line, so an instruction or a
/// question there loses its end on a small phone at large text. It goes above
/// the field in a ui_kit `PromptedField`, where it wraps.
final _de = AppLocalizationsDe();

final _sites = <String, (void Function(BuildContext), String)>{
  'the park course report': (
    (c) => showParkCourseReportSheet(c,
        api: ApiClient(), courseId: 'c1', courseName: 'Swift Creek'),
    _de.parkCourseReportNotesLabel,
  ),
  'the board flag': (
    (c) => showBoardFlagDialog(c,
        runnerName: 'Ada', timeLabel: '5:00', submit: (_) async {}),
    _de.boardFlagNoteLabel,
  ),
  'the appeal of a park course time': (
    (c) => showParkCourseAppealDialog(c,
        label: 'Lake Loop · 21:42', submit: (_) async {}),
    _de.runDetailParkCourseAppealNoteLabel,
  ),
  'the plan details': (
    (c) => showPlanDetailsSheet(c, _plan),
    _de.planDetailRulesLabel,
  ),
};

final _plan = TrainingPlanRow(
  id: 'plan-1',
  userId: 'user-a',
  name: 'Spring Half',
  goalEvent: 'distance_half',
  goalDistanceM: 21097.5,
  startDate: DateTime(2026, 3, 9),
  endDate: DateTime(2026, 3, 22),
  daysPerWeek: 4,
  status: 'active',
  source: 'generated',
  rules: const [],
  isTemplate: false,
  isPublicTemplate: false,
);

void main() {
  setUpAll(loadAppFont);

  for (final MapEntry(key: name, value: (open, prompt)) in _sites.entries) {
    for (final scale in kPromptTextScales) {
      testWidgets('$name shows its whole instruction in German at ${scale}x',
          (tester) async {
        useSmallPhone(tester, scale);
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.light,
          locale: const Locale('de'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => open(context),
                child: const Text('open'),
              ),
            ),
          ),
        ));
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expectPromptWhole(tester, prompt);
      });
    }
  }

  test('no field has an instruction or a question as its labelText', () {
    final english = (jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync())
        as Map<String, dynamic>);
    final bad = <String>{};
    var read = 0;
    for (final f in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart') && !f.path.contains('/l10n/'))) {
      for (final label in RegExp(r'labelText:([^,;]*)')
          .allMatches(f.readAsStringSync())) {
        for (final name
            in RegExp(r'\.\s*(\w+)').allMatches(label.group(1)!)) {
          final key = name.group(1)!;
          final words = english[key];
          if (words is! String) continue;
          read++;
          if (_isPrompt(words) && !_judged.containsKey(key)) {
            bad.add('${f.path}: $key');
          }
        }
      }
    }
    expect(bad, isEmpty,
        reason: 'put it above the field with PromptedField:\n'
            '${bad.join('\n')}');
    expect(read, greaterThan(100), reason: 'the scan lost its fields');
  });

  test('the scan tells an instruction from a name', () {
    for (final s in [
      'Type "{word}" to confirm',
      'What looks wrong?',
      'Plan rules, one per line',
      'Days to shift (negative moves earlier)',
    ]) {
      expect(_isPrompt(s), isTrue, reason: s);
    }
    for (final s in [
      'Caption (optional)',
      'Target pace (mm:ss /{unit})',
      'Race distance ({unit})',
      'Distance along route',
      'Pace (per {unit})',
      'Type',
    ]) {
      expect(_isPrompt(s), isFalse, reason: s);
    }
  });
}

/// Prompts left as a label, with why.
const _judged = <String, String>{
  'planNewAiTitle': 'the same words are the heading above it',
  'seasonPlanDescribeTitle': 'the same words are the heading above it',
};

bool _isPrompt(String s) =>
    s.endsWith('?') ||
    s.contains('"') ||
    s.contains(', ') ||
    RegExp(r'^(?:Describe|Enter|Choose|Stop|Tell)\b').hasMatch(s) ||
    RegExp(r'\((?!optional\b)[^)]*[a-z] [^)]*\)').hasMatch(
        s.replaceAll(RegExp(r'\([^)]*\{unit\}\)'), ''));
