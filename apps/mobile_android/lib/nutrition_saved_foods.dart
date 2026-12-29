import 'package:api_client/api_client.dart' show ApiClient;
import 'package:core_models/core_models.dart' show FoodEntry;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show AppSpace, FieldColumn;

import 'auth_error.dart' show friendlyError;
import 'column_limits.dart';
import 'deleted_items.dart' show DeletePromise, recentlyDeletedSwitch;
import 'l10n/gen/app_localizations.dart';
import 'l10n/locale_support.dart';
import 'l10n/number_format.dart';
import 'local_food_store.dart';
import 'local_meal_template_store.dart';
import 'local_recipe_store.dart';
import 'meal_template.dart';
import 'nutrition_totals.dart' show mealSlots;
import 'offline_sync_store.dart' show AccountMark, OfflineSyncStore;
import 'recipe.dart';
import 'typed_decimal.dart';
import 'widgets/char_limit_counter.dart';
import 'widgets/nutrition_log_sheet.dart' show SavedFoodOption;
import 'widgets/top_banner.dart';
import 'widgets/undo_bar.dart' show undoQueue;

/// The saved meals, then the saved recipes, for `showNutritionLogSheet`.
///
/// A meal logs each of its foods, a recipe one serving as a single summed
/// entry; both go to the meal the runner chose, else to the one they were saved
/// from (decisions § 3353). Nothing here syncs: after the form closes the caller drains [foods],
/// and also [templates] and [recipes], since a delete reports nothing back.
/// [mark] is of [foods], from when the form was asked for. With [api], a saved
/// food Recently deleted will keep is deleted with both outcomes offered. Each
/// delete made in the form is added to [deleted], for [saySavedFoodsDeleted].
List<SavedFoodOption> savedFoodOptions({
  required LocalFoodStore foods,
  required LocalMealTemplateStore templates,
  required LocalRecipeStore recipes,
  required AccountMark mark,
  required AppLocalizations l10n,
  ApiClient? api,
  List<DeletedSavedFood>? deleted,
}) =>
    [
      for (final t in templates.templates)
        SavedFoodOption(
          name: t.name,
          detail: l10n.nutritionTemplateItems(t.itemCount),
          kcal: _templateCalories(t),
          isRecipe: false,
          savedSlots: _slots(t.items.map((it) => it.mealSlot ?? t.mealSlot)),
          onLog: (slot, startedAt) =>
              _logTemplate(foods, mark, t, slot, startedAt),
          id: 'saved_meal:${t.id}',
          onDelete: (promise) async {
            await templates.deleteLocal(t.id, promise: promise);
            deleted?.add((
              store: templates,
              id: t.id,
              name: t.name,
              forGood: promise == DeletePromise.forGood,
            ));
          },
          canRestore: () =>
              recentlyDeletedSwitch.onFor(api?.userId) == true &&
              templates.isOnServer(t.id),
        ),
      for (final r in recipes.recipes)
        SavedFoodOption(
          name: r.name,
          detail: l10n.nutritionRecipeMeta(r.ingredientCount, r.servings),
          kcal: sumRecipe(
            servings: r.servings,
            ingredients: _planned(r),
          ).calories,
          isRecipe: true,
          savedSlots: _slots([r.mealSlot]),
          onLog: (slot, startedAt) =>
              _logRecipe(foods, mark, r, slot, startedAt),
          id: 'recipe:${r.id}',
          onDelete: (promise) async {
            await recipes.deleteLocal(r.id, promise: promise);
            deleted?.add((
              store: recipes,
              id: r.id,
              name: r.name,
              forGood: promise == DeletePromise.forGood,
            ));
          },
          canRestore: () =>
              recentlyDeletedSwitch.onFor(api?.userId) == true &&
              recipes.isOnServer(r.id),
        ),
    ];

/// A saved meal or recipe deleted in the food form.
typedef DeletedSavedFood = ({
  OfflineSyncStore store,
  String id,
  String name,
  bool forGood,
});

