import 'package:api_client/api_client.dart';
import 'package:flutter/foundation.dart';
import 'package:purchases_flutter/purchases_flutter.dart' show PeriodUnit;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'pro_sellable.dart';
import 'revenuecat.dart';

/// The store free trial offered to a free runner who has just created a plan
/// for a race (issue #1753). Everything stated on the sheet comes from the
/// store through [ProPlanOptions]: the trial's length, the price it renews
/// at, and which plan carries it.
class PlanTrialOffer {
  const PlanTrialOffer({
    required this.plan,
    required this.unit,
    required this.units,
    required this.renewalPriceString,
  });

  /// The plan the start button buys.
  final ProPlan plan;

  /// The trial's length as the store states it: [units] of [unit].
  final PeriodUnit unit;
  final int units;

  /// The store-localised price the plan renews at once the trial ends.
  final String renewalPriceString;
}

/// The free trial in [options] this buyer is eligible for, or null when there
/// is none. Eligibility is [ProPlanOptions.introOfferFor]'s, the rule the Pro
/// screen states prices by; a reduced-price intro offer is not a trial. When
/// both plans carry one, the plan the Pro screen recommends is offered.
PlanTrialOffer? planTrialOfferFrom(ProPlanOptions options) {
  for (final plan in options.plans) {
    final intro = options.introOfferFor(plan);
    if (intro == null || !intro.free) continue;
    return PlanTrialOffer(
      plan: plan,
      unit: intro.unit,
      units: intro.totalUnits,
      renewalPriceString: options.packageFor(plan)!.storeProduct.priceString,
    );
  }
  return null;
}

/// The local day of the first charge for a trial of [units] [unit]s started
/// on [today]. A month or year step that lands past the end of the target
/// month is held to its last day (31 January plus a month is the last day of
/// February), which is how both stores bill.
DateTime trialFirstChargeDate(DateTime today, PeriodUnit unit, int units) {
  final y = today.year, m = today.month, d = today.day;
  switch (unit) {
    case PeriodUnit.day:
      return DateTime(y, m, d + units);
    case PeriodUnit.week:
      return DateTime(y, m, d + 7 * units);
    case PeriodUnit.month:
      return _clampedDay(y, m + units, d);
    case PeriodUnit.year:
      return _clampedDay(y + units, m, d);
    case PeriodUnit.unknown:
      throw ArgumentError.value(unit, 'unit', 'a trial has a known period');
  }
}

DateTime _clampedDay(int year, int month, int day) {
  final lastDay = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, day < lastDay ? day : lastDay);
}

/// Loads the trial to offer, off the plan wizard's critical path.
class PlanTrialOfferSource {
  const PlanTrialOfferSource({
    required this.store,
    required this.loadPerks,
    required this.loadServerPro,
  });

  /// The live source. On a build with no store key nothing below the
  /// configured check runs, so the auth and API clients are never touched.
  factory PlanTrialOfferSource.live({ApiClient? apiClient}) =>
      PlanTrialOfferSource(
        store: RevenueCatProStore(
            () => Supabase.instance.client.auth.currentUser?.id),
        loadPerks: fetchProPerks,
        loadServerPro: () => (apiClient ?? ApiClient()).isPro(),
      );

  /// The store the offer is read from and the trial is bought through.
  final ProStore store;
  final Future<ProPerks> Function() loadPerks;

  /// The server tier (`is_pro`), which also knows Pro bought on the web.
  final Future<bool> Function() loadServerPro;

  /// The trial this runner may be offered, or null: no store on this build,
  /// no Pro perk live on this deploy (decisions § 466), already Pro by the
  /// store or the server, no eligible free trial, or any read failing. An
  /// unknown answer is never an offer. Never throws.
  Future<PlanTrialOffer?> load() async {
    try {
      if (!store.configured) return null;
      final (perks, serverPro, entitlement, plans) = await (
        loadPerks(),
        loadServerPro(),
        store.loadEntitlement(),
        store.loadPlans(),
      ).wait;
      if (!proPurchasable(perks,
          storeConfigured: true, webLinksAllowed: false)) {
        return null;
      }
      if (serverPro || entitlement != null || plans == null) return null;
      return planTrialOfferFrom(plans);
    } catch (e) {
      debugPrint('plan_trial_offer: load failed: $e');
      return null;
    }
  }
}

const _kDismissedPlans = 'plan_trial_offer_dismissed_plans';
const _kDismissedPlansCap = 50;

/// [dismissed] with [planId] as its newest entry, keeping the newest
/// [_kDismissedPlansCap].
@visibleForTesting
List<String> withDismissedPlan(List<String> dismissed, String planId) {
  final next = [...dismissed.where((id) => id != planId), planId];
  return next.length <= _kDismissedPlansCap
      ? next
      : next.sublist(next.length - _kDismissedPlansCap);
}

/// Whether the trial offer was answered "Not now" for [planId] on this
/// device. A list that cannot be read counts as answered: asking nobody twice
/// matters more than asking everybody once.
Future<bool> planTrialOfferDismissed(String planId) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_kDismissedPlans) ?? const [])
        .contains(planId);
  } catch (e) {
    debugPrint('plan_trial_offer: dismissal read failed: $e');
    return true;
  }
}

Future<void> dismissPlanTrialOffer(String planId) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _kDismissedPlans,
      withDismissedPlan(
          prefs.getStringList(_kDismissedPlans) ?? const [], planId),
    );
  } catch (e) {
    debugPrint('plan_trial_offer: dismissal write failed: $e');
  }
}
