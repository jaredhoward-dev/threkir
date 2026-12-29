import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show parseIsoStrictValue;
import 'package:flutter/foundation.dart';

import 'backend_timeout.dart';
import 'local_food_store.dart';
import 'local_gym_store.dart';
import 'local_meal_template_store.dart';
import 'local_recipe_store.dart';
import 'local_routine_store.dart';
import 'local_run_store.dart';
import 'missing_run_pull.dart';
import 'offline_sync_store.dart';
import 'preferences.dart';
import 'saved_meal_reads.dart';
import 'screens/run_screen.dart' show runSessionBusy;
import 'settings_sync.dart';
import 'sync_service.dart';
import 'water_days.dart';

/// The phone's own copy around an answer in "Waiting for you" (issue #1684
/// P3.4, decisions §§ 3223, 3235, 3248, 3282): workouts, routines, food
/// entries, a day's water, saved meals, recipes, runs and the display
/// settings. For any other kind there is nothing to do.
class ChangedItems {
  ChangedItems({
    required this.api,
    LocalGymStore? gymStore,
    LocalRoutineStore? routineStore,
    LocalFoodStore? foodStore,
    LocalMealTemplateStore? mealStore,
    LocalRecipeStore? recipeStore,
    LocalRunStore? runStore,
    this.preferences,
    SettingsSyncService? settingsSync,
    ValueListenable<bool>? recording,
    this.timeout = kBackendLoadTimeout,
    this.sendWait = kLocalSaveSyncWait,
  })  : _gym = gymStore,
        _routines = routineStore,
        _food = foodStore,
        _meals = mealStore,
        _recipes = recipeStore,
        _runs = runStore,
        _settings = settingsSync,
        _recording = recording ?? runSessionBusy;