/// Says where the saved food last deleted in the form went, once the deletes
/// have been sent: to Recently deleted, as web's toast says, or for good when
/// that was chosen. Nothing is said of one still waiting to be sent.
void saySavedFoodsDeleted(BuildContext context, List<DeletedSavedFood> deleted) {
  // Another delete's undo offer sits where the banner would.
  if (deleted.isEmpty || !context.mounted || undoQueue.hasPending()) return;
  final l10n = AppLocalizations.of(context);
  final last = deleted.last;
  if (last.store.wentToTrash(last.id)) {
    showTopBanner(context, l10n.recentlyDeletedMoved(last.name),
        duration: kTopBannerMaxDuration);
  } else if (last.forGood && !last.store.rowsById.containsKey(last.id)) {
    showTopBanner(context, l10n.recentlyDeletedDeletedForGood(last.name));
  }
}

/// [savedFoodOptions] that follow their stores, so a form already open shows a
/// meal or recipe restored from Recently deleted, or changed by an answer in
/// Waiting for you, when the store is told and not at its next refresh.
class LiveSavedFoods extends ValueNotifier<List<SavedFoodOption>> {
  LiveSavedFoods(this._build, this._stores) : super(_build()) {
    for (final store in _stores) {
      store.addListener(_rebuild);
    }
  }

  final List<SavedFoodOption> Function() _build;
  final List<Listenable> _stores;

  void _rebuild() => value = _build();

  @override
  void dispose() {
    for (final store in _stores) {
      store.removeListener(_rebuild);
    }
    super.dispose();
  }
}

/// In the day's order; a food saved with no meal is one of the diary's snacks.
List<String> _slots(Iterable<String?> saved) {
  final found = {for (final s in saved) s ?? 'snack'};
  return [
    for (final s in mealSlots)
      if (found.contains(s)) s,
  ];
}

double? _templateCalories(StoredMealTemplate t) {
  final known = [for (final it in t.items) ?it.calories];
  return known.isEmpty ? null : known.reduce((a, b) => a + b);
}

List<PlannedRecipeIngredient> _planned(StoredRecipe r) => [
      for (final (i, it) in r.ingredients.indexed)
        PlannedRecipeIngredient(
          position: i,
          itemName: it.itemName,
          quantity: it.quantity,
          calories: it.calories,
          proteinG: it.proteinG,
          carbsG: it.carbsG,
          fatG: it.fatG,
          externalId: it.externalId,
        ),
    ];

Future<bool> _logTemplate(
  LocalFoodStore foods,
  AccountMark mark,
  StoredMealTemplate t,
  String? slot,
  DateTime startedAt,
) async {
  final inputs = entriesFromTemplate(
    PlannedTemplate(
      name: t.name,
      mealSlot: t.mealSlot,
      items: [
        for (final (i, it) in t.items.indexed)
          PlannedTemplateItem(
            position: i,
            itemName: it.itemName,
            mealSlot: it.mealSlot,
            calories: it.calories,
            proteinG: it.proteinG,
            carbsG: it.carbsG,
            fatG: it.fatG,
            externalId: it.externalId,
          ),
      ],
    ),
    slotOverride: slot,
  );
  final estimates = _estimatedFoods(foods);
  for (final it in inputs) {
    await foods.createLocal(
      mark: mark,
      startedAt: startedAt,
      itemName: it.itemName,
      mealSlot: it.mealSlot,
      calories: it.calories,
      proteinG: it.proteinG,
      carbsG: it.carbsG,
      fatG: it.fatG,
      productRef: it.productRef,
      isEstimate: estimates.contains(_foodKey(
          it.itemName, it.calories, it.proteinG, it.carbsG, it.fatG)),
    );
  }
  return inputs.isNotEmpty;
}

Future<bool> _logRecipe(
  LocalFoodStore foods,
  AccountMark mark,
  StoredRecipe r,
  String? slot,
  DateTime startedAt,
) async {
  final input = logInputFromRecipe(
    PlannedRecipe(
      name: r.name,
      servings: r.servings,
      mealSlot: r.mealSlot,
      ingredients: _planned(r),
    ),
    slotOverride: slot,
  );
  if (input == null) return false;
  final estimates = _estimatedFoods(foods);
  await foods.createLocal(
    mark: mark,
    startedAt: startedAt,
    itemName: input.itemName,
    mealSlot: input.mealSlot,
    calories: input.calories,
    proteinG: input.proteinG,
    carbsG: input.carbsG,
    fatG: input.fatG,
    productRef: input.productRef,
    isEstimate: r.ingredients.any((it) => estimates.contains(_foodKey(
        it.itemName, it.calories, it.proteinG, it.carbsG, it.fatG))),
  );
  return true;
}

