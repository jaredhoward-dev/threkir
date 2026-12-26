import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show AppMenuButton;
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/ble_heart_rate.dart';
import '../lib/ble_treadmill.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';
import '../lib/screens/run_screen.dart'
    show runCountdownShowing, runRecordingActive, runSummaryShowing;
import '../lib/screens/settings_integrations_screen.dart';

/// Disconnecting Strava goes through the `strava-import` function, which can
/// refuse or fail where the old row delete could not. The runner has to be
/// told, in words, and the card has to stay connected: the grant is still
/// live at Strava.
class _FakeApi extends ApiClient {
  Object? failure;
  DisconnectOutcome outcome = DisconnectOutcome.done;
  bool connected = true;
  bool failReread = false;
  Completer<void>? gate;
  String? user = 'u1';
  final List<String> disconnects = [];
  bool revokeUnconfirmed = false;
  int cleared = 0;

  @override
  Future<bool> fetchStravaRevokeUnconfirmed() async => revokeUnconfirmed;

  @override
  Future<void> clearStravaRevokeUnconfirmed() async {
    cleared++;
    revokeUnconfirmed = false;
  }

  @override
  String? get userId => user;

  @override
  Future<List<IntegrationRow>> fetchIntegrations() async {
    if (failReread && disconnects.isNotEmpty) throw Exception('offline');
    return [
      if (connected)
        IntegrationRow(
          id: 'i1',
          userId: 'u1',
          provider: 'strava',
          lastSyncAt: DateTime.utc(2026, 5, 10, 8),
        ),
    ];
  }

  @override
  Future<int> countStravaTracksOwed() async => 0;

  @override
  Future<DisconnectOutcome> disconnectIntegration(String provider) async {
    disconnects.add(provider);
    await gate?.future;
    final f = failure;
    if (f != null) throw f;
    connected = false;
    revokeUnconfirmed = outcome == DisconnectOutcome.grantMayRemain;
    return outcome;
  }
}

Future<AppLocalizations> _pump(WidgetTester tester, _FakeApi api) async {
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
  return AppLocalizations.delegate.load(const Locale('en'));
}

