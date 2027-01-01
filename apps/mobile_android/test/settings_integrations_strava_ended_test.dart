import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/ble_heart_rate.dart';
import '../lib/ble_treadmill.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';
import '../lib/screens/settings_integrations_screen.dart';

/// A link the runner did not end says so on the Strava tile, dated, until they
/// connect again or close it (decisions § 3397).
class _FakeApi extends ApiClient {
  String? endedAt = '2026-12-20T12:00:00.123456+00:00';
  bool heldElsewhere = false;
  bool connected = false;
  Object? readFailure;
  bool offline = false;
  Object? closeFailure;
  final List<String> closed = [];
  final List<String> codes = [];

  @override
  String? get userId => 'u1';

  @override
  Future<List<IntegrationRow>> fetchIntegrations() async {
    if (offline) throw Exception('offline');
    return [
      if (connected)
        const IntegrationRow(id: 'i1', userId: 'u1', provider: 'strava'),
    ];
  }

  @override
  Future<int> countStravaTracksOwed() async => 0;

  @override
  Future<bool> fetchStravaRevokeUnconfirmed() async => false;

  @override
  Future<StravaEnd?> fetchStravaEnd() async {
    final f = readFailure;
    if (f != null) throw f;
    final at = endedAt;
    return at == null ? null : (at: at, heldElsewhere: heldElsewhere);
  }

  @override
  Future<void> dismissStravaEnd(String at) async {
    closed.add(at);
    final f = closeFailure;
    if (f != null) throw f;
    endedAt = null;
  }

  @override
  Future<StravaSyncResult> completeStravaOAuth({
    required String code,
    required String scope,
    required String redirectUri,
  }) async {
    codes.add(code);
    connected = true;
    return stravaSyncResultFromResponse({'complete': true});
  }
}

const _channel = MethodChannel('flutter_web_auth_2');
final _notice = find.byKey(const ValueKey('strava-ended'));

void main() {
  late AppLocalizations l10n;

  setUp(() => dotenv.loadFromString(envString: 'STRAVA_CLIENT_ID=789012'));
  tearDown(() => dotenv.loadFromString(isOptional: true));

  Future<void> open(WidgetTester tester, _FakeApi api) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = Preferences();
    await prefs.init();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettingsIntegrationsScreen(
          apiClient: api,
          heartRate: BleHeartRate(),
          treadmill: BleTreadmill(),
          preferences: prefs,
        ),
      ),
    );
    await tester.pumpAndSettle();
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  }

  testWidgets('says when it ended, and not again once closed', (tester) async {
    final api = _FakeApi();
    await open(tester, api);
    expect(find.text(l10n.integrationsStravaEnded('Dec 20, 2026')),
        findsOneWidget);
    expect(find.text(l10n.integrationsStravaConnectSubtitle), findsNothing);

    await tester.tap(find.text(l10n.commonDismiss));
    await tester.pumpAndSettle();
    expect(api.closed, ['2026-12-20T12:00:00.123456+00:00']);
    expect(_notice, findsNothing);
    expect(find.text(l10n.integrationsStravaConnectSubtitle), findsOneWidget);

    await open(tester, api);
    expect(_notice, findsNothing);
  });

  testWidgets('a connection that could not be read does not offer Connect',
      (tester) async {
    final api = _FakeApi()
      ..endedAt = null
      ..connected = true
      ..offline = true;
    await open(tester, api);
    expect(find.text(l10n.integrationsStravaConnectSubtitle), findsNothing);
    expect(find.text(l10n.asyncSwitchLoadFailed), findsOneWidget);

    api.offline = false;
    await tester.tap(find.byKey(const ValueKey('strava-unread')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.asyncSwitchLoadFailed), findsNothing);
    expect(find.byKey(const ValueKey('strava-menu')), findsOneWidget);
  });

  testWidgets('says to disconnect the other account when that one holds it',
      (tester) async {
    await open(tester, _FakeApi()..heldElsewhere = true);
    expect(find.text(l10n.integrationsStravaEndedElsewhere('Dec 20, 2026')),
        findsOneWidget);
    expect(find.text(l10n.integrationsStravaConnect), findsOneWidget);
    expect(find.text(l10n.commonDismiss), findsOneWidget);
  });

  testWidgets('a close that did not save is told again on the next visit',
      (tester) async {
    final api = _FakeApi()..closeFailure = Exception('offline');
    await open(tester, api);
    await tester.tap(find.text(l10n.commonDismiss));
    await tester.pumpAndSettle();
    expect(_notice, findsNothing);

    await open(tester, api);
    expect(_notice, findsOneWidget);
  });

  testWidgets('its Connect signs in, and connecting settles it',
      (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel,
        (call) async {
      if (call.method != 'authenticate') return null;
      final url = Uri.parse((call.arguments as Map)['url'] as String);
      return 'threkir://strava-callback?code=c1'
          '&state=${url.queryParameters['state']}';
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null));
    final api = _FakeApi();
    await open(tester, api);

    await tester.tap(find.text(l10n.integrationsStravaConnect));
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(api.codes, ['c1']);
    expect(_notice, findsNothing);
    expect(api.closed, isEmpty);
    expect(find.text(l10n.integrationsStravaFirstImportReach), findsOneWidget,
        reason: 'how far back it went, where the result is seen');
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('a connected Strava, and a read that failed, say nothing',
      (tester) async {
    await open(tester, _FakeApi()..connected = true);
    expect(_notice, findsNothing);
    expect(find.text(l10n.integrationsStravaFirstImportReach), findsNothing);

    await open(tester, _FakeApi()..readFailure = Exception('offline'));
    expect(_notice, findsNothing);
    expect(find.text(l10n.integrationsStravaConnectSubtitle), findsOneWidget);
  });

  testWidgets('fits a narrow phone at double text size', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final heldElsewhere in [false, true]) {
      await open(tester, _FakeApi()..heldElsewhere = heldElsewhere);
      expect(_notice, findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
