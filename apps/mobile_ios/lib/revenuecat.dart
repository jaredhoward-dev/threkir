import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

import 'store_links.dart';

/// RevenueCat native-SDK wrapper for the in-app Pro purchase sheet. Its web
/// counterpart under `billing/` drives a different SDK against a different
/// store, so the two are NOT a lockstep parity pair and neither registry
/// carries them; what they share is the not-configured sentinel contract
/// below. The wrapper has three jobs:
///
/// 1. **Stay compilable on unconfigured builds.** When the platform-
///    appropriate API key isn't in `dotenv.env`, every entry point
///    returns a "not configured" sentinel (`false` / `null` / a
///    [PurchaseResult.notConfigured]). The native SDK is never
///    initialised, so dev / CI builds work without a RevenueCat
///    account.
/// 2. **Be idempotent.** [configureRevenueCat] is safe to call
///    multiple times — it's a no-op when the SDK is already
///    configured for the same user.
/// 3. **Treat user-cancelled purchases as benign.** Tapping
///    "X / cancel" on the RC sheet throws a platform exception; the
///    wrapper maps that to a [PurchaseResult.cancelled] so callers
///    don't surface a red error toast for a normal dismissal.
///
/// The native SDK flips `subscription_tier` server-side via the
/// `revenuecat-webhook` Edge Function, so callers typically refetch
/// `ApiClient.fetchMyProfile()` a couple of seconds after a
/// successful purchase.

/// Env keys read at startup. Mirror the names the deploy pipeline
/// expects; documented in `docs/features/paywall.md` and the deploy plan.
const _kAndroidKey = 'REVENUECAT_API_KEY_ANDROID';
const _kIosKey = 'REVENUECAT_API_KEY_IOS';

@visibleForTesting
String envApiKey() {
  if (Platform.isAndroid) return dotenv.env[_kAndroidKey] ?? '';
  if (Platform.isIOS) return dotenv.env[_kIosKey] ?? '';
  // Desktop / web (unsupported targets here) — never configured.
  return '';
}

/// True when the running build has a platform-appropriate
/// RevenueCat API key in `dotenv.env`. Tests can pass a [keyOverride]
/// to assert against a known value; the other helpers also accept the
/// override so a configured-state test never has to fake `Platform`.
bool isRevenueCatConfigured({String? keyOverride}) {
  final key = keyOverride ?? envApiKey();
  return key.isNotEmpty;
}

bool _configured = false;
String? _configuredUserId;

/// The configure or `logIn` in flight, if any. Callers that arrive while it
/// runs wait behind it, so two reads racing on a cold start (the trial
/// offer's entitlement and plans) cannot both find the SDK unconfigured and
/// each build a native instance.
Future<void>? _configuring;

@visibleForTesting
void resetRevenueCatConfigurationForTest() {
  _configured = false;
  _configuredUserId = null;
  _configuring = null;
}

/// Idempotently configure the native SDK for [userId]. The SDK is set up
/// once per process; a different user after that is a `logIn`, which is how
/// RevenueCat switches identity. Configuring a second time builds a second
/// native instance beside the first.
/// Returns `false` when no API key is available — caller falls
/// through to the web URL where [webPaymentLinksAllowed] permits one.
Future<bool> configureRevenueCat(
  String userId, {
  String? keyOverride,
}) async {
  final key = keyOverride ?? envApiKey();
  if (key.isEmpty) return false;
  while (true) {
    final running = _configuring;
    if (running == null) break;
    try {
      await running;
    } catch (_) {
      // Its own caller reports it; this one tries for itself below.
    }
  }
  if (_configured && _configuredUserId == userId) return true;
  final Future<void> attempt;
  if (_configured) {
    attempt = Purchases.logIn(userId);
  } else {
    attempt = Purchases.configure(
        PurchasesConfiguration(key)..appUserID = userId);
  }
  _configuring = attempt;
  try {
    await attempt;
    _configured = true;
    _configuredUserId = userId;
    return true;
  } catch (e) {
    debugPrint('RevenueCat configure failed: $e');
    return false;
  } finally {
    if (identical(_configuring, attempt)) _configuring = null;
  }
}

