import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show PageHeader, PushedPage, wrappingChoiceChip;

import '../l10n/gen/app_localizations.dart';

/// The runner's answer on the check-in screen: [score] is null when they
/// skipped the question.
class SessionCheckinChoice {
  const SessionCheckinChoice(this.score);

  final int? score;
}

/// The session runner's first screen when a plan asks a check-in: the plan's
/// question, a 0-10 picker, last time's score, Start (once a score is picked)
/// and Skip. Pops a [SessionCheckinChoice]; the back gesture pops null, which
/// cancels the session before it starts.
class SessionCheckinPage extends StatefulWidget {
  const SessionCheckinPage({super.key, required this.label, this.lastScore});

  final String label;
  final int? lastScore;

  @override
  State<SessionCheckinPage> createState() => _SessionCheckinPageState();
}

class _SessionCheckinPageState extends State<SessionCheckinPage> {
  int? _score;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return PushedPage(
      title: l10n.sessionCheckinTitle,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          children: [
            PageHeader(
              title: l10n.sessionCheckinTitle,
              padding: const EdgeInsets.only(top: 16, bottom: 16),
            ),
            Text(
              widget.label,
              key: const Key('session-checkin-label'),
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i <= 10; i++)
                  Semantics(
                    label: l10n.sessionCheckinScoreSemantics(i),
                    selected: _score == i,
                    button: true,
                    excludeSemantics: true,
                    child: wrappingChoiceChip(
                      key: Key('session-checkin-score-$i'),
                      label: '$i',
                      selected: _score == i,
                      onSelected: (_) => setState(() => _score = i),
                    ),
                  ),
              ],
            ),
            if (widget.lastScore != null) ...[
              const SizedBox(height: 12),
              Text(
                l10n.sessionCheckinLastTime(widget.lastScore!),
                key: const Key('session-checkin-last'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              key: const Key('session-checkin-start'),
              onPressed: _score == null
                  ? null
                  : () =>
                        Navigator.of(context).pop(SessionCheckinChoice(_score)),
              child: Text(l10n.sessionCheckinStart),
            ),
            const SizedBox(height: 8),
            TextButton(
              key: const Key('session-checkin-skip'),
              onPressed: () =>
                  Navigator.of(context).pop(const SessionCheckinChoice(null)),
              child: Text(l10n.sessionCheckinSkip),
            ),
          ],
        ),
      ),
    );
  }
}
