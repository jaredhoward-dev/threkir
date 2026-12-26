import 'package:flutter/material.dart';

import '../l10n/gen/app_localizations.dart';

/// What another device did to the workout on screen (decisions § 3420).
class GymNoticeCard extends StatelessWidget {
  const GymNoticeCard({super.key, required this.text, this.onDismiss});

  final String text;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dismiss = onDismiss;
    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(text, style: theme.textTheme.bodyMedium),
            ),
            if (dismiss != null)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  onPressed: dismiss,
                  child: Text(AppLocalizations.of(context).commonDismiss),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