/// Outcome of [startProCheckout]. Distinguishes "purchase went
/// through" from "user cancelled" (benign) from "RC isn't configured
/// on this build" (caller falls through to the web URL where
/// [webPaymentLinksAllowed] permits one), from "the store took the order but
/// has not been paid yet" ([pending]: Pro arrives through the webhook when the
/// payment clears) and from "this device or account cannot buy right now"
/// ([unavailable]: no store account, billing switched off, or the product is
/// not sold here), neither of which a retry later fixes on its own.
enum PurchaseResult {
  purchased,
  cancelled,
  notConfigured,
  failed,
  pending,
  unavailable,
}

/// What a store error [code] means for the buyer. Anything unlisted is a
/// plain failure worth retrying.
@visibleForTesting
PurchaseResult purchaseResultForError(PurchasesErrorCode code) =>
    switch (code) {
      PurchasesErrorCode.purchaseCancelledError => PurchaseResult.cancelled,
      PurchasesErrorCode.paymentPendingError => PurchaseResult.pending,
      PurchasesErrorCode.purchaseNotAllowedError ||
      PurchasesErrorCode.productNotAvailableForPurchaseError =>
        PurchaseResult.unavailable,
      _ => PurchaseResult.failed,
    };

/// The store refused a purchase because its account already owns Pro (bought
/// on another install, or under another sign-in). The buyer has paid, so the
/// answer is to re-link that purchase to this user, not to report a failure.
@visibleForTesting
Future<PurchaseResult> reclaimOwnedPro(
    Future<CustomerInfo> Function() restore) async {
  try {
    return proEntitlementFrom(await restore()) != null
        ? PurchaseResult.purchased
        : PurchaseResult.failed;
  } catch (e) {
    debugPrint('RevenueCat re-link of an owned purchase failed: $e');
    return PurchaseResult.failed;
  }
}

/// The two Pro billing periods the `default` offering sells:
/// `$rc_monthly` (product `pro_monthly`) and `$rc_annual` (product
/// `pro_annual`), both granting the [proEntitlementId] entitlement.
enum ProPlan { monthly, annual }

/// The Pro packages the current offering carries, keyed by [ProPlan].
/// Either side may be missing: the screen offers only the plans that are
/// here, so a purchase can never target a package the buyer was not shown.
class ProPlanOptions {
  const ProPlanOptions({
    this.monthly,
    this.annual,
    this.introEligible = const {},
  });

  final Package? monthly;
  final Package? annual;

  /// The plans whose introductory offer this buyer will actually be charged,
  /// per [introEligiblePlans]. A plan outside this set shows its full price.
  final Set<ProPlan> introEligible;

  Package? packageFor(ProPlan plan) =>
      plan == ProPlan.annual ? annual : monthly;

  ProPlanOptions withIntroEligible(Set<ProPlan> plans) =>
      ProPlanOptions(monthly: monthly, annual: annual, introEligible: plans);

  /// The introductory offer to show on [plan], or null when there is none or
  /// the buyer is not eligible for it.
  ProIntroOffer? introOfferFor(ProPlan plan) {
    if (!introEligible.contains(plan)) return null;
    final product = packageFor(plan)?.storeProduct;
    return product == null ? null : proIntroOffer(product);
  }

  /// Annual first: it is the plan the screen recommends.
  List<ProPlan> get plans => [
        if (annual != null) ProPlan.annual,
        if (monthly != null) ProPlan.monthly,
      ];

  ProPlan? get defaultPlan => plans.isEmpty ? null : plans.first;

  /// Whole percent the annual plan saves over twelve monthly payments, from
  /// the two store prices, or null when either side is missing or the two
  /// are priced in different currencies.
  int? get savingPercent {
    final m = monthly?.storeProduct;
    final a = annual?.storeProduct;
    if (m == null || a == null || m.currencyCode != a.currencyCode) {
      return null;
    }
    return annualSavingPercent(m.price, a.price);
  }
}

/// A store's introductory offer on one Pro plan: a free trial, or a reduced
/// price for the first stretch. The store applies it at checkout on its own
/// (Play through RevenueCat's default subscription option, Apple through the
/// intro offer on the product), so the screen only has to describe it.
class ProIntroOffer {
  const ProIntroOffer({
    required this.priceString,
    required this.free,
    required this.unit,
    required this.unitsPerCycle,
    required this.cycles,
  });

  /// The store-localised price of one cycle of the offer.
  final String priceString;
  final bool free;
  final PeriodUnit unit;

  /// Length of one billing cycle of the offer, in [unit]s.
  final int unitsPerCycle;

  /// How many cycles the offer lasts before the full price starts.
  final int cycles;

  /// The offer's whole length, in [unit]s.
  int get totalUnits => unitsPerCycle * cycles;
}

