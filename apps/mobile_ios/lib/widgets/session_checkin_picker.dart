import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';

import '../l10n/gen/app_localizations.dart';
import '../local_gym_store.dart';

/// The runner's answer on the check-in screen: [score] is null when they
/// skipped the question.
class SessionCheckinChoice {
  const SessionCheckinChoice(this.score);

  final int? score;
}

/// The score the runner gave the last time they followed [planId], read from
/// the newest of their own logged workouts that carries one (`workouts` is
/// newest-started first, as [LocalGymStore.workouts] returns it).
int? lastSessionCheckinScore(
  Iterable<StoredGymWorkout> workouts,
  String planId,
) {
  for (final w in workouts) {
    final metadata = w.row['metadata'];
    if (metadata is! Map) continue;
    if (metadata[MetadataKeys.sessionPlanId] != planId) continue;
    final checkin = metadata[MetadataKeys.sessionCheckin];
    if (checkin is! Map) continue;
    final score = checkin['score'];
    if (score is int && score >= 0 && score <= 10) return score;
    if (score is num && score == score.roundToDouble()) {
      final s = score.toInt();
      if (s >= 0 && s <= 10) return s;
    }
  }
  return null;
}

/// The wire shape of `gym_workouts.metadata.session_checkin`
/// (docs/backend/metadata.md), matching the web writer.
Map<String, Object> sessionCheckinJson(String label, int score) => {
  'label': label,
  'score': score,
};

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
    return Scaffold(
      appBar: AppBar(title: Text(l10n.sessionCheckinTitle)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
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
                    child: ChoiceChip(
                      key: Key('session-checkin-score-$i'),
                      label: Text('$i'),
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
