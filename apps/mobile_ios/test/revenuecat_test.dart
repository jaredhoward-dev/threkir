import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:purchases_flutter/purchases_flutter.dart'
    show
        CustomerInfo,
        EntitlementInfo,
        EntitlementInfos,
        IntroEligibilityStatus,
        IntroductoryPrice,
        PackageType,
        PeriodUnit,
        PurchasesErrorCode;

import '../lib/revenuecat.dart';
import '../lib/store_links.dart';
import 'pro_plan_fixtures.dart';

CustomerInfo customerWithActive(Map<String, EntitlementInfo> active) =>
    CustomerInfo(
      EntitlementInfos(active, active),
      const {},
      const [],
      const [],
      const [],
      '2026-10-01T00:00:00Z',
      'user-1',
      const {},
      '2026-10-14T00:00:00Z',
    );

EntitlementInfo activeEntitlement(
  String identifier, {
  String productIdentifier = 'pro_monthly',
  bool isActive = true,
  bool willRenew = true,
  String? expirationDate = '2026-11-14T00:00:00Z',
}) =>
    EntitlementInfo(
      identifier,
      isActive,
      willRenew,
      '2026-10-14T00:00:00Z',
      '2026-10-14T00:00:00Z',
      productIdentifier,
      true,
      expirationDate: expirationDate,
    );

