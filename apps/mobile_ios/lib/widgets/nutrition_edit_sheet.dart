import 'dart:math' as math;

import 'package:core_models/core_models.dart' show FoodEntry;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppSemanticColors, AppSpace, FieldColumn, FieldPair;

import '../a11y_announce.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../l10n/number_format.dart';
import '../local_food_store.dart';
import '../nutrition_totals.dart' show mealSlots;
import '../screen_names.dart';
import '../typed_decimal.dart';
import 'char_limit_counter.dart';
import 'food_estimate_badge.dart';
import 'full_screen_form.dart';

enum NutritionEditResult { saved, deleteRequested }

/// Edit one logged food. Resolves [NutritionEditResult.saved] once the change
/// is in [store], [NutritionEditResult.deleteRequested] when the runner chose
/// Delete (nothing is deleted here: the caller owns the delete and its Undo),
/// or null when nothing changed.
Future<NutritionEditResult?> showNutritionEditSheet(
  BuildContext context, {
  required LocalFoodStore store,
  required FoodEntry entry,
}) {
  final formKey = GlobalKey<_NutritionEditSheetState>();
  return showFullScreenForm<NutritionEditResult>(
    context,
    name: ScreenName.nutritionEdit,
    title: AppLocalizations.of(context).nutritionEditTitle,
    isDirty: () => formKey.currentState?.isDirty ?? false,
    isBusy: () => formKey.currentState?.isBusy ?? false,
    builder: (_) =>
        NutritionEditSheet(key: formKey, store: store, entry: entry),
  );
}

const double _minAmount = 0.01;
const double _maxAmount = 100;
const double _amountStep = 0.5;

// What `food_log`'s numeric(6,1) and numeric(7,1) columns hold; a larger value
// would be refused on every sync.
const double _maxSmall = 99999;
const double _maxLarge = 999999;

double _round1(double v) => (v * 10).round() / 10;

/// One editable number. [_base] is its value at amount 1, so typing a figure
/// and changing the amount work in either order.
class _Figure {
  _Figure(this.original, this.max) : _base = original;

  final double? original;
  final double max;
  final controller = TextEditingController();
  double? _base;

  double? at(double amount) => switch (_base) {
        null => null,
        final b => amount == 1 ? b : _round1(b * amount),
      };

  void typed(double amount) {
    final v = parseTypedDecimal(controller.text);
    _base = v == null ? null : _round1(v) / amount;
  }

  void show(double amount, String localeTag) {
    final v = at(amount);
    if (v != null) controller.text = formatTrimmed(v, localeTag);
  }

  /// The runner emptied a figure the entry had: it becomes unknown, not 0.
  bool get cleared => original != null && _base == null;

  String? error(AppLocalizations l10n, String localeTag, double amount) {
    final v = at(amount);
    if (v == null) {
      return controller.text.trim().isEmpty ? null : l10n.devicesEnterNumber;
    }
    if (v < 0 || v > max) {
      return l10n.prefsValueOutOfRange('0', formatInteger(max, localeTag));
    }
    return null;
  }
}

class NutritionEditSheet extends StatefulWidget {
  const NutritionEditSheet({
    super.key,
    required this.store,
    required this.entry,
  });

  final LocalFoodStore store;
  final FoodEntry entry;

  @override
  State<NutritionEditSheet> createState() => _NutritionEditSheetState();
}

class _NutritionEditSheetState extends State<NutritionEditSheet> {
  late final _name = TextEditingController(text: widget.entry.itemName);
  final _amountCtl = TextEditingController();
  final _amountFocus = FocusNode();
  late final _calories = _Figure(widget.entry.calories, _maxLarge);
  late final _protein = _Figure(widget.entry.proteinG, _maxSmall);
  late final _carbs = _Figure(widget.entry.carbsG, _maxSmall);
  late final _fat = _Figure(widget.entry.fatG, _maxSmall);
  late final _figures = [_calories, _protein, _carbs, _fat];

  late final String _initialSlot = mealSlots.contains(widget.entry.mealSlot)
      ? widget.entry.mealSlot!
      : 'snack';
  late String _slot = _initialSlot;