  final ApiClient? api;
  final Duration timeout;
  final Duration sendWait;
  final Preferences? preferences;
  final LocalRunStore? _runs;
  final SettingsSyncService? _settings;
  final ValueListenable<bool> _recording;
  LocalGymStore? _gym;
  LocalRoutineStore? _routines;
  LocalFoodStore? _food;
  LocalMealTemplateStore? _meals;
  LocalRecipeStore? _recipes;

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
    if (_own.contains(_routines)) _routines = null;
    if (_own.contains(_food)) _food = null;
    if (_own.contains(_meals)) _meals = null;
    if (_own.contains(_recipes)) _recipes = null;
    _own.clear();
  }

  Future<LocalGymStore> _gymStore() async {
    final store = _gym ??= LocalGymStore.app ?? _made(LocalGymStore());
    if (store.dir == null) await store.init();
    return store;
  }

  // Food has one store for the whole app. Routine screens each open their own
  // over the same files, so the one opened here is one more of those: what it
  // sends and reads reaches the others through OfflineSyncStore's peers.
  Future<LocalRoutineStore> _routineStore() async {
    final store = _routines ??= _made(LocalRoutineStore());
    if (store.dir == null) await store.init();
    return store;
  }

  Future<LocalFoodStore> _foodStore() async {
    final store = _food ??= LocalFoodStore.app ?? _made(LocalFoodStore());
    if (store.dir == null) await store.init();
    return store;
  }

  /// The store that may hold an unsent edit of the item, or null.
  Future<OfflineSyncStore?> _rowStore(ChangeRequest r) async =>
      r.itemId == null
          ? null
          : switch (r.itemKind) {
              'gym_workout' => await _gymStore(),
              'gym_routine' => await _routineStore(),
              'food' => await _foodStore(),
              _ => null,
            };

  static bool _isRun(ChangeRequest r) =>
      r.itemKind == 'run' && r.itemId != null;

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
  /// edited, so nothing of one can be waiting. A run edited on this phone is
  /// sent first, and the server then refuses the request as stale.
  Future<bool> prepare(ChangeRequest request) async {
    final api = this.api;
    if (api == null) return true;
    if (_waterDay(request) case final day?) {
      final water = WaterDays.of(api);
      await water.send();
      return !water.waitingOf(day);
    }
    if (_isRun(request)) {
      final runs = _runs ?? LocalRunStore.app;
      if (runs == null) return true;
      return pushPendingRunEdit(api, runs, request.itemId!)
          .timeout(sendWait, onTimeout: () => false);
    }
    final store = await _rowStore(request);
    if (store == null) return true;
    return store.syncRowBriefly(api, request.itemId!, wait: sendWait);
  }

  /// Whether this phone shows the item as the server now has it. Never throws:
  /// the change is made whatever happens here.
  Future<bool> show(ChangeRequest request) async {
    final read = switch (request.itemKind) {
      'gym_workout' when request.itemId != null => _showWorkout,
      'gym_routine' when request.itemId != null => _showRoutine,
      'food' when request.itemId != null => _showFood,
      'water_day' when _waterDay(request) != null => _showWater,
      'saved_meal' => _showMeals,
      'recipe' => _showRecipes,
      'run' when request.itemId != null => _showRun,
      'setting' => _showSetting,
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

  Future<bool> _showRoutine(
      ApiClient api, ChangeRequest r, bool Function() sameReader) async {
    final store = await _routineStore();
    final mark = store.accountMark();
    final found = await api.fetchGymRoutineDetail(r.itemId!);
    if (!sameReader()) return false;
    if (found == null) {
      await store.dropGone(r.itemId!);
      return true;
    }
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
  }

  /// An entry is read by when it was eaten, before or after the change. With
  /// neither known it cannot be read, and the copy here is left and said to be
  /// out of date.
  Future<bool> _showFood(
      ApiClient api, ChangeRequest r, bool Function() sameReader) async {
    final store = await _foodStore();
    final times = {
      ?parseIsoStrictValue(r.after?['started_at']),
      ?parseIsoStrictValue(r.before['started_at']),
      ?r.itemDate,
    };
    if (times.isEmpty) return false;
    final mark = store.accountMark();
    for (final at in times) {
      final rows = await api.fetchFoodLog(
          from: at, to: at.add(const Duration(seconds: 1)));
      if (!sameReader()) return false;
      for (final row in rows) {
        if (row.id != r.itemId) continue;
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
    }
    await store.dropGone(r.itemId!);
    return true;
  }

  /// Without the run store there is no copy here to bring up to date.
  Future<bool> _showRun(
      ApiClient api, ChangeRequest _, bool Function() sameReader) async {
    final runs = _runs ?? LocalRunStore.app;
    final prefs = preferences;
    if (runs == null || prefs == null) return true;
    await pullChangedRuns(api, runs, prefs, mayApply: sameReader);
    return true;
  }

  /// The settings are pulled again, and the pull tells everything that reads
  /// them, a paired Apple Watch included. Not applied while a run is recording,
  /// which keeps the units it started with: the refresh made when the run ends
  /// applies it. Without a settings sync there is no copy here to bring up to
  /// date. Waiting for you asks the app's server refresh for this read first,
  /// so this one is made only where no refresh reads the settings.
  Future<bool> _showSetting(
      ApiClient _, ChangeRequest _, bool Function() sameReader) async {
    final sync = _settings ?? activeSettingsSync();
    if (sync == null) return true;
    return sync.refresh(mayApply: () => sameReader() && !_recording.value);
  }

  Future<bool> _showWater(ApiClient api, ChangeRequest r, bool Function() _) =>
      WaterDays.of(api).load(_waterDay(r)!);

  Future<bool> _showMeals(
      ApiClient api, ChangeRequest _, bool Function() sameReader) async {
    final store = _meals ??= _made(LocalMealTemplateStore());
    if (store.dir == null) await store.init();
    return readSavedMeals(api, store, () => !sameReader());
  }

  Future<bool> _showRecipes(
      ApiClient api, ChangeRequest _, bool Function() sameReader) async {
    final store = _recipes ??= _made(LocalRecipeStore());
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
