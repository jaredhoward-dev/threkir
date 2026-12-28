import 'package:flutter/material.dart';

import '../event_host_cancel.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import 'error_state.dart';

/// The organiser's Refunds list on an event page: a card per date with what is
/// owed, in progress, sent back by the bank, off the schedule and done. The
/// phone half of the section on web's `/clubs/{slug}/events/{id}`.
class EventRefundsSection extends StatelessWidget {
  final List<OccurrenceRefunds> rows;

  /// The refunds could not be read. [rows] are then the last ones that were.
  final bool failed;
  final VoidCallback onReload;
  final DateTime? refundingFor;
  final void Function(OccurrenceRefunds row)? onRefund;

  const EventRefundsSection({
    super.key,
    required this.rows,
    required this.failed,
    required this.onReload,
    required this.refundingFor,
    required this.onRefund,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return Column(
      key: const Key('event-refunds'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.eventRefundsTitle,
          style: theme.textTheme.labelSmall?.copyWith(
            letterSpacing: 0.8,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (failed)
          AppErrorState.inline(
            key: const Key('event-refunds-error'),
            message: l10n.eventRefundsLoadFailed,
            onRetry: onReload,
          ),
        for (final row in rows) _card(context, theme, l10n, row),
      ],
    );
  }

  Widget _card(BuildContext context, ThemeData theme, AppLocalizations l10n,
      OccurrenceRefunds row) {
    final s = row.state;
    final needsHost = s.owed + s.dropped > 0;
    final colors = theme.colorScheme;
    final ink = needsHost ? colors.onErrorContainer : colors.onSurface;
    final at = row.instanceStart;
    return Container(
      key: Key('event-refunds-${at.toIso8601String()}'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color:
            needsHost ? colors.errorContainer : colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            formatDowDateShort(
                at, localeToTag(Localizations.localeOf(context))),
            style: theme.textTheme.titleSmall?.copyWith(color: ink),
          ),
          for (final line in [
            if (s.owed > 0) l10n.eventRefundsOwed(s.owed),
            if (s.second > 0) l10n.eventRefundsSecond(s.second),
            if (s.inFlight > 0) l10n.eventRefundsInFlight(s.inFlight),
            if (s.returned > 0) l10n.eventRefundsReturned(s.returned),
            if (s.dropped > 0) l10n.eventRefundsDropped(s.dropped),
            if (s.settled > 0) l10n.eventRefundsSettled(s.settled),
            if (s.done > 0) l10n.eventRefundsDone(s.done),
            if (s.second > 0 || (s.owed > 0 && !row.cancelled))
              l10n.eventRefundsAuto,
          ])
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(line,
                  style: theme.textTheme.bodyMedium?.copyWith(color: ink)),
            ),
          if (s.dropped > 0 || (s.owed > 0 && row.cancelled))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FilledButton(
                key: Key('event-refund-now-${at.toIso8601String()}'),
                onPressed: onRefund == null ? null : () => onRefund!(row),
                child: Text(refundingFor == at
                    ? l10n.eventRefundsRetrying
                    : l10n.eventRefundsRetry),
              ),
            ),
        ],
      ),
    );
  }
}
