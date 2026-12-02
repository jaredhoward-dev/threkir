import 'package:flutter/material.dart';

import '../l10n/gen/app_localizations.dart';

/// The badge a park course board shows beside a verified time: one recorded
/// live on the phone or a watch, with no import provenance, scored with the
/// mock-location check and never rewritten by its owner after scoring. The
/// flag is the server's (`global_segment_leaderboard.verified`, decisions
/// § 2639); this widget only shows it. Icon-only so a 320 dp row keeps the
/// name's width; the label and hint are its tooltip and screen-reader text.
/// Mirrors web's verified badge on the park course board.
/// The badge's one announced name, "Verified. Recorded live on the app or a
/// watch", joined by the locale's own sentence template (ja "。") rather than a
/// literal ". " (decisions § 2714). Web twin: `VerifiedTimeBadge.svelte`.
String verifiedEffortLabel(AppLocalizations l10n) => l10n.commonSentencePair(
    l10n.parkCourseVerifiedBadge, l10n.parkCourseVerifiedHint);

class VerifiedEffortBadge extends StatelessWidget {
  const VerifiedEffortBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final label = verifiedEffortLabel(l10n);
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        label: label,
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 4),
          child: Icon(
            Icons.verified_outlined,
            key: const Key('board-verified-badge'),
            size: 16,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      ),
    );
  }
}
