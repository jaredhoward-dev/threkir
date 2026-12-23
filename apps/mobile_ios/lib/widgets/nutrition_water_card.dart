import 'dart:async';

import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show AppIconSize, AppSpace, ListCard;

import '../a11y_announce.dart';
import '../hydration.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../l10n/number_format.dart';
import '../l10n/sentence_join.dart';

/// The day's water in one row: the amount, then one glass less or more.
class NutritionWaterCard extends StatefulWidget {
  /// The diary day shown, so stepping to another is not read out as a change.
  final String day;

  /// Null until the day's count is known.
  final int? consumedMl;

  /// 0 when there is no target.
  final int targetMl;

  final bool loadFailed;

  /// A change waits on the phone for a connection.
  final bool savedOnPhone;

  final VoidCallback onAdd;
  final VoidCallback onRemove;
  final Future<void> Function() onRetry;

  const NutritionWaterCard({
    super.key,
    required this.day,
    required this.consumedMl,
    required this.targetMl,
    this.loadFailed = false,
    this.savedOnPhone = false,
    required this.onAdd,
    required this.onRemove,
    required this.onRetry,
  });

  @override
  State<NutritionWaterCard> createState() => _NutritionWaterCardState();
}

/// One message once the taps stop, so quick taps do not queue one each.
const _announceAfter = Duration(milliseconds: 700);

class _NutritionWaterCardState extends State<NutritionWaterCard> {
  Timer? _announcement;
  bool _tapped = false;
  bool _sayAmount = false;
  bool _saySaved = false;
  bool _sayFailed = false;

  @override
  void didUpdateWidget(NutritionWaterCard old) {
    super.didUpdateWidget(old);
    if (old.day != widget.day) {
      _announcement?.cancel();
      _tapped = _sayAmount = _saySaved = _sayFailed = false;
      return;
    }
    final amount = _tapped &&
        widget.consumedMl != null &&
        widget.consumedMl != old.consumedMl;
    final saved = _tapped && widget.savedOnPhone && !old.savedOnPhone;
    final failed = widget.loadFailed && !old.loadFailed;
    if (amount || saved || failed) {
      _announceSoon(amount: amount, saved: saved, failed: failed);
    }
  }

  @override
  void dispose() {
    _announcement?.cancel();
    super.dispose();
  }

  void _change(VoidCallback change) {
    _tapped = true;
    change();
  }

  Future<void> _retry() async {
    final day = widget.day;
    await widget.onRetry();
    if (!mounted || widget.day != day) return;
    _announceSoon(amount: true, failed: true);
  }

  void _announceSoon(
      {bool amount = false, bool saved = false, bool failed = false}) {
    _sayAmount |= amount;
    _saySaved |= saved;
    _sayFailed |= failed;
    _announcement?.cancel();
    _announcement = Timer(_announceAfter, _announce);
  }

  void _announce() {
    final l10n = AppLocalizations.of(context);
    final known = widget.consumedMl;
    final parts = [
      if (_sayFailed && widget.loadFailed) l10n.nutritionWaterLoadFailed,
      if (_sayAmount && known != null) ...[
        '${l10n.nutritionWater} ${_spokenAmount(l10n, known)}',
        if (hydrationBudget(known, widget.targetMl).reached)
          l10n.nutritionWaterGoalReached,
      ],
      if (_saySaved && widget.savedOnPhone) l10n.commonSavedOnPhone,
    ];
    _sayAmount = _saySaved = _sayFailed = false;
    if (parts.isEmpty) return;
    announceForAccessibility(
        context,
        parts.reduce(
            (a, b) => l10n.commonSentencePair(withoutFinalStop(a), b)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final known = widget.consumedMl;
    final budget = hydrationBudget(known ?? 0, widget.targetMl);
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    return ListCard(
      margin: EdgeInsets.zero,
      dense: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: MergeSemantics(
                  child: Wrap(
                    key: const Key('nutritionWaterHeader'),
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: AppSpace.sm,
                    children: [
                      Text(l10n.nutritionWater,
                          style: theme.textTheme.titleSmall),
                      if (known != null)
                        Text(
                          _amount(l10n, known),
                          semanticsLabel: _spokenAmount(l10n, known),
                          style: theme.textTheme.bodyMedium,
                        ),
                      if (known != null && budget.reached)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.check,
                                size: AppIconSize.standard,
                                color: theme.colorScheme.primary),
                            const SizedBox(width: AppSpace.xs),
                            Flexible(
                              child: Text(l10n.nutritionWaterGoalReached,
                                  style: muted),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.remove),
                tooltip: l10n.nutritionWaterRemove,
                onPressed: (known ?? 0) <= 0
                    ? null
                    : () => _change(widget.onRemove),
              ),
              // Live even when the count is unknown: a glass drunk with no
              // signal is kept.
              IconButton(
                icon: const Icon(Icons.add),
                tooltip: l10n.nutritionWaterAdd,
                onPressed: () => _change(widget.onAdd),
              ),
            ],
          ),
          if (widget.loadFailed)
            Wrap(
              key: const Key('nutritionWaterLoadFailed'),
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppSpace.sm,
              children: [
                Semantics(
                  container: true,
                  child: Text(l10n.nutritionWaterLoadFailed),
                ),
                TextButton(
                  onPressed: _retry,
                  child: Text(l10n.errorStateRetry),
                ),
              ],
            ),
          if (widget.savedOnPhone)
            Semantics(
              container: true,
              child: Text(
                l10n.commonSavedOnPhone,
                key: const Key('nutritionWaterWaiting'),
                style: muted,
              ),
            ),
        ],
      ),
    );
  }

  String _amount(AppLocalizations l10n, int ml) {
    final tag = localeToTag(Localizations.localeOf(context));
    return widget.targetMl > 0
        ? l10n.nutritionWaterAmount(
            _litres(ml, tag), _litres(widget.targetMl, tag))
        : '${_litres(ml, tag)} L';
  }

  /// Without the slash, which a screen reader reads out as one.
  String _spokenAmount(AppLocalizations l10n, int ml) {
    final tag = localeToTag(Localizations.localeOf(context));
    final had = '${_litres(ml, tag)} L';
    return widget.targetMl > 0
        ? l10n.challengesGoalProgress(
            had, '${_litres(widget.targetMl, tag)} L')
        : had;
  }

  /// 2450 -> "2.45", 2000 -> "2".
  String _litres(int ml, String tag) =>
      formatFixed(ml / 1000, 2, tag).replaceAll(RegExp(r'[.,]?0+$'), '');
}