/// The introductory offer [product] carries, or null when it has none or
/// describes it in a shape the screen cannot state accurately: a price
/// charged every few weeks or months ("per 2 weeks for 6 weeks") has no
/// per-unit wording, so that offer is left to the store's own sheet.
ProIntroOffer? proIntroOffer(StoreProduct product) {
  final intro = product.introductoryPrice;
  if (intro == null ||
      intro.cycles < 1 ||
      intro.periodNumberOfUnits < 1 ||
      intro.periodUnit == PeriodUnit.unknown ||
      (intro.price > 0 && intro.cycles > 1 && intro.periodNumberOfUnits > 1)) {
    return null;
  }
  return ProIntroOffer(
    priceString: intro.priceString,
    free: intro.price <= 0,
    unit: intro.periodUnit,
    unitsPerCycle: intro.periodNumberOfUnits,
    cycles: intro.cycles,
  );
}

/// The plans in [options] whose introductory offer the buyer will be charged.
/// Play returns only the offers a buyer is eligible for, so on Android an
/// offer's presence is the answer. The App Store returns the intro price to
/// everyone, so on iOS only an explicit Eligible in [iosEligibility] (keyed by
/// product id) counts: Unknown shows the full price, as RevenueCat advises, so
/// the screen never quotes a price the payment sheet then refuses.
Set<ProPlan> introEligiblePlans(
  ProPlanOptions options, {
  required bool ios,
  Map<String, IntroEligibilityStatus> iosEligibility = const {},
}) =>
    {
      for (final plan in options.plans)
        if (options.packageFor(plan)!.storeProduct.introductoryPrice != null &&
            (!ios ||
                iosEligibility[
                        options.packageFor(plan)!.storeProduct.identifier] ==
                    IntroEligibilityStatus.introEligibilityStatusEligible))
          plan,
    };

/// Asks the App Store which of [options]' products the buyer may take the
/// intro offer on. A failed check answers nothing, so every plan falls back
/// to its full price rather than the screen failing.
Future<Map<String, IntroEligibilityStatus>> _iosIntroEligibility(
    ProPlanOptions options) async {
  final ids = [
    for (final plan in options.plans)
      if (options.packageFor(plan)!.storeProduct.introductoryPrice != null)
        options.packageFor(plan)!.storeProduct.identifier,
  ];
  if (ids.isEmpty) return const {};
  try {
    final result = await Purchases.checkTrialOrIntroductoryPriceEligibility(ids);
    return {for (final e in result.entries) e.key: e.value.status};
  } catch (e) {
    debugPrint('RevenueCat intro eligibility check failed: $e');
    return const {};
  }
}

/// Percent saved by paying [annualPrice] once instead of [monthlyPrice]
/// twelve times, rounded DOWN so the copy never overstates the saving.
/// Null when there is no saving of at least 1% to state.
int? annualSavingPercent(double monthlyPrice, double annualPrice) {
  if (monthlyPrice <= 0 || annualPrice <= 0) return null;
  final yearOfMonths = monthlyPrice * 12;
  if (annualPrice >= yearOfMonths) return null;
  // The epsilon keeps binary rounding from flooring an exact 25.0 to 24.
  final percent =
      ((yearOfMonths - annualPrice) / yearOfMonths * 100 + 1e-9).floor();
  return percent >= 1 ? percent : null;
}

Package? _packageMatching(
  List<Package> packages,
  PackageType type,
  RegExp identifier,
) {
  for (final p in packages) {
    if (p.packageType == type) return p;
  }
  for (final p in packages) {
    if (identifier.hasMatch(p.identifier)) return p;
  }
  return null;
}

/// Sort the current offering's packages into plans: by RevenueCat's
/// package type first, then by identifier. An offering whose packages are
/// neither keeps the pre-annual behaviour of selling its first package as
/// the monthly plan.
ProPlanOptions proPlanOptions(Offerings offerings) {
  final packages = offerings.current?.availablePackages ?? const <Package>[];
  if (packages.isEmpty) return const ProPlanOptions();
  final monthly = _packageMatching(packages, PackageType.monthly,
      RegExp(r'monthly|month', caseSensitive: false));
  final annual = _packageMatching(packages, PackageType.annual,
      RegExp(r'annual|year', caseSensitive: false));
  if (monthly == null && annual == null) {
    return ProPlanOptions(monthly: packages.first);
  }
  return ProPlanOptions(monthly: monthly, annual: annual);
}

