import 'package:api_client/api_client.dart';
import 'package:flutter/foundation.dart';

import 'local_meal_template_store.dart';
import 'local_recipe_store.dart';
import 'offline_sync_store.dart';

/// How many saved meals, or recipes, one read brings.
const _kPage = 100;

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
    var taken = false;
    await store.refreshWith(() async {
      final summaries = await api.fetchMealTemplates(limit: _kPage);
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
            for (final it in d.items) StoredMealTemplateItem.fromRow(it),
          ],
        ));
      }
      return (
        rows: detailed,
        // By the summaries: one deleted since has no detail, and the page was
        // full all the same.
        start: summaries.length < _kPage
            ? null
            : startOfFullPage([for (final s in summaries) s.lastModifiedAt]),
      );
    }, (answer) async {
      if (leftAccount()) return;
      await rereadStore(store);
      await store.replaceFromServer(answer.rows, windowStart: answer.start);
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
    await store.refreshWith(() async {
      final summaries = await api.fetchRecipes(limit: _kPage);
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
            for (final it in d.ingredients) StoredRecipeIngredient.fromRow(it),
          ],
        ));
      }
      return (
        rows: detailed,
        // By the summaries: one deleted since has no detail, and the page was
        // full all the same.
        start: summaries.length < _kPage
            ? null
            : startOfFullPage([for (final s in summaries) s.lastModifiedAt]),
      );
    }, (answer) async {
      if (leftAccount()) return;
      await rereadStore(store);
      await store.replaceFromServer(answer.rows, windowStart: answer.start);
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