/// `meal_template_items` and `recipe_ingredients` have no estimate column, so
/// the mark is read back from the food log: a saved food with the name and
/// amounts of an entry marked as a guess is that guess.
Set<Object> _estimatedFoods(LocalFoodStore foods) => {
      for (final row in foods.rows)
        if (FoodEntry.fromRow(row) case final e when e.isEstimate)
          _foodKey(e.itemName, e.calories, e.proteinG, e.carbsG, e.fatG),
    };

/// Amounts to 0.1, which is all the server's columns keep.
Object _foodKey(String name, double? kcal, double? protein, double? carbs,
    double? fat) {
  int? tenths(double? v) => v == null ? null : (v * 10).round();
  return (
    name.trim(),
    tenths(kcal),
    tenths(protein),
    tenths(carbs),
    tenths(fat),
  );
}

/// Stores with a save under way, so a second tap cannot open a second dialog
/// or write a second copy.
final _saving = Expando<bool>();

/// Ask for a name and save [entries], one meal's foods, as a saved meal.
/// Resolves true once it is in [templates]; the caller then confirms and
/// syncs. A failure is reported here.
Future<bool> saveEntriesAsMeal(
  BuildContext context, {
  required LocalMealTemplateStore templates,
  required List<FoodEntry> entries,
}) async {
  if (entries.isEmpty || _saving[templates] == true) return false;
  _saving[templates] = true;
  final mark = templates.accountMark();
  final l10n = AppLocalizations.of(context);
  try {
    final name = await _askMealName(context, l10n);
    FocusManager.instance.primaryFocus?.unfocus();
    if (name == null || !context.mounted) return false;
    final draft = templateFromEntries(name, [
      for (final e in entries)
        TemplateSourceEntry(
          itemName: e.itemName,
          mealSlot: e.mealSlot,
          calories: e.calories,
          proteinG: e.proteinG,
          carbsG: e.carbsG,
          fatG: e.fatG,
          productRef: e.productRef,
        ),
    ]);
    await templates.createLocal(
      mark: mark,
      name: draft.name,
      mealSlot: draft.mealSlot,
      items: [
        for (final it in draft.items)
          StoredMealTemplateItem(
            itemName: it.itemName,
            mealSlot: it.mealSlot,
            calories: it.calories,
            proteinG: it.proteinG,
            carbsG: it.carbsG,
            fatG: it.fatG,
            externalId: it.externalId,
          ),
      ],
    );
    return true;
  } catch (e) {
    debugPrint('nutrition template save failed: $e');
    if (context.mounted) {
      showTopBanner(
          context, l10n.nutritionTemplateSaveFailed(friendlyError(l10n, e)));
    }
    return false;
  } finally {
    _saving[templates] = null;
  }
}

/// Ask for a name and servings and save [entries], one meal's foods, as a
/// recipe. Resolves as [saveEntriesAsMeal] does.
Future<bool> saveEntriesAsRecipe(
  BuildContext context, {
  required LocalRecipeStore recipes,
  required List<FoodEntry> entries,
}) async {
  if (entries.isEmpty || _saving[recipes] == true) return false;
  _saving[recipes] = true;
  final mark = recipes.accountMark();
  final l10n = AppLocalizations.of(context);
  try {
    final asked = await _askRecipe(context, l10n);
    FocusManager.instance.primaryFocus?.unfocus();
    if (asked == null || !context.mounted) return false;
    final draft = recipeFromEntries(asked.name, [
      for (final e in entries)
        RecipeSourceEntry(
          itemName: e.itemName,
          mealSlot: e.mealSlot,
          calories: e.calories,
          proteinG: e.proteinG,
          carbsG: e.carbsG,
          fatG: e.fatG,
          productRef: e.productRef,
        ),
    ]);
    await recipes.createLocal(
      mark: mark,
      name: draft.name,
      servings: asked.servings,
      mealSlot: draft.mealSlot,
      ingredients: [
        for (final it in draft.ingredients)
          StoredRecipeIngredient(
            itemName: it.itemName,
            quantity: it.quantity,
            calories: it.calories,
            proteinG: it.proteinG,
            carbsG: it.carbsG,
            fatG: it.fatG,
            externalId: it.externalId,
          ),
      ],
    );
    return true;
  } catch (e) {
    debugPrint('nutrition recipe save failed: $e');
    if (context.mounted) {
      showTopBanner(
          context, l10n.nutritionRecipeSaveFailed(friendlyError(l10n, e)));
    }
    return false;
  } finally {
    _saving[recipes] = null;
  }
}

