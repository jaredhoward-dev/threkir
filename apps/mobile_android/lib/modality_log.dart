import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart'
    show FoodEntry, serialiseStoreWrite;
import 'package:flutter/material.dart';

import 'deleted_items.dart' show recentlyDeletedSwitch;
import 'food_memory.dart';
import 'health_consent_gate.dart';
import 'l10n/gen/app_localizations.dart';
import 'local_food_store.dart';
import 'local_gym_store.dart';
import 'local_meal_template_store.dart';
import 'local_recipe_store.dart';
import 'nutrition_saved_foods.dart';
import 'offline_sync_store.dart';
import 'preferences.dart';
import 'screens/gym_screen.dart' show gymExerciseSuggestions, refreshGymCatalogue;
import 'settings_sync.dart';
import 'widgets/gym_compose_sheet.dart';
import 'widgets/nutrition_log_sheet.dart';
import 'widgets/single_flight.dart';

/// Opens the workout form over whatever is showing, for a page outside the Gym
/// tab (Today's ⋮). The form opens at once and the exercise catalogue reaches
/// it when it lands.
Future<void> logWorkoutFrom(
  BuildContext context, {
  required ApiClient? api,
  required LocalGymStore store,
}) async {
  final catalogue = ValueNotifier<GymCatalogueState>(
      (entries: const [], unavailable: true));
  if (api != null && api.userId != null) {
    unawaited(refreshGymCatalogue(api, catalogue));
  }
  final saved = await showGymComposeSheet(
    context: context,
    store: store,
    suggestions: gymExerciseSuggestions(store.workouts),
    catalogueSource: catalogue,
    api: api,
  );
  if (saved == true) await _drain(api, store.syncWithServer);
}

/// One food form at a time over each navigator. Keyed on it because a form
/// whose navigator is torn down never reports that it closed.
final _foodForms = Expando<SingleFlight>();

/// Opens the food form over whatever is showing. A food log is health data,
/// kept only with consent (decisions § 2514). A call while another is asking,
/// loading or showing its form does nothing; the sync afterwards holds nobody
/// up.
Future<void> logFoodFrom(
  BuildContext context, {
  required ApiClient? api,
  required LocalFoodStore store,
  required Preferences preferences,
  required SettingsSyncService? settingsSync,
}) async {
  final mark = store.accountMark();
  final flight = _foodForms[Navigator.of(context)] ??= SingleFlight();
  Future<void>? sync;
  await flight.openOnce(() async {
    if (!await ensureFoodLogConsent(context,
            api: api, settingsSync: settingsSync, preferences: preferences) ||
        !context.mounted) {
      return;
    }
    final templates = LocalMealTemplateStore();
    final recipes = LocalRecipeStore();
    final templatesLoad = _load(templates);
    final recipesLoad = _load(recipes);
    try {
      // The switch is asked while the saved foods load, so the delete offers
      // a restore only on an answer this form asked for itself.
      final [hasTemplates, hasRecipes, _] = await Future.wait([
        for (final load in [templatesLoad, recipesLoad])
          load.timeout(_savedFoodsWait, onTimeout: () => false),
        recentlyDeletedSwitch
            .ask(api)
            .then((_) => true)
            .timeout(_savedFoodsWait, onTimeout: () => false),
      ]);
      if (!context.mounted || !mark.stands) return;
      final l10n = AppLocalizations.of(context);
      final deleted = <DeletedSavedFood>[];
      final options = LiveSavedFoods(
        () => [
          for (final option in savedFoodOptions(
            foods: store,
            templates: templates,
            recipes: recipes,
            mark: mark,
            l10n: l10n,
            api: api,
            deleted: deleted,
          ))
            if (option.isRecipe ? hasRecipes : hasTemplates) option,
        ],
        [templates, recipes],
      );
      final bool? added;
      try {
        added = await showNutritionLogSheet(
          context: context,
          store: store,
          recentFor: (slot) =>
              recentFoods(store.rows.map(FoodEntry.fromRow), slot: slot),
          savedSource: options,
        );
      } finally {
        options.dispose();
      }
      final account = api?.userId;
      sync = Future.wait([
        if (added == true) _drain(api, store.syncWithServer),
        if (hasTemplates) _finishDeletes(api, templates),
        if (hasRecipes) _finishDeletes(api, recipes),
      ]).then((_) {
        if (context.mounted && mark.stands && api?.userId == account) {
          saySavedFoodsDeleted(context, deleted);
        }
      });
    } finally {
      // A load or a sync still running notifies its store when it ends.
      final synced = sync ?? Future<void>.value();
      unawaited(Future.wait([templatesLoad, synced])
          .whenComplete(templates.dispose));
      unawaited(
          Future.wait([recipesLoad, synced]).whenComplete(recipes.dispose));
    }
  });
  await sync;
}

/// How long the food form waits for the saved meals and recipes on disk; it
/// opens without the ones that take longer.
const _savedFoodsWait = Duration(seconds: 2);

/// Whether [store] loaded. Never throws.
Future<bool> _load(OfflineSyncStore store) async {
  try {
    await store.init();
    return true;
  } catch (e) {
    debugPrint('modality log: ${store.debugLabel} init failed: $e');
    return false;
  }
}

/// The form reports foods added, not saved ones deleted, and can close while a
/// delete is still being written. An empty turn on the write chain waits for
/// that delete. Only for a [store] that loaded.
Future<void> _finishDeletes(ApiClient? api, OfflineSyncStore store) async {
  await serialiseStoreWrite(store.dir!.path, () async {});
  if (store.hasPending) await _drain(api, store.syncWithServer);
}

/// Best-effort: the local store has already notified, and a failure leaves
/// the row pending for the next sync trigger.
Future<void> _drain(
    ApiClient? api, Future<void> Function(ApiClient) sync) async {
  if (api == null || api.userId == null) return;
  try {
    await sync(api);
  } catch (e) {
    debugPrint('modality log sync failed: $e');
  }
}
