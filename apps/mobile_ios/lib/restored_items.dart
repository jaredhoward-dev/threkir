import 'package:api_client/api_client.dart';
import 'package:flutter/foundation.dart';

import 'backend_timeout.dart';
import 'deleted_items.dart';
import 'local_food_store.dart';
import 'local_gym_store.dart';
import 'local_meal_template_store.dart';
import 'local_recipe_store.dart';
import 'local_routine_store.dart';
import 'local_run_store.dart';
import 'offline_sync_store.dart';

/// Changes when a session plan has been restored. Plans have no store on the
/// phone, so the Gym tab's open list reads the server again on this.
final ValueNotifier<int> restoredSessionPlans = ValueNotifier(0);

/// What the phone's own copies need around a restore from Recently deleted
/// (issue #1684 P3.8, decisions § 3214).
///
/// [prepare] goes first: a delete of the same item still waiting on this phone
/// would otherwise reach the server after the restore and delete the item for
/// good. [show] then reads that one item. A list refresh is not enough: it
/// brings the newest hundred, and a restored workout can be older than those.
class RestoredItems {
  RestoredItems({
    required this.api,
    LocalGymStore? gymStore,
    LocalFoodStore? foodStore,
    LocalRoutineStore? routineStore,
    LocalRunStore? runStore,
    LocalMealTemplateStore? mealStore,
    LocalRecipeStore? recipeStore,
    this.timeout = kBackendLoadTimeout,
  })  : _gym = gymStore,
        _food = foodStore,
        _routines = routineStore,
        _meals = mealStore,
        _recipes = recipeStore,
        _runs = runStore ?? LocalRunStore.app;

  final ApiClient? api;
  final Duration timeout;
  LocalGymStore? _gym;
  LocalFoodStore? _food;
  LocalRoutineStore? _routines;
  LocalMealTemplateStore? _meals;
  LocalRecipeStore? _recipes;
  final LocalRunStore? _runs;

  final List<OfflineSyncStore> _own = [];

  T _made<T extends OfflineSyncStore>(T store) {
    _own.add(store);
    return store;
  }

  /// Closes the stores opened here, and none that was passed in.
  void dispose() {
    for (final store in _own) {
      store.dispose();
    }
    if (_own.contains(_gym)) _gym = null;
    if (_own.contains(_food)) _food = null;
    if (_own.contains(_routines)) _routines = null;
    if (_own.contains(_meals)) _meals = null;
    if (_own.contains(_recipes)) _recipes = null;
    _own.clear();
  }

  Future<LocalGymStore> _gymStore() async =>
      _gym ??= await _opened(LocalGymStore.app ?? _made(LocalGymStore()));
  Future<LocalFoodStore> _foodStore() async =>
      _food ??= await _opened(LocalFoodStore.app ?? _made(LocalFoodStore()));
  Future<LocalRoutineStore> _routineStore() async =>
      _routines ??= await _opened(_made(LocalRoutineStore()));
  Future<LocalMealTemplateStore> _mealStore() async =>
      _meals ??= await _opened(_made(LocalMealTemplateStore()));
  Future<LocalRecipeStore> _recipeStore() async =>
      _recipes ??= await _opened(_made(LocalRecipeStore()));

  static Future<T> _opened<T extends OfflineSyncStore>(T store) async {
    if (store.dir == null) await store.init();
    return store;
  }

  /// Throws when a waiting delete could not be taken back. The caller must not
  /// restore then.
  Future<void> prepare(DeletedItem item) async {
    final OfflineSyncStore store;
    switch (item.kind) {
      case DeletedItemKind.food:
        store = await _foodStore();
      case DeletedItemKind.gymWorkout:
        store = await _gymStore();
      case DeletedItemKind.gymRoutine:
        store = await _routineStore();
      case DeletedItemKind.savedMeal:
        store = await _mealStore();
      case DeletedItemKind.recipe:
        store = await _recipeStore();
      case DeletedItemKind.sessionPlan:
        return;
      case DeletedItemKind.run:
        final runs = _runs;
        if (runs == null) throw StateError('restored items: no run store');
        await runs.clearPendingRemoteDelete(item.id).timeout(timeout);
        return;
    }
    await store.forgetDelete(item.id, wait: timeout);
  }

