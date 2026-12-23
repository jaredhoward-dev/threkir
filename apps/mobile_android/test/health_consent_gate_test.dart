// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show UserProfileRow;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/health_consent_gate.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';
import '../lib/screens/run_screen.dart';
import 'three_button_nav_bar.dart';
import 'worst_case_layout.dart';

// Heart rate and the food log are kept only with health-data consent
// (decisions § 2514). These pin what a runner without it is told.

Widget _summary({VoidCallback? onGiveHealthConsent}) => Scaffold(
      body: FinishedSummary(
        distanceValue: '5.03',
        distanceUnit: 'km',
        timeValue: '28:41',
        movingValue: '27:12',
        primaryLabel: 'Avg pace',
        primaryValue: '5:42',
        primaryUnit: '/km',
        synced: true,
        syncError: null,
        onDone: () {},
        onGiveHealthConsent: onGiveHealthConsent,
      ),
    );

/// The phone just after a cold start: a stored session, and a consent read
/// that ends as [read] says. By default it never reaches the server.
class _OfflineApi extends ApiClient {
  _OfflineApi(this._userId, {this.read});

  final Future<bool> Function()? read;

  final String? _userId;

  @override
  String? get userId => _userId;

  @override
  Future<bool> fetchHealthDataConsented() async {
    if (_userId == null) return false;
    if (read != null) return read!();
    throw Exception('Failed host lookup');
  }
}

/// A signed-in account whose profile read answers as [profile] says.
class _ProfileApi extends ApiClient {
  _ProfileApi(this.profile);

  final Future<UserProfileRow?> Function() profile;

  @override
  String? get userId => 'user-a';

  @override
  Future<bool> fetchHealthDataConsented() async => true;

  @override
  Future<UserProfileRow?> fetchMyProfile() => profile();
}

UserProfileRow _profile({DateTime? consentAt}) => UserProfileRow(
      id: 'user-a',
      profilePrivate: false,
      shadowHidden: false,
      healthDataConsentAt: consentAt,
    );

Future<Preferences> _phoneRemembering(String? userId) async {
  SharedPreferences.setMockInitialValues(
      {if (userId != null) 'health_consent_on_record_for': userId});
  final prefs = Preferences();
  await prefs.init();
  return prefs;
}

