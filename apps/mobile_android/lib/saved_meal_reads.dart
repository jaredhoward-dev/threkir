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

/// Reads all the runner's saved meals, foods included, over the phone's copy, so
/// one deleted elsewhere goes. Resolves whether they are the account's now; a
/// failure, of any part, keeps the copy.
Future<bool> readSavedMeals(ApiClient api, LocalMealTemplateStore store,
    bool Function() leftAccount) async {
  try {
    var taken = false;
    await store.refreshWith(() async => [
      for (final t in await api.fetchAllMealTemplates())
        (
          template: t.template.toJson(),
          items: [for (final it in t.items) StoredMealTemplateItem.fromRow(it)],
        ),
    ], (answer) async {
      if (leftAccount()) return;
      await rereadStore(store);
      await store.replaceFromServer(answer);
      taken = true;
    });
    if (!taken) return false;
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
    var taken = false;
    await store.refreshWith(() async => [
      for (final r in await api.fetchAllRecipes())
        (
          recipe: r.recipe.toJson(),
          ingredients: [
            for (final it in r.ingredients) StoredRecipeIngredient.fromRow(it),
          ],
        ),
    ], (answer) async {
      if (leftAccount()) return;
      await rereadStore(store);
      await store.replaceFromServer(answer);
      taken = true;
    });
    if (!taken) return false;
    if (store.hasPending) await store.syncWithServer(api);
    return true;
  } catch (e) {
    debugPrint('saved recipes: read failed: $e');
    return false;
  }
}
