// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter_test/flutter_test.dart';
import 'package:purchases_flutter/purchases_flutter.dart'
    show IntroductoryPrice, PeriodUnit;
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/plan_trial_offer.dart';
import '../lib/pro_sellable.dart';
import '../lib/revenuecat.dart';
import 'pro_plan_fixtures.dart';

const _fourteenDays =
    IntroductoryPrice(0, r'$0.00', 'P2W', 1, PeriodUnit.day, 14);
const _paidIntro =
    IntroductoryPrice(1.99, r'$1.99', 'P1M', 1, PeriodUnit.month, 1);

const _live = ProPerks(coach: true, routeGen: false);

class _Store implements ProStore {
  _Store({this.configured = true, this.plans, this.entitlement, this.fails = false});

  @override
  final bool configured;
  final ProPlanOptions? plans;
  final ProEntitlement? entitlement;
  final bool fails;

  @override
  Future<ProPlanOptions?> loadPlans() async =>
      fails ? throw Exception('offering failed') : plans;
  @override
  Future<ProEntitlement?> loadEntitlement() async => entitlement;
  @override
  Future<PurchaseResult> purchase(ProPlan plan) async =>
      PurchaseResult.cancelled;
  @override
  Future<PurchaseResult> restore() async => PurchaseResult.cancelled;
}

ProPlanOptions _eligible({bool annual = true, bool monthly = true}) =>
    ProPlanOptions(
      annual: proAnnualWithIntro(_fourteenDays),
      monthly: proMonthlyWithIntro(_fourteenDays),
      introEligible: {
        if (annual) ProPlan.annual,
        if (monthly) ProPlan.monthly,
      },
    );

PlanTrialOfferSource _source(
  _Store store, {
  ProPerks perks = _live,
  bool serverPro = false,
  bool serverFails = false,
}) =>
    PlanTrialOfferSource(
      store: store,
      loadPerks: () async => perks,
      loadServerPro: () async =>
          serverFails ? throw Exception('offline') : serverPro,
    );