void main() {
  group('finished run without health-data consent', () {
    testWidgets('says the heart rate was not saved and offers consent',
        (tester) async {
      var opened = 0;
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: _summary(onGiveHealthConsent: () => opened++),
      ));
      await tester.pump();
      final l10n = l10nFor(const Locale('en'));
      expect(find.text(l10n.runHeartRateNotSaved), findsOneWidget);
      final give = find.widgetWithText(TextButton, l10n.healthConsentGiveAction);
      await tester.ensureVisible(give);
      await tester.tap(give);
      expect(opened, 1);
    });

    testWidgets('a run whose heart rate was kept shows no note',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: _summary(),
      ));
      await tester.pump();
      expect(find.byKey(const Key('heart-rate-not-kept')), findsNothing);
    });

    worstCaseTestWidgets('Finished summary with the heart-rate note',
        (tester, locale) async {
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: _summary(onGiveHealthConsent: () {}),
      ));
      await tester.pump();
      final give = find.widgetWithText(
          TextButton, l10nFor(locale).healthConsentGiveAction);
      await tester.ensureVisible(give);
      await tester.pump();
      expectAboveNavBar(tester, give);
    });
  });

  group('logging food without health-data consent', () {
    testWidgets('asks first, and Cancel stores nothing', (tester) async {
      bool? allowed;
      await openSheetOverNavBar(tester, (context) async {
        allowed = await ensureFoodLogConsent(context,
            api: null, settingsSync: null, preferences: null);
      }, size: kNarrowPhone, textScale: 2);
      final l10n = l10nFor(const Locale('en'));
      expect(find.text(l10n.healthConsentFoodTitle), findsOneWidget);
      expect(find.text(l10n.healthConsentFoodBody), findsOneWidget);
      expectAboveNavBar(
          tester, find.widgetWithText(TextButton, l10n.healthConsentGiveAction));
      await tester.tap(find.widgetWithText(TextButton, l10n.commonCancel));
      await tester.pumpAndSettle();
      expect(allowed, isFalse);
    });

    testWidgets('a second ask while one is open opens no second dialog',
        (tester) async {
      final results = <bool>[];
      await openSheetOverNavBar(tester, (context) async {
        final first = ensureFoodLogConsent(context,
            api: null, settingsSync: null, preferences: null);
        results.add(await ensureFoodLogConsent(context,
            api: null, settingsSync: null, preferences: null));
        results.add(await first);
      });
      final l10n = l10nFor(const Locale('en'));
      expect(find.text(l10n.healthConsentFoodTitle), findsOneWidget);
      expect(results, [false]);
      await tester.tap(find.widgetWithText(TextButton, l10n.commonCancel));
      await tester.pumpAndSettle();
      expect(results, [false, false]);
      expect(find.text(l10n.healthConsentFoodTitle), findsNothing);
    });

    testWidgets('signed out counts as no consent', (tester) async {
      expect(await healthDataConsented(null), isFalse);
    });
  });

  group('logging food when consent cannot be read', () {
    Future<bool?> ask(
      WidgetTester tester, {
      required ApiClient api,
      required Preferences? preferences,
    }) async {
      bool? allowed;
      await openSheetOverNavBar(tester, (context) async {
        allowed = await ensureFoodLogConsent(context,
            api: api, settingsSync: null, preferences: preferences);
      });
      return allowed;
    }

    Finder dialog() =>
        find.text(l10nFor(const Locale('en')).healthConsentFoodTitle);

    testWidgets('the account whose last answer was yes logs without a dialog',
        (tester) async {
      final allowed = await ask(tester,
          api: _OfflineApi('user-a'),
          preferences: await _phoneRemembering('user-a'));
      expect(dialog(), findsNothing);
      expect(allowed, isTrue);
    });

    Future<void> expectRefused(
        WidgetTester tester, ApiClient api, Preferences? prefs) async {
      await ask(tester, api: api, preferences: prefs);
      expect(dialog(), findsOneWidget);
      await tester.tap(find.text(l10nFor(const Locale('en')).commonCancel));
      await tester.pumpAndSettle();
    }

    testWidgets('an account no answer was ever read for is refused',
        (tester) async {
      await expectRefused(
          tester, _OfflineApi('user-a'), await _phoneRemembering(null));
    });

    testWidgets("another account's yes is not carried across", (tester) async {
      await expectRefused(
          tester, _OfflineApi('user-b'), await _phoneRemembering('user-a'));
    });

    testWidgets('signed out is refused whatever the phone holds',
        (tester) async {
      await expectRefused(
          tester, _OfflineApi(null), await _phoneRemembering('user-a'));
    });

    testWidgets("the server's no beats a remembered yes", (tester) async {
      await expectRefused(
          tester,
          _OfflineApi('user-a', read: () async => false),
          await _phoneRemembering('user-a'));
    });

    testWidgets('a read that hangs gives way to the remembered yes in 3 s',
        (tester) async {
      bool? allowed;
      final api =
          _OfflineApi('user-a', read: () => Completer<bool>().future);
      final prefs = await _phoneRemembering('user-a');
      await openSheetOverNavBar(tester, (context) async {
        allowed = await ensureFoodLogConsent(context,
            api: api, settingsSync: null, preferences: prefs);
      });
      expect(allowed, isNull);
      await tester.pump(const Duration(seconds: 3));
      expect(allowed, isTrue);
      expect(dialog(), findsNothing);
    });

    testWidgets('an answer withdrawn while the read hangs is not used',
        (tester) async {
      final api =
          _OfflineApi('user-a', read: () => Completer<bool>().future);
      final prefs = await _phoneRemembering('user-a');
      await openSheetOverNavBar(tester, (context) async {
        await ensureFoodLogConsent(context,
            api: api, settingsSync: null, preferences: prefs);
      });
      await prefs.recordHealthConsentAnswer('user-a', null);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(dialog(), findsOneWidget);
      await tester.tap(find.text(l10nFor(const Locale('en')).commonCancel));
      await tester.pumpAndSettle();
    });

    testWidgets('every other caller still sees an unread answer as unknown',
        (tester) async {
      registerActivePreferences(await _phoneRemembering('user-a'));
      addTearDown(resetActivePreferencesForTest);
      expect(await healthDataConsented(_OfflineApi('user-a')), isNull);
    });
  });

  group('sending a meal photo', () {
    final l10n = l10nFor(const Locale('en'));

    Future<List<bool>> ask(WidgetTester tester, ApiClient api) async {
      final answers = <bool>[];
      final prefs = await _phoneRemembering('user-a');
      await openSheetOverNavBar(tester, (context) async {
        answers.add(await ensureMealPhotoConsent(context,
            api: api, settingsSync: null, preferences: prefs));
      });
      return answers;
    }

    testWidgets('goes ahead on a yes the server gives now', (tester) async {
      final answers = await ask(tester,
          _ProfileApi(() async => _profile(consentAt: DateTime.utc(2026))));
      expect(answers, [true]);
    });

    testWidgets('a consent withdrawn elsewhere is asked for again',
        (tester) async {
      final answers = await ask(tester, _ProfileApi(() async => _profile()));
      expect(find.text(l10n.healthConsentFoodTitle), findsOneWidget);
      await tester.tap(find.text(l10n.commonCancel));
      await tester.pumpAndSettle();
      expect(answers, [false]);
    });

    testWidgets('a read that hangs is a no, and says a photo cannot be logged',
        (tester) async {
      final answers = await ask(
          tester, _ProfileApi(() => Completer<UserProfileRow?>().future));
      expect(answers, isEmpty);
      await tester.pump(const Duration(seconds: 10));
      await tester.pump();
      expect(answers, [false]);
      expect(find.text(l10n.healthConsentFoodTitle), findsNothing);
      expect(find.text(l10n.platePhotoErrorUnavailable), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('the health-consent answer kept on the phone', () {
    late Preferences prefs;

    setUp(() async {
      prefs = await _phoneRemembering(null);
      rememberHealthConsentAnswers(prefs);
    });
    tearDown(() => ApiClient.onHealthDataConsentAnswer = null);

    Future<void> answer(String userId, bool? consented) async {
      ApiClient.onHealthDataConsentAnswer!(userId, consented);
      await pumpEventQueue();
    }

    test('a yes survives a restart, for that account only', () async {
      await answer('user-a', true);
      final restarted = Preferences();
      await restarted.init();
      expect(restarted.healthConsentOnRecord('user-a'), isTrue);
      expect(restarted.healthConsentOnRecord('user-b'), isFalse);
      expect(restarted.healthConsentOnRecord(''), isFalse);
    });

    test('a no and a forgotten answer both clear it at once', () async {
      for (final gone in [false, null]) {
        await answer('user-a', true);
        ApiClient.onHealthDataConsentAnswer!('user-a', gone);
        expect(prefs.healthConsentOnRecord('user-a'), isFalse);
      }
    });

    test('sign-out clears it, and so account deletion, which signs out',
        () async {
      await answer('user-a', true);
      await prefs.resetAccountScopedPrefs();
      expect(prefs.healthConsentOnRecord('user-a'), isFalse);
      final sp = await SharedPreferences.getInstance();
      expect(sp.containsKey('health_consent_on_record_for'), isFalse);
    });

    test('main.dart listens before it builds the client', () {
      final src = File('lib/main.dart').readAsStringSync();
      final listen = src.indexOf('rememberHealthConsentAnswers(prefs);');
      expect(listen, isNonNegative);
      expect(listen, lessThan(src.indexOf('api = ApiClient();')));
    });
  });
}
