import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:purchases_flutter/purchases_flutter.dart' show PeriodUnit;
import 'package:ui_kit/ui_kit.dart' show SheetScaffold;

import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../legal_links.dart';
import '../plan_trial_offer.dart';
import '../revenuecat.dart';

/// Offers [offer] over the plan wizard once a plan for a race exists, and
/// resolves when the runner has answered. Shows nothing when there is no
/// offer or it was answered "Not now" for the race [raceKey]
/// (`planTrialRaceKey`) before, whichever plan that was. Closing the sheet
/// any way but by starting the trial counts as "Not now". Never throws: the
/// plan is already saved, and the wizard goes on to it whatever happens here.
Future<void> offerPlanTrial(
  BuildContext context, {
  required PlanTrialOffer? offer,
  required ProStore store,
  required String raceKey,
  DateTime? today,
}) async {
  if (offer == null) return;
  try {
    if (await planTrialOfferDismissed(raceKey)) return;
    if (!context.mounted) return;
    // single-flight: the wizard's _busy is set before the create this follows and drops a second tap.
    final started = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => PlanTrialOfferSheet(
        offer: offer,
        store: store,
        today: today ?? DateTime.now(),
      ),
    );
    if (started != true) await dismissPlanTrialOffer(raceKey);
  } catch (e) {
    debugPrint('plan_trial_offer_sheet: offer failed: $e');
  }
}

String _trialLength(AppLocalizations l10n, PlanTrialOffer offer) =>
    switch (offer.unit) {
      PeriodUnit.day => l10n.proIntroDays(offer.units),
      PeriodUnit.week => l10n.proIntroWeeks(offer.units),
      PeriodUnit.month => l10n.proIntroMonths(offer.units),
      _ => l10n.proIntroYears(offer.units),
    };

enum _Outcome { none, cancelled, failed, pending, unavailable, started }

class PlanTrialOfferSheet extends StatefulWidget {
  const PlanTrialOfferSheet({
    super.key,
    required this.offer,
    required this.store,
    required this.today,
  });

  final PlanTrialOffer offer;
  final ProStore store;

  /// The day the trial would start; the first charge is counted from it.
  final DateTime today;

  @override
  State<PlanTrialOfferSheet> createState() => _PlanTrialOfferSheetState();
}

class _PlanTrialOfferSheetState extends State<PlanTrialOfferSheet> {
  bool _busy = false;
  _Outcome _outcome = _Outcome.none;

  Future<void> _start() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _outcome = _Outcome.none;
    });
    var outcome = _Outcome.failed;
    try {
      final result = await widget.store.purchase(widget.offer.plan);
      outcome = switch (result) {
        PurchaseResult.purchased => _Outcome.started,
        PurchaseResult.cancelled => _Outcome.cancelled,
        PurchaseResult.pending => _Outcome.pending,
        PurchaseResult.unavailable => _Outcome.unavailable,
        PurchaseResult.failed ||
        PurchaseResult.notConfigured =>
          _Outcome.failed,
      };
    } catch (e) {
      debugPrint('plan_trial_offer_sheet: purchase failed: $e');
    }
    if (outcome == _Outcome.started) {
      // The store's own record of the new entitlement, re-read as the Pro
      // screen does: the plan screen takes it beside the server tier
      // (`proFromEitherSource`), which only follows once the webhook lands.
      try {
        await widget.store.loadEntitlement();
      } catch (e) {
        debugPrint('plan_trial_offer_sheet: entitlement re-read failed: $e');
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _outcome = outcome;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final offer = widget.offer;
    if (_outcome == _Outcome.started) {
      return SheetScaffold(
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                l10n.planTrialStarted,
                key: const Key('plan-trial-started'),
                style: theme.textTheme.titleLarge,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('plan-trial-done'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(l10n.planTrialDone),
            ),
          ],
        ),
      );
    }
    final firstCharge = formatDateMed(
      trialFirstChargeDate(widget.today, offer.unit, offer.units),
      localeToTag(Localizations.localeOf(context)),
    );
    final message = switch (_outcome) {
      _Outcome.cancelled => l10n.planTrialCancelled,
      _Outcome.failed => l10n.planTrialFailed,
      _Outcome.pending => l10n.proPurchasePending,
      _Outcome.unavailable => l10n.proPurchaseUnavailable,
      _ => null,
    };
    return SheetScaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            l10n.planTrialTitle(_trialLength(l10n, offer)),
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(l10n.planTrialBody, style: theme.textTheme.bodyLarge),
          const SizedBox(height: 12),
          Text(
            offer.plan == ProPlan.annual
                ? l10n.planTrialChargeAnnual(
                    offer.renewalPriceString, firstCharge)
                : l10n.planTrialChargeMonthly(
                    offer.renewalPriceString, firstCharge),
            key: const Key('plan-trial-charge'),
          ),
          const SizedBox(height: 8),
          Text(
            defaultTargetPlatform == TargetPlatform.iOS
                ? l10n.planTrialCancelIos
                : l10n.planTrialCancelAndroid,
            key: const Key('plan-trial-cancel'),
          ),
          if (message != null) ...[
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: Text(
                message,
                key: const Key('plan-trial-message'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('plan-trial-start'),
            onPressed: _busy ? null : _start,
            child: Text(l10n.planTrialStart),
          ),
          TextButton(
            key: const Key('plan-trial-not-now'),
            onPressed: _busy ? null : () => Navigator.of(context).pop(false),
            child: Text(l10n.planTrialNotNow),
          ),
          // App Store Guideline 3.1.2: the terms and the privacy policy sit
          // beside the auto-renewing purchase itself.
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              for (final doc in const [LegalDoc.terms, LegalDoc.privacy])
                TextButton(
                  onPressed: () => openLegalDoc(context, doc),
                  child: Text(legalDocLabel(l10n, doc)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
