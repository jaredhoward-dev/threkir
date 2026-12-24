import 'package:api_client/api_client.dart';
import 'package:flutter/foundation.dart';

import 'backend_timeout.dart';
import 'local_gym_store.dart';
import 'local_meal_template_store.dart';
import 'local_recipe_store.dart';
import 'saved_meal_reads.dart';
import 'water_days.dart';

/// The phone's own copy around an answer in "Waiting for you" (issue #1684
/// P3.4, decisions §§ 3223, 3235): workouts, a day's water, saved meals and
/// recipes. For any other kind there is nothing to do.
class ChangedItems {
  ChangedItems({
    required this.api,
    LocalGymStore? gymStore,
    LocalMealTemplateStore? mealStore,
    LocalRecipeStore? recipeStore,
    this.timeout = kBackendLoadTimeout,
    this.sendWait = kLocalSaveSyncWait,
  })  : _gym = gymStore,
        _meals = mealStore,
        _recipes = recipeStore;

  final ApiClient? api;
  final Duration timeout;
  final Duration sendWait;
  LocalGymStore? _gym;
  LocalMealTemplateStore? _meals;
  LocalRecipeStore? _recipes;

  Future<LocalGymStore> _gymStore() async {
    final store = _gym ??= LocalGymStore.app ?? LocalGymStore();
    if (store.dir == null) await store.init();
    return store;
  }

  static bool _isWorkout(ChangeRequest r) =>
      r.itemKind == 'gym_workout' && r.itemId != null;

  static String? _waterDay(ChangeRequest r) =>
      switch ((r.itemKind, r.before['day'])) {
        ('water_day', final String day) => day,
        _ => null,
      };

  /// Sends what this phone still holds for the same item, so the server weighs
  /// the request against it. False while it cannot be sent: approved now, an
  /// edit would land later on top of the change, or be lost with a workout the
  /// change deleted, and a tap would add to a total that had counted it.
  /// A saved meal or recipe is only made and deleted on the phone, never
  /// edited, so nothing of one can be waiting.
  Future<bool> prepare(ChangeRequest request) async {
    final api = this.api;
    if (api == null) return true;
    if (_waterDay(request) case final day?) {
      final water = WaterDays.of(api);
      await water.send();
      return !water.waitingOf(day);
    }
    if (!_isWorkout(request)) return true;
    final store = await _gymStore();
    return store.syncRowBriefly(api, request.itemId!, wait: sendWait);
  }

  /// Whether this phone shows the item as the server now has it. Never throws:
  /// the change is made whatever happens here.
  Future<bool> show(ChangeRequest request) async {
    final read = switch (request.itemKind) {
      'gym_workout' when request.itemId != null => _showWorkout,
      'water_day' when _waterDay(request) != null => _showWater,
      'saved_meal' => _showMeals,
      'recipe' => _showRecipes,
      _ => null,
    };
    if (read == null) return true;
    final api = this.api;
    final reader = api?.userId;
    if (api == null || reader == null) return false;
    try {
      return await read(api, request, () => api.userId == reader)
          .timeout(timeout);
    } catch (e) {
      debugPrint('changed items: reading the ${request.itemKind} failed: $e');
      return false;
    }
  }

  Future<bool> _showWorkout(
      ApiClient api, ChangeRequest r, bool Function() sameReader) async {
    final store = await _gymStore();
    return await store.pullOne(api, r.itemId!, mayWrite: sameReader) != null;
  }

  Future<bool> _showWater(ApiClient api, ChangeRequest r, bool Function() _) =>
      WaterDays.of(api).load(_waterDay(r)!);

  Future<bool> _showMeals(
      ApiClient api, ChangeRequest _, bool Function() sameReader) async {
    final store = _meals ??= LocalMealTemplateStore();
    if (store.dir == null) await store.init();
    return readSavedMeals(api, store, () => !sameReader());
  }

  Future<bool> _showRecipes(
      ApiClient api, ChangeRequest _, bool Function() sameReader) async {
    final store = _recipes ??= LocalRecipeStore();
    if (store.dir == null) await store.init();
    return readSavedRecipes(api, store, () => !sameReader());
  }
}

/// Changes when the runner has answered or undone a request, so Today's card
/// counts again and Nutrition reads the saved meals again.
final ValueNotifier<int> changeRequestsAnswered = ValueNotifier(0);

/// How many requests wait for the runner. Null while that is not known: signed
/// out, the switch off, or a failed read, all of which hide the way in.
Future<int?> waitingChangeCount(ApiClient? api) async {
  if (api?.userId == null) return null;
  try {
    final requests =
        await api!.fetchChangeRequests().timeout(kBackendLoadTimeout);
    return requests.where((r) => r.isWaiting).length;
  } catch (e) {
    if (e is! ChangeRequestsOff) debugPrint('waiting for you: count failed: $e');
    return null;
  }
}