  /// Whether the item is on this phone again. Never throws: it is back on the
  /// server whatever happens here.
  Future<bool> show(DeletedItem item) async {
    if (item.kind == DeletedItemKind.sessionPlan) {
      restoredSessionPlans.value++;
      return true;
    }
    final api = this.api;
    final reader = api?.userId;
    if (api == null || reader == null) return false;
    // A row read for an account that has since signed out must not be written
    // for the next one.
    bool sameReader() => api.userId == reader;
    try {
      return await _pull(api, item, sameReader).timeout(timeout);
    } catch (e) {
      debugPrint('restored items: reading the ${item.kind.wire} failed: $e');
      return false;
    }
  }

  Future<bool> _pull(
    ApiClient api,
    DeletedItem item,
    bool Function() sameReader,
  ) async {
    switch (item.kind) {
      case DeletedItemKind.food:
        final at = item.itemDate;
        if (at == null) return false;
        final store = await _foodStore();
        final mark = store.accountMark();
        final rows = await api.fetchFoodLog(
          from: at,
          to: at.add(const Duration(seconds: 1)),
        );
        for (final row in rows) {
          if (row.id != item.id) continue;
          if (!sameReader()) return false;
          final json = row.toJson();
          await store.installRestored(
            StoredFood(
              row: json,
              syncState: SyncState.synced,
              lastModifiedAt: storedClockOrEpoch(json['last_modified_at']),
            ),
            mark: mark,
          );
          return true;
        }
        return false;
      case DeletedItemKind.gymWorkout:
        final store = await _gymStore();
        final shown =
            await store.pullOne(api, item.id, mayWrite: sameReader);
        return shown ?? false;
      case DeletedItemKind.gymRoutine:
        final store = await _routineStore();
        final mark = store.accountMark();
        final found = await api.fetchGymRoutineDetail(item.id);
        if (found == null || !sameReader()) return false;
        final json = found.routine.toJson();
        await store.installRestored(
          StoredRoutine(
            row: json,
            exercises: StoredRoutineExercise.fromDetail(found.exercises),
            syncState: SyncState.synced,
            lastModifiedAt: storedClockOrEpoch(json['last_modified_at']),
          ),
          mark: mark,
        );
        return true;
      case DeletedItemKind.savedMeal:
        final store = await _mealStore();
        final mark = store.accountMark();
        final found = await api.fetchMealTemplateDetail(item.id);
        if (found == null || !sameReader()) return false;
        final json = found.template.toJson();
        await store.installRestored(
          StoredMealTemplate(
            row: json,
            items: [
              for (final it in found.items) StoredMealTemplateItem.fromRow(it),
            ],
            syncState: SyncState.synced,
            lastModifiedAt: storedClockOrEpoch(json['last_modified_at']),
          ),
          mark: mark,
        );
        return true;
      case DeletedItemKind.recipe:
        final store = await _recipeStore();
        final mark = store.accountMark();
        final found = await api.fetchRecipeDetail(item.id);
        if (found == null || !sameReader()) return false;
        final json = found.recipe.toJson();
        await store.installRestored(
          StoredRecipe(
            row: json,
            ingredients: [
              for (final it in found.ingredients)
                StoredRecipeIngredient.fromRow(it),
            ],
            syncState: SyncState.synced,
            lastModifiedAt: storedClockOrEpoch(json['last_modified_at']),
          ),
          mark: mark,
        );
        return true;
      case DeletedItemKind.sessionPlan:
        return true;
      case DeletedItemKind.run:
        final runs = _runs;
        if (runs == null) return false;
        final back = await api.getRunsByIds([item.id]);
        if (back.isEmpty || !sameReader()) return false;
        await runs.saveManyFromRemote(back);
        return runs.hasRun(item.id);
    }
  }
}
