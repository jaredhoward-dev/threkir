import 'package:api_client/api_client.dart';
import 'package:flutter/foundation.dart';

import 'local_meal_template_store.dart';
import 'local_recipe_store.dart';
import 'offline_sync_store.dart';

/// Another owner's store writes the same files: Today's Log food form deletes
/// saved foods, and an answer in Waiting for you changes them. Without this,
/// one still waiting to be sent came back with the account's copy, and its
/// delete was lost.
Future<void> rereadStore(OfflineSyncStore store) async {
  if (store.dir != null) await store.loadAll();
}

/// Reads the runner's saved meals, foods included, over the phone's copy.
/// Resolves whether they are the account's now; a failure keeps the copy.
Future<bool> readSavedMeals(ApiClient api, LocalMealTemplateStore store,
    bool Function() leftAccount) async {
  try {
    final summaries = await api.fetchMealTemplates();
    final detailed = <({
      Map<String, dynamic> template,
      List<StoredMealTemplateItem> items
    })>[];
    for (final t in summaries) {
      final d = await api.fetchMealTemplateDetail(t.id);
      if (d == null) continue;
      detailed.add((
        template: d.template.toJson(),
        items: [
          for (final it in d.items)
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
      ));
    }
    if (leftAccount()) return false;
    await rereadStore(store);
    if (leftAccount()) return false;
    await store.replaceFromServer(detailed);
    if (store.hasPending) await store.syncWithServer(api);
    return true;
  } catch (e) {
    debugPrint('saved meals: read failed: $e');
    return false;
  }
}

/// [readSavedMeals] for recipes and their ingredients.
Future<bool> readSavedRecipes(ApiClient api, LocalRecipeStore store,
    bool Function() leftAccount) async {
  try {
    final summaries = await api.fetchRecipes();
    final detailed = <({
      Map<String, dynamic> recipe,
      List<StoredRecipeIngredient> ingredients
    })>[];
    for (final r in summaries) {
      final d = await api.fetchRecipeDetail(r.id);
      if (d == null) continue;
      detailed.add((
        recipe: d.recipe.toJson(),
        ingredients: [
          for (final it in d.ingredients)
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
      ));
    }
    if (leftAccount()) return false;
    await rereadStore(store);
    if (leftAccount()) return false;
    await store.replaceFromServer(detailed);
    if (store.hasPending) await store.syncWithServer(api);
    return true;
  } catch (e) {
    debugPrint('saved recipes: read failed: $e');
    return false;
  }
}
