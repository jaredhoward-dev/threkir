import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';

import 'health_consent_gate.dart';
import 'local_food_store.dart';
import 'local_gym_store.dart';
import 'preferences.dart';
import 'screens/gym_screen.dart' show gymExerciseSuggestions;
import 'settings_sync.dart';
import 'widgets/gym_compose_sheet.dart';
import 'widgets/nutrition_log_sheet.dart';

/// Opens the workout form over whatever is showing, for the pages outside the
/// Gym tab that offer it (Today's ⋮, the History timeline).
Future<void> logWorkoutFrom(
  BuildContext context, {
  required ApiClient? api,
  required LocalGymStore store,
}) async {
  final saved = await showGymComposeSheet(
    context: context,
    store: store,
    suggestions: gymExerciseSuggestions(store.workouts),
  );
  if (saved == true) await _drain(api, store.syncWithServer);
}

/// Opens the food form over whatever is showing. A food log is health data,
/// kept only with consent (decisions § 2514).
Future<void> logFoodFrom(
  BuildContext context, {
  required ApiClient? api,
  required LocalFoodStore store,
  required Preferences preferences,
  required SettingsSyncService? settingsSync,
}) async {
  if (!await ensureFoodLogConsent(context,
          api: api, settingsSync: settingsSync, preferences: preferences) ||
      !context.mounted) {
    return;
  }
  final saved = await showNutritionLogSheet(context: context, store: store);
  if (saved == true) await _drain(api, store.syncWithServer);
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
