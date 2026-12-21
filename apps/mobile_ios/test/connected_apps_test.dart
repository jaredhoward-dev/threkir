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
  String? failOn;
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
    if (clientId == failOn) throw Exception('offline');
    revoked.add(clientId);
  }
}

final _claude = ConnectedApp(
  name: 'Claude',
  clientIds: const ['client-claude'],
  latestGrantedAt: DateTime.utc(2027, 11, 15),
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
  group('parseConnectedApps (web twin groupConnectedApps)', () {
    test('reads the grant list Supabase Auth returns, newest first', () {
      final apps = parseConnectedApps([
        {
          'client': {'id': 'c2', 'name': ' '},
          'granted_at': 'not a date',
        },
        {
          'client': {'id': 'c1', 'name': 'Claude', 'uri': 'https://claude.ai'},
          'scopes': ['openid'],
          'granted_at': '2027-11-15T09:00:00Z',
        },
      ]);
      expect([for (final a in apps) a.name], ['Claude', 'c2']);
      expect(apps.first.latestGrantedAt, DateTime.utc(2027, 11, 15, 9));
      expect(apps.last.latestGrantedAt, isNull);
    });

    test('one app that connected twice, as two clients, is one row holding both', () {
      final apps = parseConnectedApps([
        {'client': {'id': 'c1', 'name': 'Claude'}, 'granted_at': '2027-11-01T00:00:00Z'},
        {'client': {'id': 'c2', 'name': 'claude'}, 'granted_at': '2027-11-15T00:00:00Z'},
        {'client': {'id': 'c3', 'name': 'Other'}, 'granted_at': '2027-11-10T00:00:00Z'},
      ]);
      expect([for (final a in apps) a.name], ['Claude', 'Other']);
      expect(apps.first.clientIds, ['c1', 'c2']);
      expect(apps.first.latestGrantedAt, DateTime.utc(2027, 11, 15));
    });

    test('anything else reads as none', () {
      expect(parseConnectedApps({'error': 'x'}), isEmpty);
      expect(parseConnectedApps([1, 'x', {'client': null}]), isEmpty);
    });
  });

  test('revokeConnectedAppGroup stops at the first failure and says what it removed', () async {
    final api = _FakeApi([])..failOn = 'c2';
    final r = await revokeConnectedAppGroup(api, ['c1', 'c2', 'c3']);
    expect(r.revoked, ['c1']);
    expect(r.error, isNotNull);
    expect(api.revoked, ['c1']);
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

    await tester.tap(find.byKey(const ValueKey('connected-app-revoke-Claude')));
    await tester.pumpAndSettle();
    expect(find.text('Remove access for Claude?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(api.revoked, isEmpty);

    await tester.tap(find.byKey(const ValueKey('connected-app-revoke-Claude')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Remove access')));
    await tester.pump();
    await tester.pump();

    expect(api.revoked, ['client-claude']);
    expect(find.byKey(const ValueKey('connected-app-Claude')), findsNothing);
    expect(find.text('Claude no longer has access.'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('a failed removal says so and keeps the row', (tester) async {
    final api = _FakeApi([_claude])..revokeError = Exception('offline');
    await _pump(tester, api);

    await tester.tap(find.byKey(const ValueKey('connected-app-revoke-Claude')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Remove access')));
    await tester.pump();
    await tester.pump();

    expect(find.text("Couldn't remove access. Please try again."), findsOneWidget);
    expect(find.byKey(const ValueKey('connected-app-Claude')), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('removing an app removes every grant behind its row', (tester) async {
    final api = _FakeApi([
      ConnectedApp(name: 'Claude', clientIds: const ['c1', 'c2'], latestGrantedAt: DateTime.utc(2027, 11, 15)),
    ]);
    await _pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('connected-app-revoke-Claude')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Remove access')));
    await tester.pump();
    await tester.pump();
    expect(api.revoked, ['c1', 'c2']);
    expect(find.byKey(const ValueKey('connected-app-Claude')), findsNothing);
    await _settleBanner(tester);
  });

  testWidgets('a removal that fails part way keeps the row for what is left', (tester) async {
    final api = _FakeApi([
      ConnectedApp(name: 'Claude', clientIds: const ['c1', 'c2'], latestGrantedAt: DateTime.utc(2027, 11, 15)),
    ])..failOn = 'c2';
    await _pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('connected-app-revoke-Claude')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Remove access')));
    await tester.pump();
    await tester.pump();
    expect(api.revoked, ['c1']);
    expect(find.text("Couldn't remove access. Please try again."), findsOneWidget);
    expect(find.byKey(const ValueKey('connected-app-Claude')), findsOneWidget);
    await _settleBanner(tester);

    api.failOn = null;
    await tester.tap(find.byKey(const ValueKey('connected-app-revoke-Claude')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Remove access')));
    await tester.pump();
    await tester.pump();
    expect(api.revoked, ['c1', 'c2'], reason: 'the retry sends only the grant still live');
    await _settleBanner(tester);
  });
}