/// A dialog's buttons as the end of its scrolling content. `AlertDialog.actions`
/// stays outside the scroll, and at 2x text over the keyboard the stacked
/// buttons alone are taller than a small phone has left.
Widget _actions(List<Widget> buttons) => Padding(
      padding: const EdgeInsets.only(top: AppSpace.md),
      child: OverflowBar(
        alignment: MainAxisAlignment.end,
        overflowAlignment: OverflowBarAlignment.end,
        spacing: AppSpace.sm,
        children: buttons,
      ),
    );

Future<String?> _askMealName(BuildContext context, AppLocalizations l10n) {
  final controller = TextEditingController();
  void save(BuildContext ctx) {
    if (refuseTooLong(ctx, [controller])) return;
    Navigator.pop(ctx, controller.text);
  }

  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text(l10n.nutritionSaveAsMealTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: controller,
            autofocus: true,
            buildCounter: charLimitCounter(controller, 120, onlyOver: true),
            decoration: InputDecoration(
              labelText: l10n.nutritionTemplateName,
              hintText: l10n.nutritionTemplateNamePlaceholder,
            ),
            onSubmitted: (_) => save(ctx),
          ),
          _actions([
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l10n.nutritionCancel),
            ),
            TextButton(
              onPressed: () => save(ctx),
              child: Text(l10n.nutritionSaveTemplate),
            ),
          ]),
        ],
      ),
    ),
  );
}

Future<({String name, double servings})?> _askRecipe(
    BuildContext context, AppLocalizations l10n) {
  // `recipes.servings` has a floor of 1 in the column and no ceiling there,
  // but `numeric(5,1)` has one — so an unbounded field turned a mistyped 9
  // into a raw 22003 and a typed 0 into a 23514 (decisions § 792). The
  // dialog refuses rather than clamping: silently rewriting a typed number
  // is the same swallow one layer down.
  const servingsKey = 'recipes.servings';
  final nameController = TextEditingController();
  final servingsController =
      TextEditingController(text: '${columnMin(servingsKey).toInt()}');
  String boundText(num v) => formatFixed(
      v.toDouble(), v == v.roundToDouble() ? 0 : 1, activeLocaleTag);
  return showDialog<({String name, double servings})>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) {
        final typed = parseTypedDecimal(servingsController.text);
        final outOfRange =
            typed != null && !withinColumnLimit(servingsKey, typed);
        return AlertDialog(
          scrollable: true,
          title: Text(l10n.nutritionSaveAsRecipeTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FieldColumn(children: [
                TextField(
                  controller: nameController,
                  autofocus: true,
                  buildCounter:
                      charLimitCounter(nameController, 120, onlyOver: true),
                  decoration: InputDecoration(
                    labelText: l10n.nutritionRecipeName,
                    hintText: l10n.nutritionRecipeNamePlaceholder,
                  ),
                ),
                TextField(
                  controller: servingsController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setDialogState(() {}),
                  decoration: InputDecoration(
                    labelText: l10n.nutritionRecipeServings,
                    errorText: outOfRange
                        ? l10n.limitsServingsOutOfRange(
                            boundText(columnMin(servingsKey)),
                            boundText(columnMax(servingsKey)))
                        : null,
                  ),
                ),
              ]),
              const SizedBox(height: 8),
              Text(l10n.nutritionRecipeServingsHint,
                  style: Theme.of(ctx).textTheme.bodySmall),
              _actions([
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(l10n.nutritionCancel),
                ),
                TextButton(
                  onPressed: outOfRange
                      ? null
                      : () {
                          if (refuseTooLong(ctx, [nameController])) return;
                          Navigator.pop(
                            ctx,
                            (
                              name: nameController.text,
                              servings: typed ?? columnMin(servingsKey).toDouble(),
                            ),
                          );
                        },
                  child: Text(l10n.nutritionSaveRecipe),
                ),
              ]),
            ],
          ),
        );
      },
    ),
  );
}
