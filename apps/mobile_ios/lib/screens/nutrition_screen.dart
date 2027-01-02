import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show FoodEntry;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../a11y_announce.dart';
import '../health_consent_gate.dart';
import '../adaptive_width.dart';
import '../auth_change_aware.dart';
import '../fab_clearance.dart';
import '../auth_error.dart';
import '../changed_items.dart' show changeRequestsAnswered;
import '../deleted_items.dart';
import '../diary_day.dart';
import '../disclosure_state.dart';
import '../exercise_day.dart';
import '../food_memory.dart';
import '../health_consent.dart';
import '../hydration.dart';
import '../l10n/gen/app_localizations.dart';
import '../local_food_store.dart';
import '../local_gym_store.dart';
import '../local_meal_template_store.dart';
import '../local_recipe_store.dart';
import '../local_run_store.dart';
import '../offline_sync_store.dart';
import '../nutrition_day_range.dart';
import '../nutrition_saved_foods.dart';
import '../nutrition_targets.dart';
import '../preferences.dart';
import '../saved_meal_reads.dart';
import '../water_days.dart';
import '../undo_queue.dart';
import '../nutrition_totals.dart';
import '../settings_sync.dart';
import '../widgets/nutrition_day_picker.dart';
import '../widgets/nutrition_edit_sheet.dart';
import '../widgets/nutrition_log_sheet.dart';
import '../widgets/nutrition_meal_card.dart';
import '../widgets/nutrition_summary_card.dart';
import '../widgets/nutrition_trends_section.dart';
import '../widgets/nutrition_water_card.dart';
import '../widgets/error_state.dart';
import '../widgets/pending_sync_banner.dart';
import '../widgets/top_banner.dart';
import '../widgets/undo_bar.dart';
import '../pro_sellable.dart';
import 'nutrition_meal_detail_screen.dart';
import 'plate_photo_screen.dart';
import 'nutrition_targets_screen.dart';
import 'settings_body_metrics_screen.dart';
import '../screen_names.dart';
import '../widgets/delete_item_dialog.dart';

/// Daily calorie + macro targets for the signed-in user, or null when a
/// required body metric is missing. Shared by [NutritionScreen] and the
/// Home nutrition card so the BMR inputs are resolved one way: height +
/// sex from `user_profiles`, latest weight from `body_metrics`, age from
/// the date-of-birth pref, and the activity-level + goal nutrition prefs.
/// Replaces the former hard-coded `moderate` / `maintain` defaults.
Future<NutritionTargets?> loadNutritionTargets(
  ApiClient api,
  SettingsService? settings, {
  double exerciseKcal = 0,
}) async {
  try {
    return await readNutritionTargets(api, settings,
        exerciseKcal: exerciseKcal);
  } catch (e) {
    debugPrint('nutrition targets read failed: $e');
    return null;
  }
}

/// [loadNutritionTargets] that throws when a read fails, for a caller that
/// must tell "no body metrics yet" (null) from "could not find out".
Future<NutritionTargets?> readNutritionTargets(
  ApiClient api,
  SettingsService? settings, {
  double exerciseKcal = 0,
}) async =>
    (await readTargetsByExercise(api, settings))(exerciseKcal);

/// [readNutritionTargets] for any amount of exercise, so a day whose workouts
/// change needs no second read of the body metrics.
Future<NutritionTargets? Function(double exerciseKcal)> readTargetsByExercise(
  ApiClient api,
  SettingsService? settings,
) async {
  final profile = await api.fetchMyProfile();
  final weightKg = await api.fetchLatestBodyWeightKg();
  // The settings-bag mirror already follows consent in both directions;
  // the profile column is the ungated age record, so its fallback takes the
  // Art 9 term (§ 718 / § 722).
  final dobIso = settings?.effective<String>(SettingsKeys.dateOfBirth) ??
      healthUseDob(profile);
  final ageYears = ageFromDob(dobIso, DateTime.now().millisecondsSinceEpoch);
  final activityLevel =
      settings?.effective<String>(SettingsKeys.nutritionActivityLevel) ??
          'moderate';
  final goal =
      settings?.effective<String>(SettingsKeys.nutritionGoal) ?? 'maintain';
  return (exerciseKcal) => computeNutritionTargets(BodyMetricsInput(
    weightKg: weightKg,
    heightCm: profile?.heightCm,
    ageYears: ageYears,
    sex: profile?.gender,
    activityLevel: activityLevel,
    goal: goal,
    exerciseKcal: exerciseKcal,
  ));
}

/// Phase 4 multi-modal Nutrition (decisions §63, multi_modal.md § Nutrition).
/// Mirrors web `/nutrition`: Mifflin-St Jeor macro rings vs targets (hidden
/// when body metrics are absent — anti-clutter), a meal-slot daily view, a
/// tap-to-increment water tracker, and a 7-day calorie trend. Reads + writes
/// route through [LocalFoodStore] so logging a meal works offline; a
/// best-effort server fetch overlays the last 7 days on mount.
class NutritionScreen extends StatefulWidget {
  final ApiClient? api;
  final LocalFoodStore store;

  /// Supplies the activity-level / goal / date-of-birth that feed the BMR
  /// target. Null in tests / signed-out — the rings then hide (anti-clutter).
  final SettingsSyncService? settingsSync;

  /// Whether to offer the plate-photo logger. Defaults to the deploy's
  /// capability manifest; tests inject an answer.
  final Future<bool> Function()? loadPlatePhotoAvailable;

