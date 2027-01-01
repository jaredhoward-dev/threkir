import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../l10n/gen/app_localizations.dart';
import '../session_outline.dart';
import '../session_pacing.dart';
import '../session_step_label.dart';
import '../session_steps.dart';
import 'session_progress_strip.dart';

/// What a session came to, before it is saved: how many movements were done,
/// skipped or never reached, the time it took, and every movement to go back
/// through. A movement done in several rounds or on two sides opens to show
/// each one, and one with anything left can be done now.
class SessionSummary extends StatefulWidget {
  const SessionSummary({
    super.key,
    required this.progress,
    required this.activeS,
    required this.plannedS,
    this.checkinScore,
    required this.onCatchUp,
  });

  final SessionProgress progress;
  final int activeS;
  final int plannedS;

  /// Null unless one was given and the reader's health-data consent is on.
  final int? checkinScore;
  final void Function(String itemId) onCatchUp;

  @override
  State<SessionSummary> createState() => _SessionSummaryState();
}

/// `m:ss`, or `h:mm:ss` from an hour, as web's `formatDuration`.
String _clock(int seconds) {
  String two(int n) => n.toString().padLeft(2, '0');
  final h = seconds ~/ 3600, m = seconds % 3600 ~/ 60, s = seconds % 60;
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

class _SessionSummaryState extends State<SessionSummary> {
  String? _open;

  String _status(AppLocalizations l10n, MovementProgress m) =>
      switch (m.status) {
        MovementStatus.done => m.actualS < m.plannedS
            ? l10n.sessionRunStatusEarly
            : l10n.sessionRunStatusDone,
        MovementStatus.partial => l10n.sessionRunStatusPartial,
        MovementStatus.skipped => l10n.sessionRunStatusSkipped,
        _ => l10n.sessionRunStatusLeft,
      };

  String _stepAmount(AppLocalizations l10n, SessionStep s) => sessionAmount(
        l10n,
        kind: s.kind,
        durationS: s.durationS,
        reps: s.reps,
        perSide: false,
      );

  Widget _catchUpButton(AppLocalizations l10n, MovementProgress m) {
    final label = m.status == MovementStatus.partial
        ? l10n.sessionRunFinishIt
        : l10n.sessionRunDoNow;
    return OutlinedButton(
      key: ValueKey('session-catch-up-${m.id}'),
      onPressed: () => widget.onCatchUp(m.id),
      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
      child: Text(
        label,
        semanticsLabel: l10n.commonSentencePair(label, m.name),
      ),
    );
  }

  Widget _movement(
      BuildContext context, AppLocalizations l10n, MovementProgress m) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final opens = m.steps.length > 1;
    final open = _open == m.id;
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
        child: Row(
          children: [
            ExcludeSemantics(
              child: MovementMark(
                status: m.status,
                part: m.completedSteps / m.steps.length,
                size: const Size(26, 26),
              ),
            ),
            const SizedBox(width: AppSpace.smPlus),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(m.name, style: theme.textTheme.bodyLarge),
                  Text(_status(l10n, m), style: muted),
                ],
              ),
            ),
            const SizedBox(width: AppSpace.sm),
            Text(
              m.plannedS > 0
                  ? l10n.sessionRunSecondsOf(m.actualS, m.plannedS)
                  : _stepAmount(l10n, m.steps.first.step),
              textAlign: TextAlign.end,
              style: muted,
            ),
            if (opens)
              Icon(
                open ? Icons.expand_less : Icons.expand_more,
                color: theme.colorScheme.onSurfaceVariant,
              ),
          ],
        ),
      ),
    );
    return Column(
      key: ValueKey('session-summary-${m.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (opens)
          Semantics(
            button: true,
            expanded: open,
            child: InkWell(
              onTap: () => setState(() => _open = open ? null : m.id),
              child: row,
            ),
          )
        else
          MergeSemantics(child: row),
        if (m.status != MovementStatus.done)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.sm),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: _catchUpButton(l10n, m),
            ),
          ),
        if (open)
          for (final s in m.steps)
            MergeSemantics(
              child: Padding(
                padding: const EdgeInsets.only(
                  left: 26 + AppSpace.smPlus,
                  bottom: AppSpace.sm,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text([
                        if (s.step.roundCount > 1)
                          l10n.sessionRunRound(s.step.round, s.step.roundCount),
                        if (s.step.repeatCount > 1)
                          l10n.sessionRunRepeat(
                              s.step.repeat, s.step.repeatCount),
                        if (s.step.side == SessionSide.left)
                          l10n.sessionRunLeftSide,
                        if (s.step.side == SessionSide.right)
                          l10n.sessionRunRightSide,
                        switch (s.outcome?.status) {
                          PacingStatus.completed => l10n.sessionRunStatusDone,
                          PacingStatus.skipped => l10n.sessionRunStatusSkipped,
                          null => l10n.sessionRunStatusLeft,
                        },
                      ].join(' · ')),
                    ),
                    const SizedBox(width: AppSpace.sm),
                    Text(
                      s.step.kind != SessionItemKind.reps &&
                              (s.step.durationS ?? 0) > 0
                          ? l10n.sessionRunSecondsOf(
                              s.outcome?.actualS ?? 0, s.step.durationS!)
                          : _stepAmount(l10n, s.step),
                      style: muted,
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }

  Widget _fact(
      BuildContext context, IconData icon, String label, String value) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
        child: Row(
          children: [
            Icon(icon, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: AppSpace.smPlus),
            Expanded(child: Text(label, style: theme.textTheme.bodyLarge)),
            const SizedBox(width: AppSpace.sm),
            Flexible(
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final p = widget.progress;
    final score = widget.checkinScore;
    return ListView(
      key: const Key('session-summary'),
      padding: AppInsets.page.copyWith(bottom: AppSpace.md),
      children: [
        SessionProgressStrip(progress: p),
        const SizedBox(height: AppSpace.md),
        StatGrid(
          cells: [
            for (final (label, n) in [
              (l10n.sessionRunStatusDone, p.done),
              if (p.partial > 0) (l10n.sessionRunStatusPartial, p.partial),
              (l10n.sessionRunStatusSkipped, p.skipped),
              (l10n.sessionRunStatusLeft, p.notReached),
            ])
              StatTile.large(label: label, value: '$n', labelMaxLines: 2),
          ],
        ),
        const SizedBox(height: AppSpace.sm),
        _fact(
          context,
          Icons.timer,
          l10n.sessionRunActiveTime,
          widget.plannedS > 0
              ? l10n.sessionRunOfPlanned(
                  _clock(widget.activeS), _clock(widget.plannedS))
              : _clock(widget.activeS),
        ),
        if (score != null)
          _fact(context, Icons.favorite_border, l10n.sessionRunCheckinBefore,
              l10n.sessionCheckinScoreSemantics(score)),
        for (final block in p.blocks) ...[
          if (block.name != null)
            SectionHeader.title(label: block.name!)
          else
            const SizedBox(height: AppSpace.md),
          for (final m in block.movements) _movement(context, l10n, m),
        ],
      ],
    );
  }
}
