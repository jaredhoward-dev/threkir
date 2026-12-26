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

/// What the phone does with each way the Strava sign-in can come back
/// (decisions § 3345, § 3348). The fake sits at the browser session's
/// platform channel; the screen and the callback parser are real.
class _FakeApi extends ApiClient {
  Object? failure;
  Map<String, Object?> answer = {'complete': true};
  final List<String> codes = [];

  @override
  String? get userId => 'u1';

  @override
  Future<List<IntegrationRow>> fetchIntegrations() async => const [];

  @override
  Future<int> countStravaTracksOwed() async => 0;

  @override
  Future<StravaSyncResult> completeStravaOAuth({
    required String code,
    required String scope,
    required String redirectUri,
  }) async {
    codes.add(code);
    final f = failure;
    if (f != null) throw f;
    return stravaSyncResultFromResponse(answer);
  }
}

const _channel = MethodChannel('flutter_web_auth_2');

void main() {
  late _FakeApi api;
  late AppLocalizations l10n;
  late List<String> states;

  setUp(() {
    dotenv.loadFromString(envString: 'STRAVA_CLIENT_ID=789012');
    api = _FakeApi();
    states = [];
  });

  tearDown(() => dotenv.loadFromString(isOptional: true));

  /// Tap the tile with the browser session answering [answer], which is given
  /// the `state` the app sent.
  Future<void> connect(
    WidgetTester tester,
    String Function(String state) answer,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel,
        (call) async {
      if (call.method != 'authenticate') return null;
      final url = Uri.parse((call.arguments as Map)['url'] as String);
      final state = url.queryParameters['state']!;
      states.add(state);
      return answer(state);
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null));
    await tester
        .tap(find.widgetWithText(ListTile, l10n.integrationsStravaName));
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
  }

  Future<void> pumpScreen(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = Preferences();
    await prefs.init();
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

  Future<void> clearBanner(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 7));

  testWidgets('a denial on Strava says the sign-in was cancelled',
      (tester) async {
    await pumpScreen(tester);
    await connect(tester,
        (s) => 'threkir://strava-callback?error=access_denied&state=$s');

    expect(find.text(l10n.integrationsStravaCancelled), findsOneWidget);
    expect(api.codes, isEmpty);
    await clearBanner(tester);
  });

  testWidgets('closing the browser sheet is a cancel, not a failure',
      (tester) async {
    await pumpScreen(tester);
    await connect(
        tester,
        (_) => throw PlatformException(
            code: 'CANCELED', message: 'User canceled login'));

    expect(find.text(l10n.integrationsStravaCancelled), findsOneWidget);
    expect(find.textContaining(l10n.authErrorGeneric), findsNothing);
    await clearBanner(tester);
  });

  testWidgets('a state is good for the one attempt that minted it',
      (tester) async {
    await pumpScreen(tester);
    await connect(
        tester, (s) => 'threkir://strava-callback?code=first&state=$s');
    expect(api.codes, ['first']);
    await clearBanner(tester);

    await connect(tester,
        (_) => 'threkir://strava-callback?code=replay&state=${states.first}');
    expect(states.toSet(), hasLength(2));
    expect(api.codes, ['first']);
    expect(find.text(l10n.integrationsStravaCsrfMismatch), findsOneWidget);
    expect(find.textContaining('CSRF'), findsNothing);
    await clearBanner(tester);
  });

  testWidgets('a callback with no state is refused before the code is sent',
      (tester) async {
    await pumpScreen(tester);
    await connect(tester, (_) => 'threkir://strava-callback?code=forged');

    expect(api.codes, isEmpty);
    expect(find.text(l10n.integrationsStravaCsrfMismatch), findsOneWidget);
    await clearBanner(tester);
  });

  testWidgets('a failed exchange is worded, never shown as it came',
      (tester) async {
    api.failure = const StravaConnectFailure(StravaConnectError.codeRejected,
        code: 'strava_token_exchange_failed');
    await pumpScreen(tester);
    await connect(tester, (s) => 'threkir://strava-callback?code=c&state=$s');

    expect(
      find.text(l10n.integrationsStravaConnectFailed(
          l10n.integrationsStravaErrCodeRejected)),
      findsOneWidget,
    );
    expect(find.textContaining('strava_token_exchange_failed'), findsNothing);
    await clearBanner(tester);
  });

  testWidgets('a first import Strava throttled names the wait it gave',
      (tester) async {
    api.answer = {
      'imported': 3,
      'skipped': 1,
      'rate_limited': true,
      'retry_after_s': 420,
      'complete': false,
    };
    await pumpScreen(tester);
    await connect(tester, (s) => 'threkir://strava-callback?code=c&state=$s');

    expect(
      find.text(l10n.integrationsStravaConnectedPartialRateLimited(
          3, 1, 'about 7 minutes')),
      findsOneWidget,
    );
    await clearBanner(tester);
  });
}
