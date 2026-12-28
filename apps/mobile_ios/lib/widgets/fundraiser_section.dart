import 'dart:async' show TimeoutException;

import 'package:api_client/api_client.dart' show safeErrorLabel;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppSemanticColors, ListCard, ProgressBar;
import 'package:url_launcher/url_launcher.dart';

import '../auth_error.dart' show AuthErrorKind, classifyAuthError;
import '../backend_timeout.dart';
import '../fundraiser_progress.dart';
import '../l10n/gen/app_localizations.dart';
import '../minor_units.dart';
import '../social_service.dart';
import '../web_base_url.dart';
import 'error_state.dart';

/// Read-only charity-fundraiser card for run-detail / event-detail
/// (fundraising.md). Mobile is read + web-handoff only: the thermometer + feed
/// render here, but donating routes to the web `/fundraisers/[id]` page in an
/// external browser (mirroring how paid-event registration is web-checkout-only
/// on mobile — `club_events.md` P3). There is no in-app donation flow.
class FundraiserSection extends StatefulWidget {
  final SocialService social;

  /// Exactly one of [runId] / [eventId] is set (mirrors the fundraisers CHECK).
  final String? runId;
  final String? eventId;

  const FundraiserSection({
    super.key,
    required this.social,
    this.runId,
    this.eventId,
  });

  @override
  State<FundraiserSection> createState() => _FundraiserSectionState();
}

class _FundraiserSectionState extends State<FundraiserSection> {
  bool _loading = true;
  FundraiserView? _fundraiser;
  FundraiserTotalsView? _totals;
  List<DonationFeedEntry>? _feed;
  bool _loadFailed = false;
  bool _partFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// L4: no failure here breaks the detail screen. Each is said in its own
  /// place, never drawn as no fundraiser, nothing raised or no supporters
  /// (decisions § 3452), and what an earlier read answered is kept.
  Future<void> _load() async {
    if (!widget.social.isReady) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (_loadFailed || _partFailed) {
      setState(() => _loadFailed = _partFailed = false);
    }
    final FundraiserView? f;
    try {
      f = await (widget.runId != null
              ? widget.social.fetchFundraiserForRun(widget.runId!)
              : widget.eventId != null
              ? widget.social.fetchFundraiserForEvent(widget.eventId!)
              : Future<FundraiserView?>.value())
          .timeout(kBackendLoadTimeout);
    } catch (e) {
      debugPrint('fundraiser read failed: ${safeErrorLabel(e)}');
      if (!mounted) return;
      setState(() {
        _loading = false;
        // A run opens from the phone's own copy, so with no connection, or one
        // too weak to answer, this line would stand under every run of someone
        // who has no fundraiser.
        _loadFailed = widget.runId == null ||
            (e is! TimeoutException &&
                classifyAuthError(e) != AuthErrorKind.offline);
      });
      return;
    }
    final totals = f == null
        ? null
        : await _part(widget.social.fetchFundraiserTotals(f.id));
    final feed =
        f == null ? null : await _part(widget.social.fetchFundraiserFeed(f.id));
    if (!mounted) return;
    setState(() {
      _fundraiser = f;
      _totals = totals ?? _totals;
      _feed = feed ?? _feed;
      _partFailed = f != null && (totals == null || feed == null);
      _loading = false;
    });
  }

  Future<T?> _part<T>(Future<T> read) async {
    try {
      return await read.timeout(kBackendLoadTimeout);
    } catch (e) {
      debugPrint('fundraiser part read failed: ${safeErrorLabel(e)}');
      return null;
    }
  }

  Future<void> _donateOnWeb() async {
    final f = _fundraiser;
    if (f == null) return;
    final uri = Uri.parse('${resolveWebBaseUrl()}/fundraisers/${f.id}');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  String _money(int cents, String currency) {
    final amount = fromMinorUnits(cents, currency)
        .toStringAsFixed(currencyFractionDigits(currency));
    final code = currency.toUpperCase();
    return code == 'USD' ? '\$$amount' : '$amount $code';
  }

  @override
  Widget build(BuildContext context) {
    final f = _fundraiser;
    final l10n = AppLocalizations.of(context);
    if (f == null && _loadFailed) {
      return AppErrorState.inline(
        key: const Key('fundraiser-error'),
        message: l10n.fundraiserLoadFailed,
        onRetry: _load,
      );
    }
    if (_loading || f == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final raised = _totals?.raisedCents ?? 0;
    final goal = _totals?.goalCents ?? f.goalCents;
    final feed = _feed;
    final donors = _totals?.donorCount ?? 0;
    final progress = fundraiserProgress(raised, goal);
    final raisedStr = _money(raised, f.currency);
    final goalStr = _money(goal, f.currency);

    return ListCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(f.title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 2),
          Text(
            f.charityName,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          if (_totals == null)
            AppErrorState.inline(
              key: const Key('fundraiser-totals-error'),
              message: l10n.fundraiserTotalsFailed,
              onRetry: _load,
            )
          else ...[
            ProgressBar(
              value: progress.fillPct / 100,
              fill: progress.state == ThermometerState.exceeded
                  ? AppSemanticColors.of(context).success
                  : null,
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    l10n.fundraiserRaisedOfGoal(raisedStr, goalStr),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text('${progress.rawPct.round()}%'),
              ],
            ),
            const SizedBox(height: 2),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    l10n.fundraiserDonorCount(donors),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                if (progress.state == ThermometerState.exceeded)
                  Text(
                    l10n.fundraiserOverGoal,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppSemanticColors.of(context).success,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ],
          if (f.isClosed) ...[
            const SizedBox(height: 12),
            Text(
              l10n.fundraiserClosed,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ] else ...[
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _donateOnWeb,
              child: Text(l10n.fundraiserDonateOnWeb),
            ),
          ],
          const SizedBox(height: 16),
          Text(l10n.fundraiserFeedTitle, style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          if (feed == null)
            AppErrorState.inline(
              key: const Key('fundraiser-feed-error'),
              message: l10n.fundraiserFeedFailed,
              onRetry: _load,
            )
          else if (feed.isEmpty)
            Text(
              l10n.fundraiserFeedEmpty,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            )
          else
            ...feed.map((e) => _DonationRow(entry: e, money: _money)),
        ],
      ),
    );
  }
}

class _DonationRow extends StatelessWidget {
  final DonationFeedEntry entry;
  final String Function(int, String) money;

  const _DonationRow({required this.entry, required this.money});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final name = entry.isAnonymous || entry.displayName == null
        ? l10n.fundraiserAnonymous
        : entry.displayName!;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                money(entry.amountCents, entry.currency),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ],
          ),
          if (entry.message != null && entry.message!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                entry.message!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
