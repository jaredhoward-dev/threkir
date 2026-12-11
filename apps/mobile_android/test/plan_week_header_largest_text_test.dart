// ignore_for_file: avoid_relative_lib_imports
import 'package:core_models/core_models.dart' hide Route;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/screens/plan_detail_screen.dart';
import '../lib/social_service.dart';
import '../lib/training_service.dart';
import '../lib/widgets/loading_skeletons.dart';
import 'pump_until.dart';
import 'worst_case_layout.dart';

const _owner = 'owner-uuid';
const _weekCount = 12;

final DateTime _today = DateTime(2026, 3, 11);

DateTime get _monday =>
    _today.subtract(Duration(days: _today.weekday - DateTime.monday));

String _phaseOf(int week) => switch (week) {
      0 => 'base',
      2 => 'peak',
      3 => 'race',
      4 => 'graduation',
      const (_weekCount - 1) => 'taper',
      _ => 'build',
    };

class _FakeTraining extends TrainingService {
  @override
  Future<
      ({
        TrainingPlanRow? plan,
        List<PlanWeekRow> weeks,
        List<PlanWorkoutRow> workouts,
      })> fetchPlan(String id) async => (
        plan: TrainingPlanRow(
          id: 'plan-1',
          userId: _owner,
          name: 'Spring Half',
          goalEvent: 'distance_half',
          goalDistanceM: 21097.5,
          startDate: _monday,
          endDate: _monday.add(const Duration(days: _weekCount * 7 - 1)),
          daysPerWeek: 4,
          status: 'active',
          source: 'generated',
          rules: const [],
          isTemplate: false,
          isPublicTemplate: false,
        ),
        weeks: [
          for (var i = 0; i < _weekCount; i++)
            PlanWeekRow(
              id: 'w$i',
              planId: 'plan-1',
              weekIndex: i,
              phase: _phaseOf(i),
              targetVolumeM: 100000.0 + i * 1000,
            ),
        ],
        workouts: [
          for (var i = 0; i < _weekCount; i++)
            PlanWorkoutRow(
              id: 'wo-$i',
              weekId: 'w$i',
              scheduledDate: _monday.add(Duration(days: i * 7 + 2)),
              kind: 'easy',
              targetDistanceM: 8000,
              manuallyCompleted: false,
            ),
        ],
      );
}

class _FakeSocial extends SocialService {
  @override
  Future<List<RecentRunRow>> fetchRecentRuns({int limit = 20}) async =>
      const [];
}

/// Issue #1594 TO-9: is a week card's BASE / BUILD / TAPER label visible at
/// the largest text size? The real plan page as its owner sees it (the
/// week's distance and its menu share the heading row), twelve weeks so the
/// longest week number is on screen, every phase, at 2x text.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final phone in const [Size(360, 800), kWorstCasePhone]) {
    final width = phone.width.toInt();
    for (final locale in kWorstCaseLocales) {
      testWidgets(
          'each week card shows its whole phase label at 2x on $width dp '
          '[${locale.toLanguageTag()}]', (tester) async {
        useWorstCasePhone(tester);
        tester.view.physicalSize = phone;
        final l10n = l10nFor(locale);
        await tester.pumpWidget(worstCaseApp(
          locale: locale,
          home: PlanDetailScreen(
            training: _FakeTraining(),
            planId: 'plan-1',
            social: _FakeSocial(),
            viewerIdOverride: _owner,
            now: () => _today,
          ),
        ));
        await pumpUntil(
          tester,
          () => !tester.any(find.byType(SectionedDetailSkeleton)),
          describe: 'the plan fetch to replace the full-body loader',
        );
        await tester.pump();

        final list = primaryScrollable();
        final section = find.text(l10n.planDetailSectionWeeksTitle);
        await tester.scrollUntilVisible(section, 200, scrollable: list);
        await tester.ensureVisible(section);
        await tester.pump();
        await tester.tap(section);
        await tester.pump();
        expectNoOverflow(tester, 'opening the week list');

        final labels = {
          0: l10n.planPhaseBase,
          1: l10n.planPhaseBuild,
          2: l10n.planPhasePeak,
          3: l10n.planPhaseRace,
          4: l10n.planPhaseGraduation,
          _weekCount - 1: l10n.planPhaseTaper,
        };
        for (final MapEntry(key: week, value: label) in labels.entries) {
          final where = 'week ${week + 1} at 2x on $width dp';
          final phase = find.byKey(ValueKey('planDetailWeekPhase-$week'));
          await tester.scrollUntilVisible(phase, 200, scrollable: list);
          await tester.ensureVisible(phase);
          await tester.pump();
          expectNoOverflow(tester, where);

          expect(tester.widget<Text>(phase).data, label.toUpperCase());
          final paragraph = tester.renderObject<RenderParagraph>(phase);
          expect(paragraph.didExceedMaxLines, isFalse,
              reason: 'the phase label is cut short in $where');

          final r = tester.getRect(phase);
          final card =
              tester.getRect(find.byKey(ValueKey('planDetailWeek-$week')));
          expect(r.width, greaterThan(0), reason: where);
          expect(r.height, greaterThan(0), reason: where);
          expect(r.left, greaterThanOrEqualTo(card.left), reason: where);
          expect(r.right, lessThanOrEqualTo(card.right), reason: where);
          expect(r.top, greaterThanOrEqualTo(card.top), reason: where);
          expect(r.bottom, lessThanOrEqualTo(card.bottom), reason: where);
          expect(r.left, greaterThanOrEqualTo(0), reason: where);
          expect(r.right, lessThanOrEqualTo(phone.width), reason: where);
          expect(phase.hitTestable(), findsOneWidget,
              reason: 'the phase label is covered or clipped in $where');

          final volume = tester
              .getRect(find.byKey(ValueKey('planDetailWeekVolume-$week')));
          expect(volume.width, greaterThan(0), reason: where);
          expect(volume.left, greaterThanOrEqualTo(card.left), reason: where);
          expect(volume.right, lessThanOrEqualTo(card.right), reason: where);
          expect(volume.overlaps(r), isFalse,
              reason: 'the distance sits on the phase label in $where');

          final menu = find.byKey(ValueKey('planDetailWeekMenu-$week'));
          await tester.ensureVisible(menu);
          await tester.pump();
          expect(menu.hitTestable(), findsOneWidget,
              reason: 'the week menu is pushed out in $where');
          final m = tester.getRect(menu);
          expect(m.width, greaterThanOrEqualTo(48), reason: where);
          expect(m.height, greaterThanOrEqualTo(48), reason: where);
          expect(m.right, lessThanOrEqualTo(tester
              .getRect(find.byKey(ValueKey('planDetailWeek-$week')))
              .right), reason: where);
        }
      });
    }
  }
}