/// The package [startProCheckout] buys for [plan], or null when the
/// offering does not carry that plan. Deliberately no cross-plan fallback:
/// silently buying a year when the buyer chose a month is worse than a
/// failed purchase.
@visibleForTesting
Package? pickProPackage(Offerings offerings, ProPlan plan) =>
    proPlanOptions(offerings).packageFor(plan);

/// Present the native Pro checkout sheet for [userId], buying [plan].
Future<PurchaseResult> startProCheckout(
  String userId, {
  required ProPlan plan,
  String? keyOverride,
}) async {
  if (!await configureRevenueCat(userId, keyOverride: keyOverride)) {
    return PurchaseResult.notConfigured;
  }
  try {
    final offerings = await Purchases.getOfferings();
    final pkg = pickProPackage(offerings, plan);
    if (pkg == null) {
      debugPrint('RevenueCat: no Pro ${plan.name} package available');
      return PurchaseResult.failed;
    }
    await Purchases.purchase(PurchaseParams.package(pkg));
    return PurchaseResult.purchased;
  } on PlatformException catch (e) {
    final code = PurchasesErrorHelper.getErrorCode(e);
    if (code == PurchasesErrorCode.productAlreadyPurchasedError) {
      return reclaimOwnedPro(Purchases.restorePurchases);
    }
    final result = purchaseResultForError(code);
    if (result != PurchaseResult.cancelled) {
      debugPrint('RevenueCat purchase failed: $code / ${e.message}');
    }
    return result;
  } catch (e) {
    debugPrint('RevenueCat purchase failed: $e');
    return PurchaseResult.failed;
  }
}

/// The Pro plans the current offering sells for [userId], each carrying its
/// store-localised price and which plans' intro offers the buyer may take.
/// Null when the SDK isn't configured or the offering can't be fetched: the screen then falls back to the USD list price.
/// Apple Guideline 3.1.1 + Play subscription policy require the displayed
/// price to come from the store, since it varies by territory.
Future<ProPlanOptions?> loadProPlans(
  String userId, {
  String? keyOverride,
}) async {
  if (!await configureRevenueCat(userId, keyOverride: keyOverride)) {
    return null;
  }
  try {
    final options = proPlanOptions(await Purchases.getOfferings());
    if (options.plans.isEmpty) return null;
    final ios = Platform.isIOS;
    return options.withIntroEligible(introEligiblePlans(
      options,
      ios: ios,
      iosEligibility: ios ? await _iosIntroEligibility(options) : const {},
    ));
  } catch (e) {
    debugPrint('RevenueCat offerings fetch failed: $e');
    return null;
  }
}

/// The RevenueCat entitlement both Pro products grant. This is the
/// identifier the RevenueCat project defines, and RevenueCat does not
/// let an entitlement identifier be renamed.
const proEntitlementId = 'threkir_pro';

/// What the store says about the buyer's active Pro entitlement.
class ProEntitlement {
  const ProEntitlement({this.plan, this.expiresAt, this.willRenew = true});

  /// Null when the product identifier names neither billing period.
  final ProPlan? plan;
  final DateTime? expiresAt;
  final bool willRenew;
}

/// The billing period [productId] sells. Play reports a subscription as
/// `product:base-plan`, so this matches on the name rather than equality.
ProPlan? proPlanForProduct(String productId) {
  if (RegExp(r'annual|year', caseSensitive: false).hasMatch(productId)) {
    return ProPlan.annual;
  }
  if (RegExp(r'month', caseSensitive: false).hasMatch(productId)) {
    return ProPlan.monthly;
  }
  return null;
}

/// The active Pro entitlement in [info], or null when there is none.
ProEntitlement? proEntitlementFrom(CustomerInfo info) {
  final e = info.entitlements.active[proEntitlementId];
  if (e == null || !e.isActive) return null;
  final expires = e.expirationDate;
  return ProEntitlement(
    plan: proPlanForProduct(e.productIdentifier),
    expiresAt: expires == null ? null : DateTime.tryParse(expires),
    willRenew: e.willRenew,
  );
}

/// [userId]'s active Pro entitlement as the store reports it. This is the
/// signal that moves the moment a purchase completes; the server's
/// `subscription_tier` follows only once the `revenuecat-webhook` lands.
/// Null when the SDK isn't configured, the fetch fails, or there is none.
Future<ProEntitlement?> loadProEntitlement(
  String userId, {
  String? keyOverride,
}) async {
  if (!await configureRevenueCat(userId, keyOverride: keyOverride)) {
    return null;
  }
  try {
    return proEntitlementFrom(await Purchases.getCustomerInfo());
  } catch (e) {
    debugPrint('RevenueCat customer info fetch failed: $e');
    return null;
  }
}