void main() {
  setUpAll(() {
    // No env keys → wrapper reports unconfigured. Tests that need to
    // simulate the configured state pass a `keyOverride`.
    dotenv.loadFromString(isOptional: true);
  });

  tearDown(resetRevenueCatStateForTest);

  group('isRevenueCatConfigured', () {
    test('false when no platform key is in dotenv.env', () {
      expect(isRevenueCatConfigured(), isFalse);
    });

    test('true when keyOverride is non-empty', () {
      expect(
        isRevenueCatConfigured(keyOverride: 'rc_test_key'),
        isTrue,
      );
    });

    test('false when keyOverride is empty', () {
      expect(isRevenueCatConfigured(keyOverride: ''), isFalse);
    });
  });

  group('configureRevenueCat', () {
    test('returns false when no API key is provided', () async {
      final ok = await configureRevenueCat('user-1');
      expect(ok, isFalse);
    });

    test('keyOverride is honoured for tests', () async {
      // Without a key override, the wrapper has nothing to feed into
      // Purchases.configure. We can't actually init the SDK in a
      // headless test (no platform channel), so the path under test
      // here is: "given a key, the wrapper tries to configure and
      // surfaces the failure as false". An exception inside
      // Purchases.configure is swallowed and false is returned.
      final ok = await configureRevenueCat(
        'user-1',
        keyOverride: 'rc_test_key',
      );
      // Headless test → MissingPluginException inside Purchases →
      // wrapper catches and returns false. The contract under test is
      // "no crashes on a host-test runner".
      expect(ok, isFalse);
    });

    test('the SDK is set up once, and a second user is a logIn', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('purchases_flutter');
      final calls = <String>[];
      final users = <Object?>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        users.add((call.arguments as Map)['appUserId'] ??
            (call.arguments as Map)['appUserID']);
        if (call.method != 'logIn') return null;
        return {
          'created': false,
          'customerInfo': {
            'entitlements': {'all': <String, Object?>{}, 'active': <String, Object?>{}},
            'allPurchaseDates': <String, Object?>{},
            'activeSubscriptions': <String>[],
            'allPurchasedProductIdentifiers': <String>[],
            'nonSubscriptionTransactions': <Object?>[],
            'firstSeen': '2026-10-01T00:00:00Z',
            'originalAppUserId': 'user-2',
            'allExpirationDates': <String, Object?>{},
            'requestDate': '2026-10-14T00:00:00Z',
          },
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      expect(await configureRevenueCat('user-1', keyOverride: 'k'), isTrue);
      expect(await configureRevenueCat('user-1', keyOverride: 'k'), isTrue);
      expect(await configureRevenueCat('user-2', keyOverride: 'k'), isTrue);
      expect(await configureRevenueCat('user-2', keyOverride: 'k'), isTrue);

      expect(calls, ['setupPurchases', 'logIn']);
      expect(users, ['user-1', 'user-2']);
    });

    test('two reads racing on a cold start set the SDK up once', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      resetRevenueCatConfigurationForTest();
      addTearDown(resetRevenueCatConfigurationForTest);
      const channel = MethodChannel('purchases_flutter');
      final calls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        await Future<void>.delayed(Duration.zero);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final results = await Future.wait([
        configureRevenueCat('user-1', keyOverride: 'k'),
        configureRevenueCat('user-1', keyOverride: 'k'),
        configureRevenueCat('user-1', keyOverride: 'k'),
      ]);

      expect(results, [true, true, true]);
      expect(calls, ['setupPurchases']);
    });
  });

  group('startProCheckout', () {
    test('returns PurchaseResult.notConfigured when SDK has no API key',
        () async {
      final r = await startProCheckout('user-1', plan: ProPlan.annual);
      expect(r, PurchaseResult.notConfigured);
    });
  });

  group('purchaseResultForError', () {
    test('a dismissed sheet is a cancel, not a failure', () {
      expect(purchaseResultForError(PurchasesErrorCode.purchaseCancelledError),
          PurchaseResult.cancelled);
    });

    test('a payment the store has not collected yet is pending', () {
      expect(purchaseResultForError(PurchasesErrorCode.paymentPendingError),
          PurchaseResult.pending);
    });

    test('billing switched off or a product not sold here is unavailable', () {
      expect(purchaseResultForError(PurchasesErrorCode.purchaseNotAllowedError),
          PurchaseResult.unavailable);
      expect(
          purchaseResultForError(
              PurchasesErrorCode.productNotAvailableForPurchaseError),
          PurchaseResult.unavailable);
    });

    test('a store or network problem is a failure worth retrying', () {
      for (final code in [
        PurchasesErrorCode.storeProblemError,
        PurchasesErrorCode.networkError,
        PurchasesErrorCode.unknownError,
      ]) {
        expect(purchaseResultForError(code), PurchaseResult.failed);
      }
    });
  });

  group('reclaimOwnedPro', () {
    test('an owned purchase that restores Pro counts as purchased', () async {
      expect(
        await reclaimOwnedPro(() async => customerWithActive(
            {proEntitlementId: activeEntitlement(proEntitlementId)})),
        PurchaseResult.purchased,
      );
    });

    test('a restore that brings back no Pro is a failure', () async {
      expect(await reclaimOwnedPro(() async => customerWithActive(const {})),
          PurchaseResult.failed);
    });

    test('a restore that throws is a failure, not a crash', () async {
      expect(await reclaimOwnedPro(() async => throw StateError('offline')),
          PurchaseResult.failed);
    });
  });

  group('pickProPackage', () {
    final both = proOfferings([proMonthlyPackage, proAnnualPackage]);

    test('the annual plan buys the annual package', () {
      expect(pickProPackage(both, ProPlan.annual), proAnnualPackage);
    });

    test('the monthly plan buys the monthly package', () {
      expect(pickProPackage(both, ProPlan.monthly), proMonthlyPackage);
    });

    test('never substitutes the other plan for a missing one', () {
      final monthlyOnly = proOfferings([proMonthlyPackage]);
      expect(pickProPackage(monthlyOnly, ProPlan.annual), isNull);
      expect(pickProPackage(monthlyOnly, ProPlan.monthly), proMonthlyPackage);
    });

    test('no current offering buys nothing', () {
      expect(pickProPackage(proOfferings(const []), ProPlan.monthly), isNull);
    });
  });

  group('proPlanOptions', () {
    test('both plans: annual is listed first and is the default', () {
      final options =
          proPlanOptions(proOfferings([proMonthlyPackage, proAnnualPackage]));
      expect(options.plans, [ProPlan.annual, ProPlan.monthly]);
      expect(options.defaultPlan, ProPlan.annual);
      expect(options.savingPercent, 33);
    });

    test('a single package is the only plan, with no saving to state', () {
      final options = proPlanOptions(proOfferings([proMonthlyPackage]));
      expect(options.plans, [ProPlan.monthly]);
      expect(options.defaultPlan, ProPlan.monthly);
      expect(options.savingPercent, isNull);
    });

    test('custom-typed packages are recognised by identifier', () {
      final monthly = proPackage('pro_monthly', PackageType.custom,
          price: 9.99, priceString: r'$9.99');
      final yearly = proPackage('pro_yearly', PackageType.custom,
          price: 79.99, priceString: r'$79.99');
      final options = proPlanOptions(proOfferings([yearly, monthly]));
      expect(options.monthly, monthly);
      expect(options.annual, yearly);
    });

    test('an unrecognisable single package is sold as the monthly plan', () {
      final odd = proPackage('pro', PackageType.custom,
          price: 9.99, priceString: r'$9.99');
      final options = proPlanOptions(proOfferings([odd]));
      expect(options.plans, [ProPlan.monthly]);
      expect(options.monthly, odd);
    });

    test('no packages means no plans', () {
      final options = proPlanOptions(proOfferings(const []));
      expect(options.plans, isEmpty);
      expect(options.defaultPlan, isNull);
    });

    test('no saving is stated across two currencies', () {
      final eurAnnual = proPackage(r'$rc_annual', PackageType.annual,
          price: 79.99, priceString: '79,99 €', currencyCode: 'EUR');
      final options =
          proPlanOptions(proOfferings([proMonthlyPackage, eurAnnual]));
      expect(options.savingPercent, isNull);
    });
  });

  group('proIntroOffer', () {
    test('reads a free trial', () {
      final offer =
          proIntroOffer(proAnnualWithIntro(sevenDayTrial).storeProduct)!;
      expect(offer.free, isTrue);
      expect(offer.unit, PeriodUnit.day);
      expect(offer.totalUnits, 7);
    });

    test('reads a price charged each month for three months', () {
      final offer = proIntroOffer(proMonthlyWithIntro(const IntroductoryPrice(
              4.99, r'$4.99', 'P1M', 3, PeriodUnit.month, 1))
          .storeProduct)!;
      expect(offer.free, isFalse);
      expect(offer.priceString, r'$4.99');
      expect(offer.cycles, 3);
      expect(offer.totalUnits, 3);
    });

    test('a product with no intro offer has none', () {
      expect(proIntroOffer(proAnnualPackage.storeProduct), isNull);
    });

    test('an offer with an unknown period is not described', () {
      expect(
        proIntroOffer(proMonthlyWithIntro(const IntroductoryPrice(
                0, r'$0.00', '', 1, PeriodUnit.unknown, 7))
            .storeProduct),
        isNull,
      );
    });

    test('a price charged every two weeks has no per-unit wording', () {
      expect(
        proIntroOffer(proMonthlyWithIntro(const IntroductoryPrice(
                2.99, r'$2.99', 'P2W', 3, PeriodUnit.week, 2))
            .storeProduct),
        isNull,
      );
    });
  });

  group('introEligiblePlans', () {
    final options = ProPlanOptions(
      monthly: proMonthlyPackage,
      annual: proAnnualWithIntro(sevenDayTrial),
    );

    test('Android trusts the offer Play returned', () {
      expect(introEligiblePlans(options, ios: false), {ProPlan.annual});
    });

    test('iOS shows the offer only on an explicit Eligible', () {
      expect(
        introEligiblePlans(options, ios: true, iosEligibility: {
          'pro_annual': IntroEligibilityStatus.introEligibilityStatusEligible,
        }),
        {ProPlan.annual},
      );
    });

    test('iOS shows the full price when eligibility is unknown, refused or '
        'missing', () {
      for (final status in [
        IntroEligibilityStatus.introEligibilityStatusUnknown,
        IntroEligibilityStatus.introEligibilityStatusIneligible,
      ]) {
        expect(
          introEligiblePlans(options,
              ios: true, iosEligibility: {'pro_annual': status}),
          isEmpty,
        );
      }
      expect(introEligiblePlans(options, ios: true), isEmpty);
    });

    test('introOfferFor answers only for an eligible plan', () {
      expect(options.introOfferFor(ProPlan.annual), isNull);
      final eligible = options.withIntroEligible({ProPlan.annual});
      expect(eligible.introOfferFor(ProPlan.annual)?.free, isTrue);
      expect(eligible.introOfferFor(ProPlan.monthly), isNull);
      expect(eligible.monthly, options.monthly);
      expect(eligible.annual, options.annual);
    });
  });

  group('annualSavingPercent', () {
    test('rounds down so the saving is never overstated', () {
      // 1 - 79.99 / 119.88 = 33.27%.
      expect(annualSavingPercent(9.99, 79.99), 33);
      // 1 - 9,800 / 14,400 = 31.94%: rounding would claim 32.
      expect(annualSavingPercent(1200, 9800), 31);
    });

    test('an exact percentage is not floored below itself', () {
      expect(annualSavingPercent(10, 90), 25);
      expect(annualSavingPercent(10, 60), 50);
    });

    test('no saving when the year costs as much as twelve months or more', () {
      expect(annualSavingPercent(9.99, 119.88), isNull);
      expect(annualSavingPercent(9.99, 130), isNull);
    });

    test('a saving under one percent is not stated', () {
      expect(annualSavingPercent(10, 119.5), isNull);
    });

    test('a zero or negative price states nothing', () {
      expect(annualSavingPercent(0, 79.99), isNull);
      expect(annualSavingPercent(9.99, 0), isNull);
    });
  });

  group('proEntitlementFrom', () {
    // The identifier the RevenueCat project defines for Pro. Spelled out
    // rather than read from proEntitlementId: a fixture built from the
    // constant agrees with the code whatever the constant says, which is
    // how a wrong id once shipped with every test green.
    const dashboardId = 'threkir_pro';

    test('the code reads the entitlement the RevenueCat project defines', () {
      expect(proEntitlementId, dashboardId);
    });

    test('an active threkir_pro entitlement is Pro, with its plan and renewal',
        () {
      final e = proEntitlementFrom(customerWithActive({
        dashboardId: activeEntitlement(dashboardId,
            productIdentifier: 'pro_annual:annual', willRenew: false),
      }));
      expect(e, isNotNull);
      expect(e!.plan, ProPlan.annual);
      expect(e.expiresAt, DateTime.utc(2026, 11, 14));
      expect(e.willRenew, isFalse);
    });

    test('an entitlement under any other identifier is not Pro', () {
      expect(
        proEntitlementFrom(customerWithActive({
          'pro': activeEntitlement('pro'),
        })),
        isNull,
      );
    });

    test('no active entitlement is not Pro', () {
      expect(proEntitlementFrom(customerWithActive(const {})), isNull);
    });

    test('an inactive entry is not Pro', () {
      expect(
        proEntitlementFrom(customerWithActive({
          dashboardId: activeEntitlement(dashboardId, isActive: false),
        })),
        isNull,
      );
    });
  });

  group('loadProPlans', () {
    test('returns null when SDK has no API key', () async {
      // Unconfigured build: the Pro tile falls back to the $9.99 USD list
      // price + regional note.
      expect(await loadProPlans('user-1'), isNull);
    });
  });

  group('managementUrl', () {
    test('returns null when SDK has no API key', () async {
      final url = await managementUrl('user-1');
      expect(url, isNull);
    });
  });

  group('resolveManageSubscriptionUrl', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('falls back to the web page on Android when the SDK has no key',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(await resolveManageSubscriptionUrl('user-1'), webUpgradeUrl());
    });

    test('falls back to Apple, not the page that sells Pro, on iOS',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(
        await resolveManageSubscriptionUrl('user-1'),
        appleSubscriptionsUrl,
      );
    });

    test('a signed-out caller gets the fallback without reaching the SDK',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(
        await resolveManageSubscriptionUrl(null, keyOverride: 'rc_test_key'),
        appleSubscriptionsUrl,
      );
    });
  });

  group('proPlanForProduct', () {
    test('names the App Store products', () {
      expect(proPlanForProduct('pro_monthly'), ProPlan.monthly);
      expect(proPlanForProduct('pro_annual'), ProPlan.annual);
    });

    test('reads a Play product:base-plan identifier', () {
      expect(proPlanForProduct('pro_monthly:monthly'), ProPlan.monthly);
      expect(proPlanForProduct('pro_annual:yearly'), ProPlan.annual);
    });

    test('names no plan for an unrecognisable product', () {
      expect(proPlanForProduct('lifetime'), isNull);
    });
  });

  test('loadProEntitlement returns null when the SDK has no API key',
      () async {
    expect(await loadProEntitlement('user-1', keyOverride: ''), isNull);
  });
}
