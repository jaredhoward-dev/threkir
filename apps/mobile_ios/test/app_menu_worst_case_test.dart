import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

import '../lib/l10n/gen/app_localizations.dart';
import 'worst_case_layout.dart';

/// The shared overflow menu and its labelled buttons (issue #1561) on the
/// narrowest phone at the largest text size, in every locale, with the
/// longest descriptions the app writes.
void main() {
  List<AppBarAction> routeActions(AppLocalizations l10n) => [
        AppBarAction(
          icon: const Icon(Icons.bookmark_border),
          label: l10n.routeDetailBookmarkRoute,
          description: l10n.routeDetailBookmarkRouteDescription,
          onPressed: () {},
        ),
        AppBarAction(
          icon: const Icon(Icons.directions_car_outlined),
          label: l10n.courseDriveTitle,
          description: l10n.courseDriveDescription,
          onPressed: () {},
        ),
        AppBarAction(
          icon: const Icon(Icons.download_outlined),
          label: l10n.routeDetailSaveForOffline,
          description: l10n.routeDetailSaveForOfflineDescription,
          onPressed: () {},
        ),
        AppBarAction(
          icon: const Icon(Icons.group_add_outlined),
          label: l10n.routeDetailManageClub,
          description: l10n.routeDetailManageClubDescription,
          onPressed: () {},
        ),
        AppBarAction(
          icon: const Icon(Icons.delete_outline),
          label: l10n.routeDetailDeleteRoute,
          destructive: true,
          onPressed: () {},
        ),
      ];

  worstCaseTestWidgets('a toolbar menu with descriptions',
      (tester, locale) async {
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Builder(
        builder: (context) {
          final l10n = AppLocalizations.of(context);
          return PushedPage(
            title: l10n.routeDetailBookmarkRoute,
            moreKey: const Key('more'),
            actions: routeActions(l10n),
            // A pushed page says its title in its body, where it wraps.
            body: PageHeader(title: l10n.routeDetailBookmarkRoute),
          );
        },
      ),
    ));
    await tester.pump();
    await tester.tap(find.byKey(const Key('more')));
    await tester.pumpAndSettle();
    expect(find.byType(AppMenuRow), findsWidgets);
    expectNoOverflow(tester, 'the open menu');
  });

  worstCaseTestWidgets('Add past run and Import runs as labelled buttons',
      (tester, locale) async {
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Builder(
        builder: (context) {
          final l10n = AppLocalizations.of(context);
          return Scaffold(
            body: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: LabelledActionButtons(actions: [
                AppBarAction(
                  icon: const Icon(Icons.add),
                  label: l10n.historyAddPastRun,
                  onPressed: () {},
                ),
                AppBarAction(
                  icon: const Icon(Icons.file_download_outlined),
                  label: l10n.dashboardImportRuns,
                  onPressed: () {},
                ),
              ]),
            ),
          );
        },
      ),
    ));
    await tester.pump();
    expect(find.byType(OutlinedButton), findsNWidgets(2));
    expectNoOverflow(tester, 'the two buttons');
  });
}