void main() {
  group('planTrialOfferFrom', () {
    test('states the trial length and renewal price the store gives', () {
      final offer = planTrialOfferFrom(_eligible())!;
      expect(offer.plan, ProPlan.annual);
      expect(offer.unit, PeriodUnit.day);
      expect(offer.units, 14);
      expect(offer.renewalPriceString, r'$79.99');
    });

    test('a multi-cycle free offer is its whole length', () {
      const fourWeeks =
          IntroductoryPrice(0, r'$0.00', 'P1W', 4, PeriodUnit.week, 1);
      final offer = planTrialOfferFrom(ProPlanOptions(
        monthly: proMonthlyWithIntro(fourWeeks),
        introEligible: const {ProPlan.monthly},
      ))!;
      expect(offer.unit, PeriodUnit.week);
      expect(offer.units, 4);
    });

    test('falls to the monthly plan when only it is eligible', () {
      final offer = planTrialOfferFrom(_eligible(annual: false))!;
      expect(offer.plan, ProPlan.monthly);
      expect(offer.renewalPriceString, r'$9.99');
    });

    test('an offer the buyer is not eligible for is no offer', () {
      expect(planTrialOfferFrom(_eligible(annual: false, monthly: false)),
          isNull);
    });

    test('a reduced-price intro is not a trial', () {
      expect(
        planTrialOfferFrom(ProPlanOptions(
          monthly: proMonthlyWithIntro(_paidIntro),
          introEligible: const {ProPlan.monthly},
        )),
        isNull,
      );
    });

    test('no intro offer at all is no offer', () {
      expect(
        planTrialOfferFrom(ProPlanOptions(
            monthly: proMonthlyPackage, annual: proAnnualPackage)),
        isNull,
      );
    });
  });

  group('trialFirstChargeDate', () {
    test('days and weeks count calendar days across a month and a year end',
        () {
      expect(trialFirstChargeDate(DateTime(2026, 12, 30), PeriodUnit.day, 14),
          DateTime(2027, 1, 13));
      expect(trialFirstChargeDate(DateTime(2027, 2, 20), PeriodUnit.week, 2),
          DateTime(2027, 3, 6));
      expect(trialFirstChargeDate(DateTime(2028, 2, 20), PeriodUnit.week, 2),
          DateTime(2028, 3, 5));
    });

    test('days are calendar days across a daylight-saving change', () {
      final charge =
          trialFirstChargeDate(DateTime(2027, 3, 10), PeriodUnit.day, 14);
      expect([charge.year, charge.month, charge.day, charge.hour],
          [2027, 3, 24, 0]);
    });

    test('a month step is held to the last day of a shorter month', () {
      expect(trialFirstChargeDate(DateTime(2027, 1, 31), PeriodUnit.month, 1),
          DateTime(2027, 2, 28));
      expect(trialFirstChargeDate(DateTime(2028, 1, 31), PeriodUnit.month, 1),
          DateTime(2028, 2, 29));
      expect(trialFirstChargeDate(DateTime(2027, 3, 31), PeriodUnit.month, 1),
          DateTime(2027, 4, 30));
      expect(trialFirstChargeDate(DateTime(2027, 1, 15), PeriodUnit.month, 1),
          DateTime(2027, 2, 15));
    });

    test('a month step crosses the year end', () {
      expect(trialFirstChargeDate(DateTime(2026, 12, 31), PeriodUnit.month, 2),
          DateTime(2027, 2, 28));
      expect(trialFirstChargeDate(DateTime(2026, 11, 30), PeriodUnit.month, 3),
          DateTime(2027, 2, 28));
    });

    test('a year step from 29 February lands on 28 February', () {
      expect(trialFirstChargeDate(DateTime(2028, 2, 29), PeriodUnit.year, 1),
          DateTime(2029, 2, 28));
      expect(trialFirstChargeDate(DateTime(2027, 6, 1), PeriodUnit.year, 1),
          DateTime(2028, 6, 1));
    });

    test('an unknown period is refused', () {
      expect(
        () => trialFirstChargeDate(
            DateTime(2027, 1, 1), PeriodUnit.unknown, 1),
        throwsArgumentError,
      );
    });
  });

  group('PlanTrialOfferSource.load', () {
    test('a free runner with an eligible trial gets the offer', () async {
      final offer = await _source(_Store(plans: _eligible())).load();
      expect(offer?.plan, ProPlan.annual);
    });

    test('no store on this build is no offer, and nothing else is read',
        () async {
      var read = false;
      final source = PlanTrialOfferSource(
        store: _Store(configured: false, plans: _eligible()),
        loadPerks: () async {
          read = true;
          return _live;
        },
        loadServerPro: () async {
          read = true;
          return false;
        },
      );
      expect(await source.load(), isNull);
      expect(read, isFalse);
    });

    test('Pro on the server is no offer', () async {
      expect(
          await _source(_Store(plans: _eligible()), serverPro: true).load(),
          isNull);
    });

    test('Pro by the store entitlement is no offer', () async {
      expect(
        await _source(_Store(
          plans: _eligible(),
          entitlement: const ProEntitlement(plan: ProPlan.monthly),
        )).load(),
        isNull,
      );
    });

    test('an unknown server tier is no offer', () async {
      expect(
          await _source(_Store(plans: _eligible()), serverFails: true).load(),
          isNull);
    });

    test('a failed or empty offering is no offer', () async {
      expect(await _source(_Store(fails: true)).load(), isNull);
      expect(await _source(_Store()).load(), isNull);
    });

    test('a deploy with no live Pro perk is no offer', () async {
      expect(
          await _source(_Store(plans: _eligible()), perks: ProPerks.none)
              .load(),
          isNull);
    });
  });

  group('dismissal', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('the key is the race: its listing, else its day', () {
      expect(
          planTrialRaceKey(raceDateIso: '2031-04-06', raceListingId: 'race-9'),
          'listing:race-9');
      expect(planTrialRaceKey(raceDateIso: '2031-04-06', raceListingId: null),
          'date:2031-04-06');
      expect(planTrialRaceKey(raceDateIso: '2031-04-06', raceListingId: ''),
          'date:2031-04-06');
      expect(planTrialRaceKey(raceDateIso: null, raceListingId: 'race-9'),
          isNull,
          reason: 'no race day, no plan for a race, no offer');
      expect(planTrialRaceKey(raceDateIso: '6 April', raceListingId: null),
          isNull);
    });

    test('is remembered per race', () async {
      expect(await planTrialOfferDismissed('date:2031-04-06'), isFalse);
      await dismissPlanTrialOffer('date:2031-04-06');
      expect(await planTrialOfferDismissed('date:2031-04-06'), isTrue);
      expect(await planTrialOfferDismissed('listing:race-9'), isFalse);
    });

    test('keeps the newest fifty without duplicates', () {
      var list = <String>[];
      for (var i = 0; i < 60; i++) {
        list = withDismissedTrialOffer(list, 'plan-$i');
      }
      expect(list.length, 50);
      expect(list.first, 'plan-10');
      expect(list.last, 'plan-59');
      list = withDismissedTrialOffer(list, 'plan-10');
      expect(list.length, 50);
      expect(list.last, 'plan-10');
      expect(list.where((id) => id == 'plan-10').length, 1);
    });
  });
}
