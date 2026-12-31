import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/route_detail_screen.dart';
import '../lib/shared_file_import.dart';
import '../lib/zip_member.dart';
import 'shell_harness.dart';

cm.Route _route(String name) => cm.Route(
      id: name,
      name: name,
      waypoints: const [
        cm.Waypoint(lat: 10, lng: 20),
        cm.Waypoint(lat: 10.01, lng: 20),
      ],
      distanceMetres: 1100,
    );

void main() {
  tearDown(() => incomingRouteImport.value = null);

  Future<AppLocalizations> share(WidgetTester tester, List<String> names,
      {int notSaved = 0}) async {
    await pumpShell(tester, await makeShellStores());
    incomingRouteImport.value = names.isEmpty
        ? SharedRouteImport.failure(notSaved: notSaved)
        : SharedRouteImport.success([for (final n in names) _route(n)],
            notSaved: notSaved);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    return AppLocalizations.delegate.load(const Locale('en'));
  }

  testWidgets('a shared file of several routes says how many, and opens none',
      (tester) async {
    final l10n = await share(tester, ['One', 'Two', 'Three']);
    expect(find.text(l10n.routesImported(3, 0, 'One')), findsOneWidget);
    expect(find.byType(RouteDetailScreen), findsNothing);
    expect(incomingRouteImport.value, isNull);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('routes that could not be saved are counted', (tester) async {
    final l10n = await share(tester, ['One', 'Two'], notSaved: 1);
    expect(
        find.text('${l10n.routesImported(2, 0, 'One')}\n'
            '${l10n.routesImportNotSaved(1)}'),
        findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a file whose routes could not be saved is not called invalid',
      (tester) async {
    final l10n = await share(tester, [], notSaved: 2);
    expect(find.text(l10n.routesImportNotSaved(2)), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a file too large to open says so', (tester) async {
    await pumpShell(tester, await makeShellStores());
    incomingRouteImport.value =
        SharedRouteImport.failure(refusal: ZipMemberTooLarge(1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    expect(
        find.text(l10n.routesImportFailed(l10n.importRefusedFileTooLarge)),
        findsOneWidget);
    expect(find.text(l10n.routesImportSharedFailed), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a shared file of one route opens it', (tester) async {
    final l10n = await share(tester, ['One']);
    expect(find.text(l10n.routesImported(1, 0, 'One')), findsOneWidget);
    expect(find.byType(RouteDetailScreen), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });
}