/// The store operations the Pro screen drives. [RevenueCatProStore] is the
/// live one; widget tests substitute a fake, since the native SDK has no
/// host-test platform channel.
abstract class ProStore {
  bool get configured;
  Future<ProPlanOptions?> loadPlans();
  Future<PurchaseResult> purchase(ProPlan plan);

  /// [PurchaseResult.notConfigured] when there is no signed-in user or the
  /// SDK can't be configured.
  Future<PurchaseResult> restore();
  Future<ProEntitlement?> loadEntitlement();
}

class RevenueCatProStore implements ProStore {
  const RevenueCatProStore(this.currentUserId);

  /// Read lazily so an unconfigured build never touches the auth client.
  final String? Function() currentUserId;

  @override
  bool get configured => isRevenueCatConfigured();

  @override
  Future<ProPlanOptions?> loadPlans() async {
    if (!configured) return null;
    final userId = currentUserId();
    if (userId == null) return null;
    return loadProPlans(userId);
  }

  @override
  Future<PurchaseResult> purchase(ProPlan plan) async {
    final userId = configured ? currentUserId() : null;
    if (userId == null) return PurchaseResult.notConfigured;
    return startProCheckout(userId, plan: plan);
  }

  @override
  Future<PurchaseResult> restore() async {
    final userId = configured ? currentUserId() : null;
    if (userId == null) return PurchaseResult.notConfigured;
    return restorePurchases(userId);
  }

  @override
  Future<ProEntitlement?> loadEntitlement() async {
    final userId = configured ? currentUserId() : null;
    if (userId == null) return null;
    return loadProEntitlement(userId);
  }
}

/// Restore purchases — drives RC's restore flow so a user who has
/// already paid (different install, different device, switched
/// store account) gets their entitlements back. Required by Apple
/// App Store Review Guideline 3.1.1 + Play subscription policy:
/// every subscription app must surface a "Restore purchases"
/// button. audit/app-store-privacy (May 2026).
Future<PurchaseResult> restorePurchases(
  String userId, {
  String? keyOverride,
}) async {
  if (!await configureRevenueCat(userId, keyOverride: keyOverride)) {
    return PurchaseResult.notConfigured;
  }
  try {
    final info = await Purchases.restorePurchases();
    // RC restorePurchases returns the latest CustomerInfo. Distinguish
    // "found an active entitlement" from "no entitlement to restore"
    // so the UI can show the right message — both are legitimate
    // outcomes; only the former is a success.
    final hasActive = proEntitlementFrom(info) != null;
    return hasActive
        ? PurchaseResult.purchased
        : PurchaseResult.cancelled; // "nothing to restore" — benign
  } catch (e) {
    debugPrint('RevenueCat restorePurchases failed: $e');
    return PurchaseResult.failed;
  }
}

/// Subscription-management URL — RC's hosted portal where the user
/// can change card / cancel. Returns null when the SDK isn't
/// configured or the user has no active subscription.
Future<String?> managementUrl(
  String userId, {
  String? keyOverride,
}) async {
  if (!await configureRevenueCat(userId, keyOverride: keyOverride)) {
    return null;
  }
  try {
    final info = await Purchases.getCustomerInfo();
    return info.managementURL;
  } catch (e) {
    debugPrint('RevenueCat managementUrl failed: $e');
    return null;
  }
}

/// Where "manage subscription" should open for [userId]: the page of the
/// store the subscription was actually bought through when the SDK knows it,
/// else the platform fallback — which on iOS is Apple's page, never the web
/// page that sells Pro.
Future<String> resolveManageSubscriptionUrl(
  String? userId, {
  String? keyOverride,
}) async {
  if (userId != null && isRevenueCatConfigured(keyOverride: keyOverride)) {
    final url = await managementUrl(userId, keyOverride: keyOverride);
    if (url != null) return url;
  }
  return manageSubscriptionFallbackUrl();
}

/// Test-only reset — clears the cached configuration so a second test
/// run sees `isConfigured == false` again.
@visibleForTesting
void resetRevenueCatStateForTest() {
  _configured = false;
  _configuredUserId = null;
}
