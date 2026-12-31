import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show ListCard;

import '../auth_error.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../plan_adjustment_view.dart';
import '../plan_adjustments_store.dart';
import '../plan_auto_adjust.dart';
import '../screens/help_screen.dart' show openGuide;
import '../training.dart' show fmtKm, parseIsoDate, workoutKindFromDb;
import '../training_labels.dart';
import 'pro_upsell_link.dart';
import 'top_banner.dart';

/// What the plan did to itself and why (issue #1753), with "Keep the original
/// week"; or, for a runner who is not Pro, one line saying what Pro would
/// have changed. Draws nothing, and takes no room, when there is neither.
/// The host shows it only to the plan's owner.
class PlanAdjustmentCard extends StatelessWidget {
  final PlanAdjustmentsController controller;

  /// Replaces the free runner's link to the Pro screen; a test seam.
  final VoidCallback? onSeePro;

  /// True when a coach assigned the plan and is still the runner's coach:
  /// the server tells that coach of each adjustment and lets them read it,
  /// and the card says so.
  final bool coachTold;

  const PlanAdjustmentCard({
    super.key,
    required this.controller,
    this.onSeePro,
    this.coachTold = false,
  });

  static String _why(AppLocalizations l10n, String trigger) =>
      switch (parseAutoAdjustTrigger(trigger)) {
        AutoAdjustTrigger.missedLongRun => l10n.planAdjustWhyMissedLongRun,
        AutoAdjustTrigger.missedDays => l10n.planAdjustWhyMissedDays,
        AutoAdjustTrigger.pauseReturn => l10n.planAdjustWhyPauseReturn,
        AutoAdjustTrigger.missedSession || null =>
          l10n.planAdjustWhyMissedSession,
      };

  static String _session(AppLocalizations l10n, AutoAdjustWorkoutState s) {
    final kind = workoutKindLabel(l10n, workoutKindFromDb(s.kind));
    final metres = s.targetDistanceM;
    return metres == null || metres <= 0 ? kind : '$kind ${fmtKm(metres)}';
  }

  static String _day(String iso, String tag) =>
      formatDowDateShort(parseIsoDate(iso), tag);

  /// One changed workout, before → after, in the runner's unit and locale.
  @visibleForTesting
  static String lineText(
      AppLocalizations l10n, PlanAdjustmentLine line, String tag) {
    final before = _session(l10n, line.before);
    final after = _session(l10n, line.after);
    final fromDay = _day(line.before.scheduledDate, tag);
    final toDay = _day(line.after.scheduledDate, tag);
    return switch (line.kind) {
      PlanAdjustmentLineKind.moved =>
        l10n.planAdjustLineMoved(before, fromDay, toDay),
      PlanAdjustmentLineKind.changed =>
        l10n.planAdjustLineChanged(fromDay, before, after),
      PlanAdjustmentLineKind.movedAndChanged =>
        l10n.planAdjustLineMovedAndChanged(before, fromDay, after, toDay),
    };
  }

  Future<void> _keep(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final PlanAdjustmentRevert? reverted;
    try {
      reverted = await controller.keepOriginalWeek();
    } catch (e) {
      debugPrint('plan adjustment: keep the original week failed: $e');
      if (context.mounted) {
        showTopBanner(
            context, l10n.planAdjustKeepFailed(friendlyError(l10n, e)));
      }
      return;
    }
    if (reverted == null || !context.mounted) return;
    showTopBanner(
        context,
        switch (reverted.outcome) {
          PlanAdjustmentRevertOutcome.all => l10n.planAdjustKept,
          PlanAdjustmentRevertOutcome.some =>
            l10n.planAdjustKeptSome(reverted.restored, reverted.changed),
          PlanAdjustmentRevertOutcome.none => l10n.planAdjustKeptNone,
        });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final shown = controller.shown;
          if (shown != null) return _applied(context, shown);
          final would = controller.proWould;
          if (would != null) return _free(context, would);
          return const SizedBox.shrink();
        },
      );

  Widget _applied(BuildContext context, PlanAdjustmentRecord record) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: ListCard(
        key: const Key('planAdjustmentCard'),
        dense: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.auto_fix_high, color: theme.colorScheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.planAdjustTitle,
                        style: theme.textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Text(_why(l10n, record.trigger), style: muted),
                      for (final line in record.lines) ...[
                        const SizedBox(height: 4),
                        Text(
                          lineText(l10n, line, tag),
                          key: ValueKey('planAdjustLine-${line.workoutId}'),
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                      if (coachTold) ...[
                        const SizedBox(height: 4),
                        Text(
                          l10n.planAdjustCoachTold,
                          key: const Key('planAdjustCoachTold'),
                          style: muted,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton(
                  key: const Key('planAdjustKeep'),
                  onPressed: controller.busy ? null : () => _keep(context),
                  child: Text(l10n.planAdjustKeep),
                ),
                TextButton(
                  key: const Key('planAdjustGuide'),
                  onPressed: () => openGuide(
                      context, 'your-plan-adjusts-when-you-miss-a-session'),
                  child: Text(l10n.infoTipReadGuide),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _free(BuildContext context, AutoAdjustResult would) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    final headline = headlinePlanAdjustmentChange(
        would.trigger.wire, planAdjustmentLinesFromResult(would));
    if (headline == null) return const SizedBox.shrink();
    String state(AutoAdjustWorkoutState s) => l10n.planAdjustState(
        _day(s.scheduledDate, tag), _session(l10n, s));
    return Padding(
      key: const Key('planAdjustFreeLine'),
      padding: const EdgeInsets.only(bottom: 12),
      child: ProUpsellLink(
        message: l10n.planAdjustFreeLine(
            state(headline.line.before),
            state(headline.line.after),
            headline.others),
        color: theme.colorScheme.onSurfaceVariant,
        onOpen: onSeePro,
      ),
    );
  }
}