Future<void> _disconnect(WidgetTester tester, AppLocalizations l10n) async {
  await tester.tap(find.byType(AppMenuButton));
  await tester.pumpAndSettle();
  await tester.tap(find.text(l10n.integrationsDisconnect));
  await tester.pumpAndSettle();
  await tester.tap(
    find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(l10n.integrationsDisconnect),
    ),
  );
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('a disconnect the function refuses is worded, not shown as a code',
      (tester) async {
    final api = _FakeApi()
      ..failure = const StravaConnectFailure(
        StravaConnectError.signedOut,
        code: 'unauthorized',
      );
    final l10n = await _pump(tester, api);
    await _disconnect(tester, l10n);

    expect(api.disconnects, ['strava']);
    expect(
      find.text(l10n.integrationsDisconnectFailed(l10n.authErrorNotSignedIn)),
      findsOneWidget,
    );
    expect(find.textContaining('unauthorized'), findsNothing);
    expect(find.text(l10n.integrationsStravaDisconnected), findsNothing);
    expect(find.byType(AppMenuButton), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a disconnect that fails any other way says it failed',
      (tester) async {
    final api = _FakeApi()..failure = Exception('internal_detail');
    final l10n = await _pump(tester, api);
    await _disconnect(tester, l10n);

    expect(
      find.text(l10n.integrationsDisconnectFailed(l10n.authErrorGeneric)),
      findsOneWidget,
    );
    expect(find.textContaining('internal_detail'), findsNothing);
    expect(find.byType(AppMenuButton), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a disconnect that succeeds says so and the card offers Connect',
      (tester) async {
    final api = _FakeApi();
    final l10n = await _pump(tester, api);
    await _disconnect(tester, l10n);

    expect(api.disconnects, ['strava']);
    expect(find.text(l10n.integrationsStravaDisconnected), findsOneWidget);
    expect(find.byType(AppMenuButton), findsNothing);

    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a disconnect the server could not finish says Strava is still '
      'connected', (tester) async {
    final api = _FakeApi()
      ..failure = const StravaDisconnectUnfinished('vault_cleanup_failed');
    final l10n = await _pump(tester, api);
    await _disconnect(tester, l10n);

    expect(
      find.text(l10n.integrationsDisconnectFailed(
          l10n.integrationsStravaErrDisconnectUnfinished)),
      findsOneWidget,
    );
    expect(find.textContaining('vault_cleanup_failed'), findsNothing);
    expect(find.byType(AppMenuButton), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a revoke Strava did not confirm says where to remove the app',
      (tester) async {
    final launched = <String>[];
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'launch') {
        launched.add((call.arguments as Map)['url'] as String);
      }
      return true;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    final api = _FakeApi()..outcome = DisconnectOutcome.grantMayRemain;
    final l10n = await _pump(tester, api);
    await _disconnect(tester, l10n);
    await tester.pumpAndSettle();

    expect(find.text(l10n.integrationsStravaGrantBody), findsOneWidget);
    expect(find.textContaining('strava.com/settings/apps'), findsOneWidget);
    expect(find.text(l10n.integrationsStravaDisconnected), findsNothing);

    await tester.tap(find.text(l10n.integrationsStravaGrantOpen));
    await tester.pumpAndSettle();
    expect(launched, [kStravaAppsUrl]);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(AppMenuButton), findsNothing);
    expect(api.cleared, 1);
  });

  testWidgets('a failed re-read does not leave the tile connected',
      (tester) async {
    final api = _FakeApi()..failReread = true;
    final l10n = await _pump(tester, api);
    await _disconnect(tester, l10n);

    expect(find.text(l10n.integrationsStravaDisconnected), findsOneWidget);
    expect(find.byType(AppMenuButton), findsNothing);

    await tester.pump(const Duration(seconds: 4));
  });

  group('a revoke left unconfirmed when the app was closed', () {
    testWidgets('is said on the next visit, and not again once closed',
        (tester) async {
      final api = _FakeApi()
        ..connected = false
        ..revokeUnconfirmed = true;
      final l10n = await _pump(tester, api);
      expect(find.text(l10n.integrationsStravaGrantBody), findsOneWidget);
      expect(api.cleared, 0);

      await tester.tap(find.text(l10n.importResultClose));
      await tester.pumpAndSettle();
      expect(api.cleared, 1);

      await tester.pumpWidget(const SizedBox());
      await _pump(tester, api);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('is left for its own account when another signs in',
        (tester) async {
      addTearDown(() => runRecordingActive.value = false);
      runRecordingActive.value = true;
      final api = _FakeApi()
        ..connected = false
        ..revokeUnconfirmed = true;
      await _pump(tester, api);
      api.user = 'u2';
      runRecordingActive.value = false;
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(api.cleared, 0);
    });
  });

  group('leaving the screen before Strava answers', () {
    Future<(AppLocalizations, _FakeApi)> leaveMidDisconnect(
        WidgetTester tester) async {
      final api = _FakeApi()
        ..outcome = DisconnectOutcome.grantMayRemain
        ..gate = Completer<void>();
      final l10n = await _pump(tester, api);
      await _disconnect(tester, l10n);
      expect(api.disconnects, ['strava']);

      unawaited(tester
          .state<NavigatorState>(find.byType(Navigator))
          .pushReplacement(MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('elsewhere')))));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsIntegrationsScreen), findsNothing);
      return (l10n, api);
    }

    testWidgets('still says the app may be listed, and opens the page',
        (tester) async {
      final launched = <String>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
          (call) async {
        if (call.method == 'launch') {
          launched.add((call.arguments as Map)['url'] as String);
        }
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));

      final (l10n, api) = await leaveMidDisconnect(tester);
      api.gate!.complete();
      await tester.pumpAndSettle();

      expect(find.text(l10n.integrationsStravaGrantBody), findsOneWidget);
      await tester.tap(find.text(l10n.integrationsStravaGrantOpen));
      await tester.pumpAndSettle();
      expect(launched, [kStravaAppsUrl]);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('elsewhere'), findsOneWidget);
    });

    testWidgets('shares the address when the page will not open',
        (tester) async {
      final shared = <String>[];
      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      const share = MethodChannel('dev.fluttercommunity.plus/share');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(launcher, (call) async => false);
      messenger.setMockMethodCallHandler(share, (call) async {
        shared.add((call.arguments as Map)['text'] as String);
        return 'dev.fluttercommunity.plus/share/unavailable';
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(launcher, null);
        messenger.setMockMethodCallHandler(share, null);
      });

      final (l10n, api) = await leaveMidDisconnect(tester);
      api.gate!.complete();
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.integrationsStravaGrantOpen));
      await tester.pumpAndSettle();
      expect(shared, [kStravaAppsUrl]);
    });

    void endRunAfterTest() => addTearDown(() {
          runCountdownShowing.value = false;
          runRecordingActive.value = false;
          runSummaryShowing.value = false;
        });

    testWidgets('waits for a run started meanwhile, from its countdown to its '
        'summary', (tester) async {
      endRunAfterTest();
      final (l10n, api) = await leaveMidDisconnect(tester);
      runCountdownShowing.value = true;
      api.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      runRecordingActive.value = true;
      runCountdownShowing.value = false;
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      runSummaryShowing.value = true;
      runRecordingActive.value = false;
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      runSummaryShowing.value = false;
      await tester.pumpAndSettle();
      expect(find.text(l10n.integrationsStravaGrantBody), findsOneWidget);

      await tester.tap(find.text(l10n.importResultClose));
      await tester.pumpAndSettle();
      runRecordingActive.value = true;
      runRecordingActive.value = false;
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('keeps waiting when a second run starts as the first ends',
        (tester) async {
      endRunAfterTest();
      final (l10n, api) = await leaveMidDisconnect(tester);
      runRecordingActive.value = true;
      api.gate!.complete();
      await tester.pumpAndSettle();

      runRecordingActive.value = false;
      runRecordingActive.value = true;
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      runRecordingActive.value = false;
      await tester.pumpAndSettle();
      expect(find.text(l10n.integrationsStravaGrantBody), findsOneWidget);
    });

    testWidgets('says nothing to an account signed in during the run',
        (tester) async {
      endRunAfterTest();
      final (_, api) = await leaveMidDisconnect(tester);
      runRecordingActive.value = true;
      api.gate!.complete();
      await tester.pumpAndSettle();
      api.user = 'u2';
      runRecordingActive.value = false;
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('reopening the screen while it waits out a run asks once',
        (tester) async {
      endRunAfterTest();
      final (l10n, api) = await leaveMidDisconnect(tester);
      runRecordingActive.value = true;
      api.gate!.complete();
      await tester.pumpAndSettle();

      await _pump(tester, api);
      runRecordingActive.value = false;
      await tester.pumpAndSettle();
      expect(find.text(l10n.integrationsStravaGrantBody), findsOneWidget);
      await tester.tap(find.text(l10n.importResultClose));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(api.cleared, 1);
    });

    testWidgets('says a failed disconnect wherever the runner is, after a run',
        (tester) async {
      endRunAfterTest();
      final (l10n, api) = await leaveMidDisconnect(tester);
      api.failure = const StravaDisconnectUnfinished('stamp_failed');
      final failed = find.text(l10n.integrationsDisconnectFailed(
          l10n.integrationsStravaErrDisconnectUnfinished));
      runRecordingActive.value = true;
      api.gate!.complete();
      await tester.pumpAndSettle();
      expect(failed, findsNothing);

      runRecordingActive.value = false;
      await tester.pump();
      await tester.pump();
      expect(failed, findsOneWidget);
      expect(find.text('elsewhere'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      expect(failed, findsNothing);
    });

    testWidgets('says no failed disconnect to another account', (tester) async {
      final (_, api) = await leaveMidDisconnect(tester);
      api
        ..failure = Exception('offline')
        ..user = 'u2';
      api.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('Strava'), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('says nothing to another account', (tester) async {
      final (_, api) = await leaveMidDisconnect(tester);
      api.user = 'u2';
      api.gate!.complete();
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
    });
  });
}