  /// The last usable amount; [_amountValid] says whether the field shows it.
  double _amount = 1;
  bool _amountValid = true;
  bool _saving = false;
  bool _failed = false;
  String? _localeTag;

  bool get isBusy => _saving;

  bool get isDirty =>
      _name.text.trim() != widget.entry.itemName ||
      _slot != _initialSlot ||
      _amount != 1 ||
      !_amountValid ||
      _figures.any((f) => f.at(_amount) != f.original);

  @override
  void initState() {
    super.initState();
    _amountFocus.addListener(_selectAmount);
  }

  void _selectAmount() {
    if (!_amountFocus.hasFocus) return;
    _amountCtl.selection =
        TextSelection(baseOffset: 0, extentOffset: _amountCtl.text.length);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_localeTag != null) return;
    final tag = localeToTag(Localizations.localeOf(context));
    _localeTag = tag;
    _amountCtl.text = formatTrimmed(_amount, tag);
    for (final f in _figures) {
      f.show(_amount, tag);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _amountCtl.dispose();
    _amountFocus.dispose();
    for (final f in _figures) {
      f.controller.dispose();
    }
    super.dispose();
  }

  void _setAmount(double amount) {
    _amount = amount;
    _amountValid = true;
    for (final f in _figures) {
      f.show(amount, _localeTag!);
    }
  }

  void _onAmountTyped(String text) => setState(() {
        final v = parseTypedDecimal(text);
        if (v == null || v < _minAmount || v > _maxAmount) {
          _amountValid = false;
        } else {
          _setAmount(v);
        }
      });

  void _stepTo(double amount) {
    setState(() {
      _setAmount(amount);
      _amountCtl.text = formatTrimmed(amount, _localeTag!);
    });
    announceForAccessibility(
        context,
        '${AppLocalizations.of(context).nutritionEditAmount} '
        '${_amountCtl.text}');
  }

