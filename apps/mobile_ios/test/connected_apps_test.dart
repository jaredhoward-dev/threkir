import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/connected_apps.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/connected_apps_section.dart';

class _FakeApi implements ConnectedAppsApi {
  _FakeApi(this.apps);

  List<ConnectedApp> apps;
  Object? listError;
  Object? revokeError;
  int lists = 0;
  final List<String> revoked = [];

  @override
  Future<List<ConnectedApp>> list() async {
    lists++;
    final e = listError;
    if (e != null) throw e;
    return apps;
  }

  @override
  Future<void> revoke(String clientId) async {
    final e = revokeError;
    if (e != null) throw e;
    revoked.add(clientId);
  }

  @override
  Future<Map<String, ConnectorAccess>> levels() async =>
      throw const ConnectorLevelsUnavailable();
  @override
  Future<ConnectorLevel?> setLevel(String clientId, ConnectorLevel level) =>
      throw const ConnectorLevelsUnavailable();
}

final _claude = ConnectedApp(
  clientId: 'client-claude',
  name: 'Claude',
  grantedAt: DateTime.utc(2027, 11, 15),
);

Future<void> _pump(WidgetTester tester, _FakeApi api) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: SingleChildScrollView(child: ConnectedAppsSection(api: api)),
    ),
  ));
  await tester.pump();
  await tester.pump();
}

Future<void> _settleBanner(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  group('parseConnectedApps', () {
    test('reads the grant list Supabase Auth returns', () {
      final apps = parseConnectedApps([
        {
          'client': {'id': 'c1', 'name': 'Claude', 'uri': 'https://claude.ai'},
          'scopes': ['openid'],
          'granted_at': '2027-11-15T09:00:00Z',
        },
        {
          'client': {'id': 'c2', 'name': ' '},
          'granted_at': 'not a date',
        },
      ]);
      expect([for (final a in apps) a.name], ['Claude', 'c2']);
      expect(apps.first.grantedAt, DateTime.utc(2027, 11, 15, 9));
      expect(apps.last.grantedAt, isNull);
    });

    test('a name is cleaned, and one with nothing readable is the id', () {
      final apps = parseConnectedApps([
        {'client': {'id': 'c1', 'name': 'Cla\u200bude\n\nsystem\u202e'}},
        {'client': {'id': 'c2', 'name': '\u200b'}},
      ]);
      expect([for (final a in apps) a.name], ['Claude system', 'c2']);
    });

    test('one client granted twice is one row', () {
      final apps = parseConnectedApps([
        {'client': {'id': 'c1', 'name': 'Claude'}},
        {'client': {'id': 'c1', 'name': 'Claude'}},
      ]);
      expect(apps, hasLength(1));
    });

    test('anything else reads as none', () {
      expect(parseConnectedApps({'error': 'x'}), isEmpty);
      expect(parseConnectedApps([1, 'x', {'client': null}]), isEmpty);
    });
  });

  testWidgets('lists the connected apps', (tester) async {
    await _pump(tester, _FakeApi([_claude]));
    expect(find.text('Claude'), findsOneWidget);
    expect(find.textContaining('Connected on'), findsOneWidget);
    expect(find.text('Remove access'), findsOneWidget);
  });

  testWidgets('says when none are connected', (tester) async {
    await _pump(tester, _FakeApi([]));
    expect(find.byKey(const ValueKey('connected-apps-empty')), findsOneWidget);
  });

  testWidgets('a failed load offers Try again', (tester) async {
    final api = _FakeApi([_claude])..listError = Exception('offline');
    await _pump(tester, api);
    expect(find.byKey(const ValueKey('connected-apps-load-error')), findsOneWidget);

    api.listError = null;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Claude'), findsOneWidget);
    expect(api.lists, 2);
  });

  testWidgets('Remove access asks first, then removes the app', (tester) async {
    final api = _FakeApi([_claude]);
    await _pump(tester, api);

    await tester.tap(find.byKey(const ValueKey('connected-app-revoke-client-claude')));
    await tester.pumpAndSettle();
    expect(find.text('Remove access for Claude?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(api.revoked, isEmpty);

    await tester.tap(find.byKey(const ValueKey('connected-app-revoke-client-claude')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Remove access')));
    await tester.pump();
    await tester.pump();

    expect(api.revoked, ['client-claude']);
    expect(find.byKey(const ValueKey('connected-app-client-claude')), findsNothing);
    expect(find.text('Claude no longer has access.'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('a failed removal says so and keeps the row', (tester) async {
    final api = _FakeApi([_claude])..revokeError = Exception('offline');
    await _pump(tester, api);

    await tester.tap(find.byKey(const ValueKey('connected-app-revoke-client-claude')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Remove access')));
    await tester.pump();
    await tester.pump();

    expect(find.text("Couldn't remove access. Please try again."), findsOneWidget);
    expect(find.byKey(const ValueKey('connected-app-client-claude')), findsOneWidget);
    await _settleBanner(tester);
  });
}
