import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/connected_apps.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/connected_app_access.dart';
import '../lib/widgets/connected_apps_section.dart';

class _FakeApi implements ConnectedAppsApi {
  const _FakeApi(this.apps);
  final List<ConnectedGrant> apps;

  @override
  Future<List<ConnectedGrant>> list() async => apps;
  @override
  Future<void> revoke(String clientId) async {}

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

const _claude = ConnectedGrant(clientId: 'c1', name: 'Claude', grantedAt: null);

Future<void> _pump(WidgetTester tester, List<ConnectedGrant> apps) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: SingleChildScrollView(child: ConnectedAppsSection(api: _FakeApi(apps))),
    ),
  ));
  await tester.pump();
  await tester.pump();
}

const _webLib = '../web/src/lib';

const _locales = {
  'en': Locale('en'),
  'de': Locale('de'),
  'fr': Locale('fr'),
  'es': Locale('es'),
  'ja': Locale('ja'),
  'pt-PT': Locale('pt'),
  'pt-BR': Locale('pt', 'BR'),
};

/// The `oauthConsent.*` keys of one list in web's `TRAINING_READ`, in order.
List<String> _webKeys(String field) {
  final src = File('$_webLib/oauth/consent.ts').readAsStringSync();
  final training = src.substring(src.indexOf('export const TRAINING_READ'));
  final list = RegExp('\\b$field: \\[([^\\]]*)\\]').firstMatch(training)!.group(1)!;
  return [for (final m in RegExp(r"'(oauthConsent\.\w+)'").allMatches(list)) m.group(1)!];
}

void main() {
  test('the list is web\'s TRAINING_READ, line for line, in every language', () {
    for (final MapEntry(key: tag, value: locale) in _locales.entries) {
      final src = File('$_webLib/i18n/locales/$tag.ts').readAsStringSync();
      String web(String key) {
        final m = RegExp('^\\s*"${RegExp.escape(key)}": ("(?:[^"\\\\]|\\\\.)*")', multiLine: true).firstMatch(src);
        return jsonDecode(m!.group(1)!) as String;
      }

      final l10n = lookupAppLocalizations(locale);
      final got = connectedAppAccess(l10n);
      expect([for (final (heading, _) in got) heading], [
        web('oauthConsent.canHeading'),
        web('oauthConsent.changeHeading'),
        web('oauthConsent.cannotHeading'),
      ], reason: tag);
      for (final (i, field) in ['can', 'change', 'cannot'].indexed) {
        final keys = _webKeys(field);
        expect(keys, isNotEmpty);
        expect(got[i].$2, [for (final k in keys) web(k)], reason: '$tag $field');
      }
      expect(l10n.connectedAppsAccessHeading, web('connectedApps.accessHeading'), reason: tag);
    }
  });

  testWidgets('a connected app\'s access opens to what it can see, change and never reach', (tester) async {
    await _pump(tester, const [_claude]);
    expect(find.text('Your races'), findsNothing);
    await tester.tap(find.text('What connected apps can see and change'));
    await tester.pumpAndSettle();
    for (final t in ['It can see', 'Your races', 'It can change', 'It cannot see or do', 'Your heart rate']) {
      expect(find.text(t), findsOneWidget);
    }
  });

  testWidgets('with no app connected there is no access list', (tester) async {
    await _pump(tester, const []);
    expect(find.byKey(const ValueKey('connected-apps-access')), findsNothing);
  });
}
