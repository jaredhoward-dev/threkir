import 'package:flutter/material.dart';

import '../l10n/gen/app_localizations.dart';

/// What a connected app can see, change and never reach: web's
/// `TRAINING_READ` (`apps/web/src/lib/oauth/consent.ts`), line for line, which
/// `connected_app_access_test.dart` holds it to in every language.
List<(String heading, List<String> lines)> connectedAppAccess(
  AppLocalizations l10n,
) =>
    [
      (l10n.connectedAppsCanHeading, [
        l10n.connectedAppsCanRuns,
        l10n.connectedAppsCanRunNotes,
        l10n.connectedAppsCanMore,
        l10n.connectedAppsCanWeekly,
        l10n.connectedAppsCanPlan,
        l10n.connectedAppsCanRaces,
        l10n.connectedAppsCanRecords,
        l10n.connectedAppsCanGoals,
        l10n.connectedAppsCanSessions,
        l10n.connectedAppsCanGym,
        l10n.connectedAppsCanSessionCheckin,
        l10n.connectedAppsCanFoodLog,
        l10n.connectedAppsCanMoreHealth,
      ]),
      (l10n.connectedAppsChangeHeading, [
        l10n.connectedAppsChangeSessionPlans,
        l10n.connectedAppsChangeGymRoutines,
        l10n.connectedAppsChangeGymWorkouts,
        l10n.connectedAppsChangeFoodLog,
        l10n.connectedAppsChangeFoodOwn,
        l10n.connectedAppsChangeBodyWeight,
        l10n.connectedAppsChangeWater,
        l10n.connectedAppsChangeSavedMeals,
        l10n.connectedAppsChangeNutritionPlan,
        l10n.connectedAppsChangeTraining,
        l10n.connectedAppsChangePlanUpkeep,
        l10n.connectedAppsChangeGoals,
        l10n.connectedAppsChangeGear,
        l10n.connectedAppsChangeAskInChat,
      ]),
      (l10n.connectedAppsCannotHeading, [
        l10n.connectedAppsCannotTracks,
        l10n.connectedAppsCannotHeartRate,
        l10n.connectedAppsCannotHealth,
        l10n.connectedAppsCannotEditOwn,
        l10n.connectedAppsCannotChange,
      ]),
    ];

/// Web twin: `ConnectedAppAccess.svelte` in its closed `<details>`.
class ConnectedAppAccess extends StatelessWidget {
  const ConnectedAppAccess({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return ExpansionTile(
      key: const ValueKey('connected-apps-access'),
      title: Text(l10n.connectedAppsAccessHeading),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (heading, lines) in connectedAppAccess(l10n)) ...[
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: Semantics(
              header: true,
              child: Text(heading, style: theme.textTheme.titleSmall),
            ),
          ),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(
                    child: Text('•  ', style: theme.textTheme.bodySmall),
                  ),
                  Expanded(
                    child: Text(line, style: theme.textTheme.bodySmall),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}
