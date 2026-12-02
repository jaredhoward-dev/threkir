import 'package:core_models/core_models.dart' show PlanWorkoutRow;
import 'package:flutter/material.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/l10n/sentence_join.dart';
import '../lib/widgets/plan_workout_status_style.dart';
import '../lib/widgets/verified_effort_badge.dart';

/// Two localised pieces are joined by the locale's own template, never a
/// literal ": " or ". " (decisions § 2714). Web twin: the common.labelValue /
/// common.sentencePair cases in park_labels.test.ts, slot_parts.test.ts and
/// plan_workout_view.test.ts.
void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final ja = lookupAppLocalizations(const Locale('ja'));
  final fr = lookupAppLocalizations(const Locale('fr'));

  test('the templates carry each locale\'s own separator', () {
    expect(en.commonLabelValue('Time', '12:00'), 'Time: 12:00');
    expect(ja.commonLabelValue('時間', '12:00'), '時間：12:00');
    expect(fr.commonLabelValue('Temps', '12:00'), 'Temps : 12:00');
    expect(en.commonSentencePair('Verified', 'Recorded live.'),
        'Verified. Recorded live.');
    expect(ja.commonSentencePair('認証済み', '記録しました。'), '認証済み。記録しました。');
  });

  test('a first sentence that brings its own full stop gets no second', () {
    expect(en.commonSentencePair(withoutFinalStop('Course removed.'), 'Undo.'),
        'Course removed. Undo.');
    expect(en.commonSentencePair(withoutFinalStop('Comment removed'), 'Undo.'),
        'Comment removed. Undo.');
    expect(ja.commonSentencePair(withoutFinalStop('削除しました。'), '元に戻せます。'),
        '削除しました。元に戻せます。');
    expect(withoutFinalStop('Remove it?'), 'Remove it?');
  });

  test('the verified-time badge names itself through the sentence template',
      () {
    expect(verifiedEffortLabel(en),
        'Verified. Recorded live on the app or a watch');
    final label = verifiedEffortLabel(ja);
    expect(label,
        '${ja.parkCourseVerifiedBadge}。${ja.parkCourseVerifiedHint}');
    expect(label, isNot(contains('. ')));
  });

  test('a plan workout\'s accessible name joins its day by the template', () {
    final wo = PlanWorkoutRow(
      id: 'wo1',
      weekId: 'wk1',
      scheduledDate: DateTime(2026, 10, 13),
      kind: 'tempo',
      manuallyCompleted: false,
    );
    expect(
      planWorkoutSemanticsLabel(en, wo, '2026-10-01',
          day: 'Tue 13 Oct', kind: 'Tempo', distance: '8.0 km'),
      'Tue 13 Oct: Tempo, 8.0 km',
    );
    expect(
      planWorkoutSemanticsLabel(ja, wo, '2026-10-01',
          day: '10月13日', kind: 'テンポ'),
      startsWith('10月13日：テンポ'),
    );
  });
}
