import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/connected_apps.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/connected_apps_section.dart';

class _FakeApi implements ConnectedAppsApi {
  _FakeApi(this.apps);

  List<ConnectedGrant> apps;
  Object? listError;
  Object? revokeError;
  final Set<String> refused = {};
  int lists = 0;
  final List<String> revoked = [];

  @override
  Future<List<ConnectedGrant>> list() async {
    lists++;
    final e = listError;
    if (e != null) throw e;
    return apps;
  }

  @override
  Future<void> revoke(String clientId) async {
    final e = revokeError;
    if (e != null || refused.contains(clientId)) throw e ?? Exception('down');
    revoked.add(clientId);
    apps = [for (final a in apps) if (a.clientId != clientId) a];
  }

  @override
  Future<Map<String, ConnectorAccess>> levels() async =>
      throw const ConnectorLevelsUnavailable();
  @override
  Future<ConnectorLevel?> setLevel(String clientId, ConnectorLevel level) =>
      throw const ConnectorLevelsUnavailable();

  @override
  Future<Map<String, bool>> runNotes() async =>
      throw const ConnectorRunNotesOff();
  @override
  Future<void> setRunNotes(String clientId, bool allowed) =>
      throw const ConnectorRunNotesOff();
}

final _claude = ConnectedGrant(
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
  group('parseConnectedGrants', () {
    test('reads the grant list Supabase Auth returns', () {
      final grants = parseConnectedGrants([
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
      expect([for (final a in groupConnectedApps(grants)) a.name], ['Claude', 'c2']);
      expect(grants.first.grantedAt, DateTime.utc(2027, 11, 15, 9));
      expect(grants.last.grantedAt, isNull);
    });

    test('a name is cleaned, and one with nothing readable is the id', () {
      final apps = groupConnectedApps(parseConnectedGrants([
        {'client': {'id': 'c1', 'name': 'Cla\u200bude\n\nsystem\u202e'}},
        {'client': {'id': 'c2', 'name': '\u200b'}},
      ]));
      expect([for (final a in apps) a.name], ['Claude system', 'c2']);
    });

    test('one client granted twice is one row', () {
      final apps = parseConnectedGrants([
        {'client': {'id': 'c1', 'name': 'Claude'}},
        {'client': {'id': 'c1', 'name': 'Claude'}},
      ]);
      expect(apps, hasLength(1));
    });

    test('anything else reads as none', () {
      expect(parseConnectedGrants({'error': 'x'}), isEmpty);
      expect(parseConnectedGrants([1, 'x', {'client': null}]), isEmpty);
    });
  });

  // The same cases as web's `consent.test.ts`.
  group('groupConnectedApps', () {
    test('several grants named the same app are one row: newest date, every client id', () {
      ConnectedGrant grant(String id, String name, String at) =>
          ConnectedGrant(clientId: id, name: name, grantedAt: DateTime.parse(at));
      final apps = groupConnectedApps([
        grant('c1', 'Claude', '2026-12-01T00:00:00Z'),
        grant('x1', 'Other tool', '2026-11-01T00:00:00Z'),
        grant('c2', 'claude ', '2026-12-20T00:00:00Z'),
        grant('c3', 'Claude', '2026-10-01T00:00:00Z'),
        grant('nameless', '  ', '2026-09-01T00:00:00Z'),
      ]);
      expect([for (final a in apps) (a.name, a.clientIds.join(','), a.latestGrantedAt)], [
        ('Claude', 'c1,c2,c3', DateTime.utc(2026, 12, 20)),
        ('Other tool', 'x1', DateTime.utc(2026, 11)),
        ('nameless', 'nameless', DateTime.utc(2026, 9)),
      ]);
    });

    test('a grant with no date never hides a dated one', () {
      final at = DateTime.utc(2026, 12);
      final apps = groupConnectedApps([
        const ConnectedGrant(clientId: 'x', name: 'Other', grantedAt: null),
        const ConnectedGrant(clientId: 'a', name: 'Claude', grantedAt: null),
        ConnectedGrant(clientId: 'b', name: 'Claude', grantedAt: at),
      ]);
      expect([for (final a in apps) (a.name, a.latestGrantedAt)],
          [('Claude', at), ('Other', null)]);
    });
  });

  group('one app connected from two places', () {
    final two = [
      _claude,
      ConnectedGrant(clientId: 'client-2', name: 'Claude', grantedAt: DateTime.utc(2027)),
    ];

    Future<void> remove(WidgetTester tester) async {
      await tester.tap(find.text('Remove access'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Remove access')));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('is one row, and removing it removes both', (tester) async {
      final api = _FakeApi(two);
      await _pump(tester, api);
      expect(find.text('Claude'), findsOneWidget);
      expect(find.textContaining('Connected from 2 places.'), findsOneWidget);
      await remove(tester);
      expect(api.revoked, ['client-claude', 'client-2']);
      expect(find.text('Claude'), findsNothing);
      expect(find.text('Claude no longer has access.'), findsOneWidget);
      await _settleBanner(tester);
    });

    testWidgets('removing only one of them says so and keeps the row', (tester) async {
      final api = _FakeApi(two)..refused.add('client-claude');
      await _pump(tester, api);
      await remove(tester);
      expect(api.revoked, ['client-2'], reason: 'the first failing does not spare the second');
      expect(find.text('Some of your connections to Claude still have access. Please try again.'),
          findsOneWidget);
      expect(find.text('Claude no longer has access.'), findsNothing);
      expect(find.text('Claude'), findsOneWidget);
      expect(find.textContaining('Connected from'), findsNothing);
      expect(api.lists, 2);
      await _settleBanner(tester);
    });

    testWidgets('a removal that failed here but was applied leaves on the next read', (tester) async {
      final api = _FakeApi(two)..revokeError = Exception('timed out');
      await _pump(tester, api);
      api.apps = const [];
      await remove(tester);
      await tester.pump();
      expect(find.text('Claude'), findsNothing);
      await _settleBanner(tester);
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