  Future<void> _save() async {
    if (refuseTooLong(context, [_name])) return;
    final entry = widget.entry;
    if (!isDirty) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _saving = true;
      _failed = false;
    });

    double? changed(_Figure f) {
      final v = f.at(_amount);
      return v == f.original ? null : v;
    }

    double? scaled(double? v, double max) => v == null || _amount == 1
        ? null
        : math.min(_round1(v * _amount), max);

    try {
      // `updateLocal` does nothing for an entry a sync has since removed, and
      // brings back one that is waiting to be deleted.
      if (!widget.store.rows.any((r) => r['id'] == entry.id)) {
        throw StateError('the entry is no longer in the store');
      }
      final name = _name.text.trim();
      final written = await widget.store.updateLocal(
        entry.id,
        itemName: name == entry.itemName ? null : name,
        mealSlot: _slot == _initialSlot ? null : _slot,
        calories: changed(_calories),
        clearCalories: _calories.cleared,
        proteinG: changed(_protein),
        clearProteinG: _protein.cleared,
        carbsG: changed(_carbs),
        clearCarbsG: _carbs.cleared,
        fatG: changed(_fat),
        clearFatG: _fat.cleared,
        fiberG: scaled(entry.fiberG, _maxSmall),
        sugarG: scaled(entry.sugarG, _maxSmall),
        sodiumMg: scaled(entry.sodiumMg, _maxLarge),
        saturatedFatG: scaled(entry.saturatedFatG, _maxSmall),
        cholesterolMg: scaled(entry.cholesterolMg, _maxSmall),
      );
      if (!written) throw StateError('the entry went while it was saved');
      if (mounted) Navigator.of(context).pop(NutritionEditResult.saved);
    } catch (e) {
      debugPrint('nutrition_edit_sheet: save failed: $e');
      if (mounted) {
        setState(() {
          _saving = false;
          _failed = true;
        });
        announceForAccessibility(
            context, AppLocalizations.of(context).nutritionEditFailed);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final tag = _localeTag!;
    final valid = _name.text.trim().isNotEmpty &&
        _amountValid &&
        _figures.every((f) => f.error(l10n, tag, _amount) == null);
    final less = math.max(_amountStep, _amount - _amountStep);
    final more = math.min(_maxAmount, _amount + _amountStep);
    return FullScreenFormBody(
      save: EditorSave(
        label: l10n.nutritionEditSave,
        busy: _saving,
        onPressed: valid ? _save : null,
      ),
      secondary: TextButton.icon(
        style: TextButton.styleFrom(
            foregroundColor: AppSemanticColors.of(context).danger),
        icon: const Icon(Icons.delete_outline),
        label: Text(l10n.nutritionDelete),
        onPressed: _saving
            ? null
            : () => Navigator.of(context)
                .pop(NutritionEditResult.deleteRequested),
      ),
      status: _failed
          ? Text(
              l10n.nutritionEditFailed,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.error),
            )
          : null,
      children: [
        if (widget.entry.isEstimate)
          const Padding(
            padding: EdgeInsets.only(bottom: AppSpace.smPlus),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: FoodEstimateBadge(),
            ),
          ),
        FieldColumn(children: [
          TextField(
            controller: _name,
            enabled: !_saving,
            buildCounter: charLimitCounter(_name, 200, onlyOver: true),
            decoration: InputDecoration(
              labelText: l10n.nutritionItemName,
              errorMaxLines: 4,
              errorText: _name.text.trim().isEmpty
                  ? l10n.nutritionItemNameRequired
                  : null,
            ),
            onChanged: (_) => setState(() {}),
          ),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: _slot,
            decoration: InputDecoration(labelText: l10n.nutritionMealSlot),
            items: [
              for (final s in mealSlots)
                DropdownMenuItem(value: s, child: Text(_slotLabel(l10n, s))),
            ],
            onChanged:
                _saving ? null : (v) => setState(() => _slot = v ?? _slot),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _stepButton(Icons.remove, l10n.nutritionAmountLess, less,
                      less < _amount),
                  const SizedBox(width: AppSpace.xs),
                  Expanded(
                    child: TextField(
                      controller: _amountCtl,
                      focusNode: _amountFocus,
                      enabled: !_saving,
                      textAlign: TextAlign.center,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: typedDecimalInputFormatters,
                      decoration: InputDecoration(
                        labelText: l10n.nutritionEditAmount,
                        suffixText: '×',
                        errorMaxLines: 4,
                        errorText: _amountValid
                            ? null
                            : l10n.prefsValueOutOfRange(
                                formatTrimmed(_minAmount, tag),
                                formatTrimmed(_maxAmount, tag)),
                      ),
                      onChanged: _onAmountTyped,
                    ),
                  ),
                  const SizedBox(width: AppSpace.xs),
                  _stepButton(
                      Icons.add, l10n.nutritionAmountMore, more, more > _amount),
                ],
              ),
              const SizedBox(height: AppSpace.xs),
              Text(
                l10n.nutritionAmountHint,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
          FieldPair(
            first: _figureField(l10n, _calories, l10n.nutritionCalories),
            second:
                _figureField(l10n, _protein, '${l10n.nutritionProtein} (g)'),
          ),
          FieldPair(
            first: _figureField(l10n, _carbs, '${l10n.nutritionCarbs} (g)'),
            second: _figureField(l10n, _fat, '${l10n.nutritionFat} (g)'),
          ),
        ]),
      ],
    );
  }

  Widget _stepButton(IconData icon, String name, double to, bool enabled) =>
      Padding(
        padding: const EdgeInsets.only(top: AppSpace.xs),
        child: IconButton(
          tooltip: name,
          icon: Icon(icon),
          onPressed: enabled && !_saving ? () => _stepTo(to) : null,
        ),
      );

  TextField _figureField(AppLocalizations l10n, _Figure f, String label) =>
      TextField(
        controller: f.controller,
        enabled: !_saving,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: typedDecimalInputFormatters,
        decoration: InputDecoration(
          labelText: label,
          errorMaxLines: 4,
          errorText: f.error(l10n, _localeTag!, _amount),
        ),
        onChanged: (_) => setState(() => f.typed(_amount)),
      );

  String _slotLabel(AppLocalizations l10n, String slot) => switch (slot) {
        'breakfast' => l10n.nutritionSlotBreakfast,
        'lunch' => l10n.nutritionSlotLunch,
        'dinner' => l10n.nutritionSlotDinner,
        _ => l10n.nutritionSlotSnack,
      };
}