  const NutritionScreen({
    super.key,
    required this.api,
    required this.store,
    this.settingsSync,
    this.loadPlatePhotoAvailable,
  });

  @override
  State<NutritionScreen> createState() => _NutritionScreenState();
}

const _waterUnitMl = 250;

/// How long a food push may run before its rows are shown as unsent and a
/// refresh goes on without it. Well inside [_kRefreshTimeout].
const _kPushQuiet = Duration(seconds: 10);

/// How long the run and gym stores must be quiet before the workouts are read
/// again.
const _kWorkoutsQuiet = Duration(seconds: 2);

const _kDisclosureScope = 'nutrition';
const _kMacrosKey = 'macros';

/// Deadline for the whole arrival refresh. Generous — it is a ceiling on a
/// stall, not a latency budget.
const _kRefreshTimeout = Duration(seconds: 25);

class _NutritionScreenState extends State<NutritionScreen>
    with
        AutomaticKeepAliveClientMixin,
        WidgetsBindingObserver,
        AuthChangeAware<NutritionScreen> {
  /// This screen is a tab body of `fitness_hub_screen`'s `TabBarView`,
  /// which disposes the tabs either side of the visible one. Without this
  /// the whole arrival refresh — seven round trips — reran on every return
  /// to the tab, and the day the user had stepped to was lost with it.
  /// Matches `RunsScreen` / `GymScreen`, the hub's sibling tabs.
  @override
  bool get wantKeepAlive => true;

  bool _isOnline = true;

  /// The goal and active minutes, each kept with the day it is about: a day's
  /// workouts raise its goal, so another day's figure is a wrong one.
  /// `workoutsRead` and a null `exercise` record that they could not be read.
  ({String day, NutritionTargets? targets, bool workoutsRead})? _dayTargets;
  ({String day, DayExercise? exercise})? _dayExercise;

  /// The targets for any amount of exercise, from the last read of the body
  /// metrics.
  NutritionTargets? Function(double exerciseKcal)? _targetsFor;

  final _runStore = LocalRunStore.app;
  final _gymStore = LocalGymStore.app;
  late AccountWorkoutDays _workoutDays;
  final _changedWorkoutDays = <String>{};
  Timer? _workoutsQuiet;
  int _workoutReads = 0;

  NutritionTargets? get _targets =>
      _targetsKnown ? _dayTargets!.targets : null;

  /// Whether [_targets] is an answer. Until a read lands (and for as long as
  /// the phone is offline) null means "not known", and asking for body
  /// metrics the runner may have given already would be wrong.
  bool get _targetsKnown => _dayTargets?.day == _viewDate;

  /// The days the account has answered for, and each one's goal. Only an
  /// answered day can be called empty; any other day with no rows is one the
  /// phone does not know about.
  late final NutritionDayRange _days;

  /// Food pushes under way, so a change just made is not shown as unsent.
  int _pushing = 0;

  /// The latest food push. The store ignores one asked for while another runs,
  /// which would leave a food tapped, or undone, meanwhile unsent.
  Future<int> _lastPush = Future.value(0);

  /// Whether the summary shows the macros, remembered per account.
  bool _macrosOpen = false;

  /// Only the newest refresh may write what the page shows, or a slow answer
  /// repaints the day with one the runner has left.
  int _refreshGen = 0;

  late WaterDays _water;
  double? _weightKg;

  /// Owned offline-first cache for saved meal templates (mirrors how
  /// `gym_detail_screen` owns a `LocalRoutineStore`). Hydrated best-effort
  /// from `api` on mount; create/delete/log all route through it.
  final LocalMealTemplateStore _templateStore = LocalMealTemplateStore();

  /// Owned offline-first cache for saved recipes (sibling of `_templateStore`).
  /// Where a template logs each item, a recipe logs ONE summed entry.
  final LocalRecipeStore _recipeStore = LocalRecipeStore();

  // Whether the deploy has the plate-photo logger live (decisions § 1972).
  // Unknown reads as off, so the action only appears once the capability
  // manifest says so.
  bool _platePhotoAvailable = false;

  /// The viewed day's run + gym active minutes — feeds the hydration goal's
  /// sweat-replacement add (runs/gym without a duration contribute nothing).
  int get _exerciseMinutes =>
      _dayExercise?.day == _viewDate ? _dayExercise!.exercise?.minutes ?? 0 : 0;

  /// Whether a goal on the page was worked out without the viewed day's
  /// workouts because they could not be read.
  bool get _workoutsMissing =>
      (_dayExercise?.day == _viewDate && _dayExercise!.exercise == null) ||
      (_targetsKnown && !_dayTargets!.workoutsRead);

  @override
  void initState() {
    super.initState();
    _accountId = widget.api?.userId;
    WidgetsBinding.instance.addObserver(this);
    _armMidnightRoll();
    widget.store.addListener(_onStoreChange);
    widget.settingsSync?.addListener(_onSettingsChange);
    _templateStore.addListener(_onStoreChange);
    _recipeStore.addListener(_onStoreChange);
    changeRequestsAnswered.addListener(_rereadSaved);
    _water = WaterDays.of(widget.api)..addListener(_onWaterChange);
    _days = NutritionDayRange(
      api: () => widget.api,
      store: widget.store,
      readActivities: (api, {required from, required to}) =>
          api.fetchActivitiesBetween(from: from, to: to),
    )..addListener(_onDaysChange);
    _workoutDays = AccountWorkoutDays(runs: _runStore, gym: _gymStore);
    _runStore?.addListener(_onWorkoutsChange);
    _gymStore?.addListener(_onWorkoutsChange);
    unawaited(recentlyDeletedSwitch.ask(widget.api));
    _loadWater();
    _initOwnedStores();
    _refresh();
    _loadMacrosOpen();
    _loadPlatePhotoAvailability();
  }

  Future<void> _loadMacrosOpen() async {
    final account = widget.api?.userId;
    final stored = await readDisclosureState(
        _kDisclosureScope, account, const {_kMacrosKey: false});
    if (!mounted || widget.api?.userId != account) return;
    setState(() => _macrosOpen = stored[_kMacrosKey]!);
  }

  void _setMacrosOpen(bool open) {
    setState(() => _macrosOpen = open);
    unawaited(writeDisclosureState(
        _kDisclosureScope, widget.api?.userId, {_kMacrosKey: open}));
  }

  Future<void> _loadPlatePhotoAvailability() async {
    try {
      final available =
          await (widget.loadPlatePhotoAvailable ?? fetchPlatePhotoAvailable)();
      if (mounted) setState(() => _platePhotoAvailable = available);
    } catch (e) {
      debugPrint('nutrition_screen: capability fetch failed: $e');
    }
  }

  /// A food log is health data, kept only with health-data consent
  /// (decisions § 2514): every way of logging asks here first.
  Future<bool> _foodConsent() => ensureFoodLogConsent(context,
      api: widget.api,
      settingsSync: widget.settingsSync,
      preferences: activePreferences);

  Future<void> _logFromPhoto() async {
    final consented = await ensureMealPhotoConsent(context,
        api: widget.api,
        settingsSync: widget.settingsSync,
        preferences: activePreferences);
    if (!consented || !mounted) return;
    final saved = await showPlatePhotoScreen(
      context: context,
      store: widget.store,
      diaryDate: _viewDate,
      onGiveHealthConsent: () => openHealthConsent(context,
          api: widget.api,
          settingsSync: widget.settingsSync,
          preferences: activePreferences),
    );
    if (saved == true) await _maybeSync();
  }

  /// `init()`, never a bare `loadAll()`: `loadAll` alone leaves `dir` null, and
  /// every subsequent write then refuses (see `OfflineSyncStore`), so a saved
  /// meal or recipe would live in memory for the session and never reach disk
  /// or the server. Failures are per-store so a broken meal-template directory
  /// can't cost the user their recipes.
  Future<void> _initOwnedStores() async {
    try {
      await _templateStore.init();
    } catch (e) {
      debugPrint('nutrition_screen: meal template store init failed: $e');
    }
    try {
      await _recipeStore.init();
    } catch (e) {
      debugPrint('nutrition_screen: recipe store init failed: $e');
    }
    if (mounted) setState(() {});
  }

  /// A sync writes many times in a row, so the account is asked once they
  /// stop. A failed read leaves its days to go with the next change.
  void _onWorkoutsChange() {
    final changed = _workoutDays.takeChanged();
    if (changed.isEmpty) return;
    _changedWorkoutDays.addAll(changed);
    _workoutsQuiet?.cancel();
    _workoutsQuiet = Timer(_kWorkoutsQuiet, _followWorkouts);
  }

  Future<void> _followWorkouts() async {
    final account = widget.api?.userId;
    if (account == null) return;
    final days = {..._changedWorkoutDays};
    _changedWorkoutDays.clear();
    final read = await _days.rereadExercise(days);
    if (!mounted || widget.api?.userId != account) return;
    if (!read) {
      _changedWorkoutDays.addAll(days);
      return;
    }
    final day = _viewDate;
    if (!days.contains(day)) return;
    final exercise = _days.exerciseOf(day, weightKg: _weightKg);
    if (exercise == null) return;
    _workoutReads++;
    setState(() {
      _dayExercise = (day: day, exercise: exercise);
      if (_targetsFor case final targetsFor? when _targetsKnown) {
        _dayTargets = (
          day: day,
          targets: targetsFor(exercise.kcal.toDouble()),
          workoutsRead: true,
        );
      }
    });
  }

  @override
  void dispose() {
    _midnightRoll?.cancel();
    _workoutsQuiet?.cancel();
    _runStore?.removeListener(_onWorkoutsChange);
    _gymStore?.removeListener(_onWorkoutsChange);
    WidgetsBinding.instance.removeObserver(this);
    _water.removeListener(_onWaterChange);
    _days
      ..removeListener(_onDaysChange)
      ..dispose();
    widget.store.removeListener(_onStoreChange);
    widget.settingsSync?.removeListener(_onSettingsChange);
    _templateStore.dispose();
    _recipeStore.dispose();
    changeRequestsAnswered.removeListener(_rereadSaved);
    super.dispose();
  }

  @override
  void didUpdateWidget(NutritionScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.settingsSync, widget.settingsSync)) {
      oldWidget.settingsSync?.removeListener(_onSettingsChange);
      widget.settingsSync?.addListener(_onSettingsChange);
    }
    if (identical(oldWidget.api, widget.api)) return;
    _water.removeListener(_onWaterChange);
    _water = WaterDays.of(widget.api)..addListener(_onWaterChange);
    _accountId = widget.api?.userId;
    _reloadForAccount();
  }

  @override
  ApiClient? get authApi => widget.api;

  /// The account the saved meals and recipes on screen belong to.
  String? _accountId;

  /// The client is one object for every account, and this tab outlives a
  /// sign-out, so what one account answered must not stand for the next.
  @override
  void onAuthUserChanged(String? userId) {
    final departing = _accountId;
    _accountId = userId;
    // Sign-out wipes their files through other instances; these hold copies in
    // memory. Rows made signed out are kept for the account that signs in.
    if (departing != null) {
      for (final store in <OfflineSyncStore>[_templateStore, _recipeStore]) {
        unawaited(store.clear().catchError((Object e) {
          debugPrint('nutrition_screen: ${store.debugLabel} clear failed: $e');
        }));
      }
    }
    _reloadForAccount();
  }

  void _reloadForAccount() {
    setState(() {
      _dayTargets = null;
      _dayExercise = null;
      _targetsFor = null;
      _weightKg = null;
      _macrosOpen = false;
      _pinnedDate = null;
    });
    _workoutsQuiet?.cancel();
    _changedWorkoutDays.clear();
    _workoutDays = AccountWorkoutDays(runs: _runStore, gym: _gymStore);
    unawaited(_days.reset());
    _loadWater();
    _refresh();
    _loadMacrosOpen();
  }

  void _onStoreChange() {
    _entriesCache = null;
    if (mounted) setState(() {});
  }

  void _onDaysChange() {
    if (!mounted) return;
    setState(() {});
    _announceFailedDay();
  }

  /// The day a read is under way for, and the one whose failure has been said.
  String? _loadingDate;
  String? _failureSaid;

  /// Only a read that ends in failure is news: a day can pass through "failed"
  /// on its way to being asked for, and the picker asks again as weeks slide.
  void _announceFailedDay() {
    final day = _viewDate;
    final read = _dayRead;
    if (read == _DayRead.loading) {
      _loadingDate = day;
      return;
    }
    final ended = _loadingDate == day;
    _loadingDate = null;
    if (!ended || read != _DayRead.failed || _failureSaid == day) return;
    _failureSaid = day;
    if (!isOnScreen(context)) return;
    announceForAccessibility(
        context, AppLocalizations.of(context).nutritionDayLoadFailed);
  }

  /// The bag holds the day the picker's week starts on, and can load after
  /// this page has.
  void _onSettingsChange() {
    if (mounted) setState(() {});
  }

  void _onWaterChange() {
    if (!mounted) return;
    setState(() {});
    if (_water.takeRefused()) {
      showTopBanner(
          context, AppLocalizations.of(context).nutritionWaterSaveFailed);
    }
  }

  Future<void> _loadWater() => _water.load(_viewDate);

  Future<void> _changeWater(int deltaMl) async {
    try {
      await _water.change(_viewDate, deltaMl);
    } catch (e) {
      debugPrint('nutrition_screen: water save failed: ${safeErrorLabel(e)}');
      if (!mounted) return;
      showTopBanner(
          context, AppLocalizations.of(context).nutritionWaterSaveFailed);
    }
  }

  /// The day the user explicitly stepped to, or null while the diary is
  /// following today. Held as an ABSENCE rather than as a stored "today":
  /// this is a keep-alive tab that is never torn down, so a stored value kept
  /// the day of first mount for the life of the process and filed the next
  /// morning's breakfast into yesterday (issue #921). Web has the property for
  /// free by re-deriving from `?date=` on every render.
  String? _pinnedDate;

  /// The `YYYY-MM-DD` calendar day the diary is showing. A local-calendar
  /// identity, never an instant: it is only ever assigned from the `diary_day`
  /// helpers, which step through `DateTime(y, m, d + n)` so a 23- or 25-hour
  /// DST day cannot repeat or skip one.
  String get _viewDate =>
      resolveDiaryDate(_pinnedDate, DateTime.now(), _latestDate);

  /// The store is newest first, so only the rows past today are read.
  String get _latestDate {
    final now = DateTime.now();
    final today = isoDateOf(now);
    return latestDiaryDate(
      widget.store.rows
          .map((r) => r['started_at'] as String?)
          .takeWhile((at) {
        final t = at == null ? null : DateTime.tryParse(at);
        return t != null && isoDateOf(t).compareTo(today) > 0;
      }),
      now,
    );
  }

  /// The day the resident cache (`_targets`, `_exerciseMinutes`, the store
  /// window) was last filled for. Resuming after it has rolled re-fetches.
  String _loadedDay = isoDateOf(DateTime.now());

  /// Fires at the next local midnight, when the day the diary calls "Today"
  /// stops being today. A device asleep across midnight may not run it on
  /// time, so [didChangeAppLifecycleState] re-checks on resume and both paths
  /// re-arm through here.
  Timer? _midnightRoll;

  void _armMidnightRoll() {
    _midnightRoll?.cancel();
    _midnightRoll = Timer(
      Duration(milliseconds: msUntilNextLocalMidnight(DateTime.now())),
      _rollDay,
    );
  }

  /// The timer fires AT the boundary, so the day has rolled by construction —
  /// no comparison to make. A pinned past day keeps its data and only its
  /// label moves ("Yesterday" becomes a date), so it re-renders without
  /// re-fetching.
  void _rollDay() {
    if (!mounted) return;
    _armMidnightRoll();
    setState(() {});
    if (_pinnedDate != null) {
      unawaited(_days.refresh());
      return;
    }
    _loadWater();
    _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // A sleeping device is not obliged to have run the timer on time, so
    // resume re-arms it and catches up on whatever it missed.
    _armMidnightRoll();
    // Read again even on the same day: a connected app or another device may
    // have added some since.
    _loadWater();
    if (_viewDate != _loadedDay) _refresh();
  }

  DiaryWindow get _dayWindow {
    final w = diaryWindow(_viewDate);
    if (w != null) return w;
    final n = DateTime.now();
    return DiaryWindow(
        DateTime(n.year, n.month, n.day), DateTime(n.year, n.month, n.day + 1));
  }

  void _goToDay(String iso) {
    if (iso == _viewDate) return;
    setState(() =>
        _pinnedDate = isDiaryToday(iso, DateTime.now()) ? null : iso);
    _loadWater();
    _refresh(again: false);
  }

  /// [again] false reads only the food the phone lacks for the viewed day.
  Future<void> _refresh({bool again = true}) async {
    final api = widget.api;
    final gen = ++_refreshGen;
    _failureSaid = null;
    final account = api?.userId;
    bool leftAccount() => api?.userId != account;
    bool superseded() => gen != _refreshGen || leftAccount();
    if (api == null || api.userId == null) {
      unawaited(_days.view((from: _viewDate, to: _viewDate)));
      if (mounted) setState(() => _isOnline = false);
      return;
    }
    final day = _viewDate;
    try {
      // Seven sequential round trips against a deadline. Without one a stalled
      // socket left the spinner up for the OS connect timeout (minutes on a
      // flaky cell link) and the screen claiming to be online the whole time.
      await Future<void>.sync(() async {
        // The 7 days ending on the viewed day feed both its meals and the
        // trend.
        final week = trailingDates(day, 7);
        final reading =
            _days.view((from: week.first, to: week.last), again: again);
        unawaited(_days.loadUsualFoodDays(endingOn: day));
        final read = await reading;
        if (superseded()) return;
        if (!read) throw StateError('food log read failed');
        if (widget.store.hasPending) await _pushFood(api);
        if (superseded()) return;
        final weightKg = await api.fetchLatestBodyWeightKg();
        if (superseded()) return;
        _weightKg = weightKg;
        final reads = _workoutReads;
        final answer = await readDayExercise(
            api, diaryWindow(day) ?? _dayWindow, weightKg);
        if (superseded()) return;
        // Asked before a workout changed, answered after that was followed.
        final exercise = reads != _workoutReads && _dayExercise?.day == day
            ? _dayExercise!.exercise
            : answer;
        _dayExercise = (day: day, exercise: exercise);
        try {
          final targetsFor =
              await readTargetsByExercise(api, widget.settingsSync?.service);
          if (superseded()) return;
          final done = _dayExercise?.exercise;
          final targets = targetsFor((done?.kcal ?? 0).toDouble());
          _targetsFor = targetsFor;
          _dayTargets = (
            day: day,
            targets: targets,
            workoutsRead: done != null,
          );
          _days.setTargets(targets, weightKg: weightKg);
        } catch (e) {
          debugPrint('nutrition_screen: targets read failed: $e');
        }
        // The rings are what the page opens on, so the saved meals wait.
        if (mounted) setState(() {});
        await readSavedMeals(api, _templateStore, leftAccount);
        await readSavedRecipes(api, _recipeStore, leftAccount);
      }).timeout(_kRefreshTimeout);
      if (superseded()) return;
      _loadedDay = day;
      _isOnline = true;
    } catch (e) {
      debugPrint('nutrition_screen: refresh failed, using cache: $e');
      if (superseded()) return;
      _isOnline = false;
    } finally {
      if (mounted) setState(() {});
    }
  }

  /// The always-available route to the number the rings are measured against.
  /// Deliberately ungated: a runner with no targets yet is precisely the one
  /// who needs the derivation and the two levers (decisions § 695).
  Future<void> _openTargets() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.nutritionTargets.settings,
        builder: (_) => NutritionTargetsScreen(
          api: widget.api,
          settingsSync: widget.settingsSync,
        ),
      ),
    );
    await _refresh();
  }

  Future<void> _openBodyMetrics() async {
    final prefs = activePreferences;
    if (prefs == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.bodyMetrics.settings,
        builder: (_) => SettingsBodyMetricsScreen(
          api: widget.api,
          settingsSync: widget.settingsSync,
          preferences: prefs,
        ),
      ),
    );
    await _refresh();
  }

  /// Sends what the food store holds, after any push already under way. Waits
  /// no longer than [_kPushQuiet]: a stuck push must not hold up the page.
  Future<void> _pushFood(ApiClient api) async {
    final store = widget.store;
    final push = _lastPush = _lastPush
        .catchError((Object _) => 0)
        .then((_) => store.syncWithServer(api));
    try {
      await push.timeout(_kPushQuiet);
    } on TimeoutException {
      debugPrint('nutrition_screen: food sync still running');
    }
  }

  Future<void> _maybeSync() async {
    final api = widget.api;
    if (api == null || !_isOnline) return;
    _pushing++;
    try {
      await _pushFood(api);
    } finally {
      _pushing--;
      if (mounted) setState(() {});
    }
  }

  /// An answer in Waiting for you has written the changed meal or recipe to the
  /// files these stores read.
  Future<void> _rereadSaved() async {
    try {
      await rereadStore(_templateStore);
      await rereadStore(_recipeStore);
    } catch (e) {
      debugPrint('nutrition_screen: saved meals not read again: $e');
    }
    if (mounted) setState(() {});
  }

  /// Whether the account signed in now is still the one here at this call.
  /// The store's mark catches a sign-out and back in between.
  bool Function() _accountCheck() {
    final api = widget.api;
    final store = widget.store;
    final account = api?.userId;
    final mark = store.accountMark();
    return () => api?.userId == account && mark.stands;
  }

  Future<void> _logFood() => _openLogSheet(null);

  Future<void> _openLogSheet(String? slot) async {
    final day = _viewDate;
    final mark = widget.store.accountMark();
    final sameAccount = _accountCheck();
    if (!await _foodConsent() || !mounted || !sameAccount()) return;
    final l10n = AppLocalizations.of(context);
    final deleted = <DeletedSavedFood>[];
    final options = LiveSavedFoods(
      () => savedFoodOptions(
        foods: widget.store,
        templates: _templateStore,
        recipes: _recipeStore,
        mark: mark,
        l10n: l10n,
        api: widget.api,
        deleted: deleted,
      ),
      [_templateStore, _recipeStore],
    );
    final bool? saved;
    try {
      saved = await showNutritionLogSheet(
        context: context,
        store: widget.store,
        diaryDate: day,
        initialSlot: slot,
        recentFor: (slot) => recentFoods(_entries, slot: slot),
        savedSource: options,
      );
    } finally {
      options.dispose();
    }
    if (saved == true) await _maybeSync();
    // A saved food can be deleted there without anything being logged.
    if (_templateStore.hasPending) await _maybeSyncTemplates();
    if (_recipeStore.hasPending) await _maybeSyncRecipes();
    if (mounted && sameAccount()) saySavedFoodsDeleted(context, deleted);
  }

  /// One tap logs [food] again at [slot] on the viewed day. The undo offer
  /// removes only that entry, and only for the account that logged it.
  Future<void> _addUsual(FoodEntry food, String slot) async {
    final day = _viewDate;
    final mark = widget.store.accountMark();
    final sameAccount = _accountCheck();
    if (!await _foodConsent() || !mounted || !sameAccount()) return;
    final l10n = AppLocalizations.of(context);
    final store = widget.store;
    final api = widget.api;
    final String id;
    _pushing++;
    try {
      final added = await store.logAgain(
        food,
        mark: mark,
        startedAt: entryTimestampFor(day, DateTime.now()),
        mealSlot: slot,
      );
      id = added.id;
      unawaited(_maybeSync());
    } catch (e) {
      debugPrint('nutrition_screen: usual food failed: ${safeErrorLabel(e)}');
      if (mounted) showTopBanner(context, l10n.nutritionSaveFailed);
      return;
    } finally {
      _pushing--;
    }
    if (!mounted || !sameAccount()) return;
    deferDestructive(
      context,
      DeferredDestruction(
        message: l10n.nutritionFoodAdded(food.itemName),
        undoneMessage: l10n.nutritionEntryRemoved(food.itemName),
        // Already logged and sent: letting the offer lapse changes nothing.
        commit: () async {},
        restore: () {
          if (!sameAccount()) return;
          unawaited(store.deleteLocal(id).then((_) async {
            if (mounted) return _maybeSync();
            // The offer outlives the page.
            if (api != null) await store.syncWithServer(api);
          }).catchError((Object e) => debugPrint(
              'nutrition_screen: undo failed: ${safeErrorLabel(e)}')));
        },
      ),
    );
  }

  Future<void> _editEntry(FoodEntry entry) async {
    final result = await showNutritionEditSheet(context,
        store: widget.store, entry: entry);
    if (!mounted) return;
    switch (result) {
      case NutritionEditResult.saved:
        await _maybeSync();
      case NutritionEditResult.deleteRequested:
        _delete(entry);
      case null:
        break;
    }
  }

  Future<void> _saveMeal(List<FoodEntry> entries) async {
    if (!await saveEntriesAsMeal(context,
            templates: _templateStore, entries: entries) ||
        !mounted) {
      return;
    }
    showTopBanner(context, AppLocalizations.of(context).nutritionTemplateSaved);
    await _maybeSyncTemplates();
  }

  Future<void> _saveRecipe(List<FoodEntry> entries) async {
    if (!await saveEntriesAsRecipe(context,
            recipes: _recipeStore, entries: entries) ||
        !mounted) {
      return;
    }
    showTopBanner(context, AppLocalizations.of(context).nutritionRecipeSaved);
    await _maybeSyncRecipes();
  }

  Future<void> _maybeSyncTemplates() async {
    final api = widget.api;
    if (api == null || !_isOnline) return;
    await _templateStore.syncWithServer(api);
    if (mounted && _templateStore.hasPending) setState(() {});
  }

  Future<void> _maybeSyncRecipes() async {
    final api = widget.api;
    if (api == null || !_isOnline) return;
    await _recipeStore.syncWithServer(api);
    if (mounted && _recipeStore.hasPending) setState(() {});
  }

  /// The app's most frequently deleted row, and one re-typed in seconds — so
  /// it drops its confirm for undo (decisions § 514).
  ///
  /// The list here is derived from [LocalFoodStore], not held in state, so the
  /// optimistic removal is a hidden-id set rather than a list snapshot: the
  /// stored row is not touched at all while the offer stands, which is a
  /// stronger form of the same contract — the entry comes back bit for bit,
  /// including its pending sync state.
  void _delete(FoodEntry e) {
    final l10n = AppLocalizations.of(context);
    final store = widget.store;
    setState(() {
      _entriesCache = null;
      _deferredDeleteIds = {..._deferredDeleteIds, e.id};
    });
    var forGood = false;
    final canKeep = recentlyDeletedSwitch.onFor(widget.api?.userId) == true &&
        store.isOnServer(e.id);
    deferDestructive(
      context,
      DeferredDestruction(
        message: l10n.nutritionEntryRemoved(e.itemName),
        commit: () async {
          await store.deleteLocal(
            e.id,
            // Delete for good beside it says that this one is not.
            promise: forGood
                ? DeletePromise.forGood
                : canKeep
                    ? DeletePromise.restorable
                    : DeletePromise.none,
          );
          // The store hides it now, and shows it again if it is put back.
          _showDeferred(e.id);
          await _maybeSync();
          _sayDeleted(e.id, e.itemName, forGood: forGood);
        },
        restore: () {
          if (!mounted) return;
          _showDeferred(e.id);
        },
        onCommitError: (err) {
          debugPrint('nutrition delete failed: $err');
          if (!mounted) return;
          showTopBanner(
              context, l10n.nutritionDeleteFailed(friendlyError(l10n, err)));
        },
      ),
      alternative: canKeep
          ? UndoAlternative(
              label: l10n.recentlyDeletedForGood,
              confirm: (context) => confirmDeleteForGood(context, e.itemName),
              choose: () => forGood = true,
            )
          : null,
    );
  }

  void _showDeferred(String id) {
    if (!mounted) return;
    setState(() {
      _entriesCache = null;
      _deferredDeleteIds = _deferredDeleteIds.difference({id});
    });
  }

  /// Says where a food entry went once its delete has been sent. Nothing is
  /// said of one still waiting to be.
  void _sayDeleted(String id, String name, {required bool forGood}) {
    // Another delete's undo offer sits where the banner would.
    if (!mounted || undoQueue.hasPending()) return;
    final store = widget.store;
    final l10n = AppLocalizations.of(context);
    if (store.wentToTrash(id)) {
      showTopBanner(context, l10n.recentlyDeletedMoved(name),
          duration: kTopBannerMaxDuration);
    } else if (forGood && !store.rowsById.containsKey(id)) {
      showTopBanner(context, l10n.recentlyDeletedDeletedForGood(name));
    }
  }

  /// Entries whose delete is deferred behind an open undo offer. They are
  /// hidden from every read of the list while the offer stands; the stored row
  /// itself is untouched until the window closes.
  Set<String> _deferredDeleteIds = {};

  /// Every entry the phone holds, parsed once per change of the store.
  List<FoodEntry>? _entriesCache;

  List<FoodEntry> get _entries => _entriesCache ??= [
        for (final r in widget.store.rows)
          if (!_deferredDeleteIds.contains(r['id'])) FoodEntry.fromRow(r),
      ];

  List<FoodEntry> get _dayEntries => [
        for (final r
            in widget.store.entriesForRange(_dayWindow.start, _dayWindow.end))
          if (!_deferredDeleteIds.contains(r['id'])) FoodEntry.fromRow(r),
      ];

  /// What the page may say about the viewed day's food. Signed out there
  /// is nothing to ask, so what the phone holds is the whole answer.
  _DayRead get _dayRead {
    if (_days.knownDays.contains(_viewDate) || widget.api?.userId == null) {
      return _DayRead.answered;
    }
    return _days.isLoading(_viewDate) ? _DayRead.loading : _DayRead.failed;
  }

  /// Whether the totals add up only what the phone holds of a day the account
  /// has not answered for: a floor, which nothing may subtract from a goal.
  bool get _totalsPartial => _dayRead != _DayRead.answered;

  bool get _anyPending =>
      widget.store.hasPending ||
      _templateStore.hasPending ||
      _recipeStore.hasPending;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final today = _dayEntries;
    return HubTabBody(
      title: l10n.fitnessTabNutrition,
      // None of these is gated on `_refreshing`: every one of them writes
      // through the offline-first store, which needs no server and no arrival
      // refresh, and Log food is the only way into the composer. Disabling
      // them for the refresh made the surface's whole point unavailable for
      // its slowest seven seconds (issue #921).
      menu: [
        HubMenuItem(
          itemKey: const Key('nutritionMenuLogFood'),
          label: l10n.nutritionLogFood,
          description: l10n.nutritionLogFoodDescription,
          icon: Icons.add,
          onSelected: _logFood,
        ),
        if (_platePhotoAvailable)
          HubMenuItem(
            label: l10n.nutritionLogFromPhoto,
            description: l10n.nutritionLogFromPhotoDescription,
            icon: Icons.photo_camera,
            onSelected: _logFromPhoto,
          ),
      ],
      banner: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!_isOnline && !_anyPending)
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppInsets.gutter, vertical: AppSpace.sm),
              color: theme.colorScheme.surfaceContainerHigh,
              child: Row(
                children: [
                  const Icon(Icons.cloud_off, size: 16),
                  const SizedBox(width: AppSpace.sm),
                  Expanded(
                    child: Text(
                      l10n.nutritionOfflineCached,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          PendingSyncBanner(
            api: widget.api,
            isOnline: _isOnline,
            // A push under way is not a failed one, and the banner coming and
            // going would move the meal buttons under the finger.
            stores: [
              if (_pushing == 0) widget.store,
              _templateStore,
              _recipeStore,
            ],
          ),
        ],
      ),
      onRefresh: () => Future.wait([_loadWater(), _refresh()]),
      body: contentColumn(
        context,
        ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(AppInsets.gutter, AppInsets.pageTop,
              AppInsets.gutter, listEndClearance(context)),
          children: _content(theme, l10n, today),
        ),
      ),
    );
  }

  bool get _viewingToday => isDiaryToday(_viewDate, DateTime.now());

  List<Widget> _content(
      ThemeData theme, AppLocalizations l10n, List<FoodEntry> today) {
    final day = _viewDate;
    final dayRead = _dayRead;
    final signedOut = widget.api?.userId == null;
    final byDay = <String, List<FoodEntry>>{};
    for (final e in _entries) {
      final at = e.startedAt;
      if (at != null) (byDay[isoDateOf(at)] ??= []).add(e);
    }
    final totals = today.isEmpty && _totalsPartial ? null : sumMacros(today);
    // A floor may show a goal passed, never what is left of it.
    final goal = _targets;
    final showGoal = goal != null &&
        (!_totalsPartial ||
            (totals != null && totals.calories > goal.calories));
    // The buttons keep their order while the day's own food changes.
    final dayStart = _dayWindow.start;
    final earlier = [
      for (final e in _entries)
        if (e.startedAt?.isBefore(dayStart) ?? false) e,
    ];
    final trends = NutritionTrendsSection(
      selected: day,
      isToday: _viewingToday,
      entriesByDay: byDay,
      knownDays: signedOut ? trailingDates(day, 7).toSet() : _days.knownDays,
      goals: _days.goals,
      targets: goal,
      exerciseMinutes: _exerciseMinutes,
    );
    return [
      NutritionDayPicker(
        selected: day,
        now: DateTime.now(),
        latest: _latestDate,
        weekStartDay: activeWeekStartDay(),
        caloriesByDay: caloriesByDay(_entries),
        goals: _days.goals,
        knownDays: _days.knownDays,
        onSelect: _goToDay,
        onRangeShown: _days.show,
      ),
      if (!_viewingToday)
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.smPlus, AppSpace.xs, AppSpace.smPlus, 0),
          child: Text(
            l10n.nutritionDayBackfillHint,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      const SizedBox(height: AppInsets.itemGap),
      NutritionSummaryCard(
        consumed: totals,
        unknownMessage: dayRead == _DayRead.loading
            ? l10n.commonLoading
            : l10n.nutritionDayLoadFailed,
        targets: showGoal ? goal : null,
        targetsKnown: !_totalsPartial && (_targetsKnown || signedOut),
        isToday: _viewingToday,
        expanded: _macrosOpen,
        onExpandedChanged: _setMacrosOpen,
        onOpenTargets: _openTargets,
        onAddBodyMetrics: activePreferences == null ? null : _openBodyMetrics,
      ),
      if (totals != null && _totalsPartial)
        Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.smPlus, vertical: AppSpace.xs),
          child: Text(
            l10n.nutritionTotalsPartial,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      if (dayRead == _DayRead.failed)
        totals == null
            ? Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: _refresh,
                  icon: const Icon(Icons.refresh, size: AppIconSize.standard),
                  label: Text(l10n.errorStateRetry),
                ),
              )
            : AppErrorState.inline(
                message: l10n.nutritionDayLoadFailed, onRetry: _refresh),
      if (_workoutsMissing)
        AppErrorState.inline(
            message: l10n.nutritionWorkoutsLoadFailed, onRetry: _refresh),
      const SizedBox(height: AppInsets.itemGap),
      for (final slot in mealSlots)
        () {
          final foods = [
            for (final e in today)
              if ((e.mealSlot ?? 'snack') == slot) e,
          ];
          return NutritionMealCard(
            key: ValueKey('nutrition-$day-$slot'),
            slot: slot,
            entries: foods,
            usual: usualFoods(earlier, slot, dayStart,
                limit: NutritionMealCard.maxUsual),
            notLoadedMessage: switch (dayRead) {
              _DayRead.loading => l10n.commonLoading,
              _DayRead.failed => l10n.nutritionMealNotLoaded,
              _DayRead.answered => null,
            },
            onAdd: () => _openLogSheet(slot),
            onAddUsual: (food) => _addUsual(food, slot),
            onOpenEntry: _editEntry,
            onSeeDetail: () => _openMealDetail(slot),
            onSaveAsMeal: () => _saveMeal(foods),
            onSaveAsRecipe: () => _saveRecipe(foods),
          );
        }(),
      NutritionWaterCard(
        day: day,
        consumedMl: _water.mlOf(day),
        targetMl: hydrationTargetMl(_weightKg, _exerciseMinutes),
        loadFailed: _water.failedOf(day),
        savedOnPhone: _water.waitingOf(day),
        onAdd: () => _changeWater(_waterUnitMl),
        onRemove: () => _changeWater(-_waterUnitMl),
        onRetry: _loadWater,
      ),
      const SizedBox(height: AppInsets.itemGap),
      trends,
    ];
  }

  void _openMealDetail(String slot) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.nutritionMeal.settings,
        builder: (_) => NutritionMealDetailScreen(
          store: widget.store,
          day: _dayWindow.start,
          slot: slot,
        ),
      ),
    );
  }

}

enum _DayRead { loading, failed, answered }
