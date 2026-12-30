// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:purchases_flutter/purchases_flutter.dart' show PeriodUnit;
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/date_format.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/plan_trial_offer.dart';
import '../lib/revenuecat.dart';
import '../lib/widgets/plan_trial_offer_sheet.dart';
import 'worst_case_layout.dart';

class _Store implements ProStore {
  _Store(this.result);

  PurchaseResult result;
  final purchased = <ProPlan>[];
  var entitlementReads = 0;

  @override
  bool get configured => true;
  @override
  Future<ProPlanOptions?> loadPlans() async => null;
  @override
  Future<ProEntitlement?> loadEntitlement() async {
    entitlementReads++;
    return null;
  }

  @override
  Future<PurchaseResult> purchase(ProPlan plan) async {
    purchased.add(plan);
    return result;
  }

  @override
  Future<PurchaseResult> restore() async => PurchaseResult.cancelled;
}

const _annual = PlanTrialOffer(
  plan: ProPlan.annual,
  unit: PeriodUnit.day,
  units: 14,
  renewalPriceString: r'$79.99',
);
const _monthly = PlanTrialOffer(
  plan: ProPlan.monthly,
  unit: PeriodUnit.week,
  units: 2,
  renewalPriceString: r'$9.99',
);

final _today = DateTime(2026, 12, 30);

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  var answered = 0;

  Future<void> pumpHost(
    WidgetTester tester, {
    required PlanTrialOffer? offer,
    required ProStore store,
    String raceKey = 'date:2031-04-06',
  }) async {
    answered = 0;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                await offerPlanTrial(
                  context,
                  offer: offer,
                  store: store,
                  raceKey: raceKey,
                  today: _today,
                );
                answered++;
              },
              child: const Text('created'),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> create(WidgetTester tester) async {
    await tester.tap(find.text('created'));
    await tester.pumpAndSettle();
  }

  testWidgets('an eligible trial is disclosed in full before the start button',
      (tester) async {
    await pumpHost(tester, offer: _annual, store: _Store(PurchaseResult.cancelled));
    await create(tester);

    expect(find.text('Try Pro free for 14 days'), findsOneWidget);
    expect(
        find.text('With Pro, your plan adjusts itself when you open it after '
            'missing a key session, a long run or several days in a row.'),
        findsOneWidget);
    final charge = formatDateMed(DateTime(2027, 1, 13), 'en');
    expect(
        find.text(
            'You pay \$79.99 on $charge, then every year until you cancel.'),
        findsOneWidget);
    expect(find.textContaining('open Google Play'), findsOneWidget);
    expect(find.text('Start free trial'), findsOneWidget);
    expect(find.text('Not now'), findsOneWidget);
    expect(find.text('Terms of Service'), findsOneWidget);
    expect(find.text('Privacy Policy'), findsOneWidget);
    expect(answered, 0);
  });

  testWidgets('a monthly trial states the monthly renewal and a week length',
      (tester) async {
    await pumpHost(tester, offer: _monthly, store: _Store(PurchaseResult.cancelled));
    await create(tester);

    expect(find.text('Try Pro free for 2 weeks'), findsOneWidget);
    final charge = formatDateMed(DateTime(2027, 1, 13), 'en');
    expect(
        find.text(
            'You pay \$9.99 on $charge, then every month until you cancel.'),
        findsOneWidget);
  });

  testWidgets('an iPhone is told where its own subscriptions live',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await pumpHost(tester, offer: _annual, store: _Store(PurchaseResult.cancelled));
    await create(tester);
    expect(find.textContaining('open Settings on your iPhone'), findsOneWidget);
    expect(find.textContaining('Google Play'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('no offer shows nothing and answers at once', (tester) async {
    await pumpHost(tester, offer: null, store: _Store(PurchaseResult.cancelled));
    await create(tester);
    expect(find.byType(PlanTrialOfferSheet), findsNothing);
    expect(answered, 1);
  });

  testWidgets('Not now closes the sheet and is remembered for that race',
      (tester) async {
    final store = _Store(PurchaseResult.purchased);
    await pumpHost(tester, offer: _annual, store: store);
    await create(tester);
    await tester.tap(find.byKey(const Key('plan-trial-not-now')));
    await tester.pumpAndSettle();
    expect(find.byType(PlanTrialOfferSheet), findsNothing);
    expect(answered, 1);
    expect(store.purchased, isEmpty);

    await create(tester);
    expect(find.byType(PlanTrialOfferSheet), findsNothing);
    expect(answered, 2);

    await pumpHost(tester, offer: _annual, store: store, raceKey: 'listing:race-9');
    await create(tester);
    expect(find.byType(PlanTrialOfferSheet), findsOneWidget);
  });

  testWidgets('closing the sheet by its scrim counts as Not now',
      (tester) async {
    await pumpHost(tester, offer: _annual, store: _Store(PurchaseResult.cancelled));
    await create(tester);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.byType(PlanTrialOfferSheet), findsNothing);
    expect(await planTrialOfferDismissed('date:2031-04-06'), isTrue);
  });

  testWidgets('starting the trial buys the offered plan and says Pro is on',
      (tester) async {
    final store = _Store(PurchaseResult.purchased);
    await pumpHost(tester, offer: _annual, store: store);
    await create(tester);
    await tester.tap(find.byKey(const Key('plan-trial-start')));
    await tester.pumpAndSettle();

    expect(store.purchased, [ProPlan.annual]);
    expect(store.entitlementReads, 1);
    expect(find.byKey(const Key('plan-trial-started')), findsOneWidget);
    expect(find.text('Start free trial'), findsNothing);
    expect(answered, 0);

    await tester.tap(find.byKey(const Key('plan-trial-done')));
    await tester.pumpAndSettle();
    expect(answered, 1);
    expect(await planTrialOfferDismissed('date:2031-04-06'), isFalse);
  });

  testWidgets('a cancelled purchase says nothing was charged and can retry',
      (tester) async {
    final store = _Store(PurchaseResult.cancelled);
    await pumpHost(tester, offer: _annual, store: store);
    await create(tester);
    await tester.tap(find.byKey(const Key('plan-trial-start')));
    await tester.pumpAndSettle();

    expect(find.text('Nothing was charged. Your plan is saved.'),
        findsOneWidget);
    expect(answered, 0);

    store.result = PurchaseResult.purchased;
    await tester.tap(find.byKey(const Key('plan-trial-start')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plan-trial-started')), findsOneWidget);
    expect(store.purchased.length, 2);
  });

  testWidgets('a failed purchase says so and leaves the offer open',
      (tester) async {
    await pumpHost(tester, offer: _annual, store: _Store(PurchaseResult.failed));
    await create(tester);
    await tester.tap(find.byKey(const Key('plan-trial-start')));
    await tester.pumpAndSettle();
    expect(find.text('The trial could not start. Your plan is saved.'),
        findsOneWidget);
    expect(find.byKey(const Key('plan-trial-start')), findsOneWidget);
  });

  testWidgets('a payment still going through says Pro turns on when it is done',
      (tester) async {
    await pumpHost(tester, offer: _annual, store: _Store(PurchaseResult.pending));
    await create(tester);
    await tester.tap(find.byKey(const Key('plan-trial-start')));
    await tester.pumpAndSettle();
    expect(
        find.text(
            'Your payment is still going through. Pro turns on when it is done.'),
        findsOneWidget);
  });

  testWidgets('a store that cannot sell on this phone says so',
      (tester) async {
    await pumpHost(tester,
        offer: _annual, store: _Store(PurchaseResult.unavailable));
    await create(tester);
    await tester.tap(find.byKey(const Key('plan-trial-start')));
    await tester.pumpAndSettle();
    expect(
        find.text(
            "You can't buy Pro on this phone right now. Check that you are signed in to the app store."),
        findsOneWidget);
    expect(find.byKey(const Key('plan-trial-start')), findsOneWidget);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    worstCaseTestWidgets('The plan trial offer on ${platform.name}',
        (tester, locale) async {
      debugDefaultTargetPlatformOverride = platform;
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => offerPlanTrial(
                context,
                offer: _annual,
                store: _Store(PurchaseResult.cancelled),
                raceKey: 'date:2031-04-06',
                today: _today,
              ),
              child: const Text('created'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('created'));
      await tester.pumpAndSettle();
      expect(find.byType(PlanTrialOfferSheet), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('plan-trial-start')));
      await tester.tap(find.byKey(const Key('plan-trial-start')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('plan-trial-message')), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
