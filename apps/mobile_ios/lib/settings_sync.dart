import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'apple_watch_prefs_bridge.dart';
import 'backend_timeout.dart';
import 'device_timezone.dart';
import 'goals.dart';
import 'preferences.dart';
import 'run_goals.dart';
import 'time_zone_pref.dart';
import 'undo_queue.dart';

/// Bridge between local [Preferences] (SharedPreferences) and the
/// cross-device [SettingsService] (Supabase jsonb bags).
///
/// Local storage stays source-of-truth at runtime so the app works
/// offline. On sign-in we pull the cloud universal bag and overlay any
/// keys onto local state; on user-initiated changes we push back to the
/// cloud. The cloud is never the live read path for UI.
///
/// Known keys are registered in [docs/backend/settings.md](../../docs/backend/settings.md).
class SettingsSyncService extends ChangeNotifier {
  SettingsSyncService({
    required this.preferences,
    this.cache,
    this.profileUnitReader,
    @visibleForTesting Future<SettingsService> Function()? serviceLoader,
    @visibleForTesting Future<String?> Function()? timeZoneReader,
  })  : _serviceLoader = serviceLoader,
        _timeZoneReader = timeZoneReader ?? deviceIanaTimeZoneOrNull;

  final Preferences preferences;

  /// Optional on-disk cache so the bag-backed prefs survive a cold start
  /// while offline, render immediately on resume before the server fetch,
  /// and accept writes that queue + drain on next sign-in.
  final SettingsCache? cache;

  /// Reads `user_profiles.preferred_unit`, which says the unit when neither
  /// bag does (decisions § 3435).
  final Future<String?> Function()? profileUnitReader;

  final Future<SettingsService> Function()? _serviceLoader;
  final Future<String?> Function() _timeZoneReader;

  SettingsService? _settings;

  bool _synced = false;

  SettingsService? get service => _settings;

  /// True when the screen can read AND write bag-backed prefs. With a
  /// cache wired this stays true even when the server fetch fails — the
  /// user keeps editing offline and writes drain on reconnect. Without
  /// a cache (or on a brand-new device while offline) it falls back to
  /// the pre-cache semantics: only true after a successful server load.
  bool get synced => _synced;

  /// Called when the user signs out. Drops the cached [SettingsService]
  /// instance (which holds the previously-signed-in user's universal +
  /// device bags) so a subsequent sign-in by a DIFFERENT user on the
  /// same device doesn't read the previous user's settings during the
  /// brief window before [onSignedIn] re-fetches. Without this, a
  /// shared device shows User A's last-loaded preferred-unit / split
  /// interval / privacy zones to User B until B's sign-in completes
  /// the round-trip. Cosmetic on its own, but the privacy-zones path
  /// specifically matters because [LiveBroadcaster.privacyZonesProvider]
  /// reads the cached bag on every push — leaking the previous user's
  /// zones to a new user's broadcast would be a real privacy regression.
  /// Idempotent — safe to call multiple times.
  ///
  /// Also (issue #231) resets the [Preferences] bag mirrors to defaults —
  /// [_applyUniversal] only overwrites keys PRESENT in the next account's
  /// bag, so any absent key (privacy default, body weight, goals, fueling
  /// rates, units) would otherwise carry the prior account's value
  /// indefinitely — and drops the prior user's on-disk cached bags
  /// (privacy zones included) when [priorUserId] is known.
  Future<void> onSignedOut({String? priorUserId}) async {
    _settings = null;
    _applied = null;
    _synced = false;
    SettingsService.queuedChangeNotKept.value = false;
    await preferences.resetAccountScopedPrefs();
    if (priorUserId != null && priorUserId.isNotEmpty) {
      try {
        await cache?.dropUser(priorUserId);
      } catch (e) {
        debugPrint('Settings cache dropUser failed: $e');
      }
    }
    notifyListeners();
  }

  /// Called after a successful sign-in. Fetches both bags, overlays the
  /// universal bag onto local [Preferences], and returns. Silent if the
  /// user isn't authenticated.
  Future<void> onSignedIn() async {
    try {
      final loaded = await _loadService();
      _settings = loaded;
      _synced = true;
      await _overlay(loaded);
    } catch (e) {
      debugPrint('[SettingsSyncService] settings load failed: $e');
      _settings = null;
      _synced = false;
    }
    notifyListeners();
  }

  /// Re-read both bags from the server and overlay what changed on another
  /// device, on web or through a connector since they were last read. True
  /// when the server answered. Loads the service when sign-in never did.
  ///
  /// [mayApply] is asked once the answer is in: false (a run has started since
  /// the read began) leaves the phone's settings as they were and answers
  /// false, so the refresh is made again once the run is over.
  Future<bool> refresh({bool Function()? mayApply}) async {
    final held = _settings;
    if (held == null) {
      await onSignedIn();
      return _settings?.isServerHydrated ?? false;
    }
    final before = _applied ?? held.universal;
    await held.load();
    // Signed out, or another account signed in, while the read was out.
    if (!identical(held, _settings)) return false;
    if (!held.isServerHydrated) return false;
    if (mayApply != null && !mayApply()) return false;
    _clearRemoved(before, held.universal);
    await _overlay(held, mayApply: mayApply);
    notifyListeners();
    return true;
  }

  /// The universal bag the phone's settings last reflected. What a removal is
  /// judged against, and what the weekly figure last read was: [SettingsService]
  /// replaces its own copy on every read, applied or not, so a read a run held
  /// back would otherwise hide what changed elsewhere from the next one.
  Map<String, dynamic>? _applied;

  Future<void> _overlay(SettingsService loaded,
      {bool Function()? mayApply}) async {
    _applyUniversal(_withDeviceOverrides(loaded));
    _applyDevice(loaded.device);
    _mirrorAppleWatchHrZones(loaded);
    try {
      await _applyGoals(loaded);
    } catch (e) {
      debugPrint('[SettingsSyncService] goals not synced: $e');
    }
    // Only a bag the server returned makes an absent voice key mean "on":
    // a cache-only load after a reinstall is empty, not the runner's
    // choice (decisions § 2656).
    if (loaded.isServerHydrated) {
      await preferences.markVoiceSettingsSynced();
    }
    await _syncTimeZone(loaded);
    _applied = Map<String, dynamic>.of(loaded.universal);
    await _applyProfileUnit(loaded, mayApply);
  }

  /// The unit in the profile column, for an account whose bags name none, in
  /// the order web reads them (`effectivePreferredUnit`). Only against bags the
  /// server returned: a saved copy without the key does not say it is unset. A
  /// column that cannot be read changes nothing. A unit the runner chose on this
  /// phone comes first, and is saved to the account: every account's column has
  /// a value, so it cannot say that somebody picked it. An older build kept no
  /// note of a choice, and its miles can be a change since undone elsewhere
  /// (decisions § 3330), so there the account's own answer stands.
  Future<void> _applyProfileUnit(
      SettingsService loaded, bool Function()? mayApply) async {
    final read = profileUnitReader;
    bool unset() =>
        loaded.isServerHydrated &&
        loaded.device[SettingsKeys.preferredUnit] == null &&
        loaded.universal[SettingsKeys.preferredUnit] == null;
    if (!unset()) return;
    if (preferences.unitChosenHere ?? false) {
      try {
        await pushPreferredUnit();
      } catch (e) {
        debugPrint('[SettingsSyncService] unit chosen here not saved: $e');
      }
      return;
    }
    if (read == null) return;
    final String? unit;
    try {
      unit = await read().timeout(kBackendLoadTimeout);
    } catch (e) {
      debugPrint('[SettingsSyncService] profile unit not read: $e');
      return;
    }
    if (unit == null || !identical(loaded, _settings) || !unset()) return;
    if (mayApply != null && !mayApply()) return;
    _applyUniversal({SettingsKeys.preferredUnit: unit});
  }

  /// The universal bag with this phone's own unit and voice choices already
  /// over it, so re-applying both bags on every resume never flips a cue off
  /// and on.
  static Map<String, dynamic> _withDeviceOverrides(SettingsService s) {
    final out = Map<String, dynamic>.of(s.universal);
    final unit = s.device[SettingsKeys.preferredUnit];
    if (unit != null) out[SettingsKeys.preferredUnit] = unit;
    final enabled = s.device[SettingsKeys.voiceFeedbackEnabled];
    if (enabled is bool) out[SettingsKeys.voiceFeedbackEnabled] = enabled;
    final cues = s.device[SettingsKeys.voiceCueTypes];
    final shared = out[SettingsKeys.voiceCueTypes];
    if (cues is Map && shared is Map) {
      out[SettingsKeys.voiceCueTypes] = {...shared, ...cues};
    }
    return out;
  }

  /// Reset the mirrors of keys another device removed. [_applyUniversal] reads
  /// only the keys a bag holds, so a body weight cleared on web would
  /// otherwise stay on the phone until sign-out.
  void _clearRemoved(Map<String, dynamic> before, Map<String, dynamic> after) {
    bool removed(String key) => before[key] != null && after[key] == null;
    if (removed(SettingsKeys.bodyWeightKg)) preferences.setBodyWeightKg(null);
    if (removed(SettingsKeys.carbsPerHour)) preferences.setCarbsPerHourG(null);
    if (removed(SettingsKeys.fluidPerHour)) preferences.setFluidPerHourMl(null);
    if (removed(SettingsKeys.showGym)) preferences.setShowGym(null);
    if (removed(SettingsKeys.showNutrition)) preferences.setShowNutrition(null);
    // A connected app's change to one of these, undone, takes the key out
    // again when the runner had never chosen (decisions § 3330).
    if (removed(SettingsKeys.defaultActivityType)) {
      preferences.setDefaultActivityType('run');
    }
    if (removed(SettingsKeys.weightUnit)) {
      preferences.setWeightUnit(WeightUnit.kg);
    }
  }

  /// Make the phone's goals the account's. Goals this phone kept before they
  /// lived in the settings bag, or that were set signed out, are moved across
  /// first, and only over a bag the server returned: against a saved copy, a
  /// figure set elsewhere since would read as unset and be replaced.
  Future<void> _applyGoals(SettingsService s) async {
    if (!preferences.goalsOnServer) {
      if (!s.isServerHydrated) return;
      final changes = goalMigrationChanges(
        preferences.goals,
        s.universal,
        weeklyIsCopy: true,
        weeklyLastSeen: (_applied ??
            s.universalBeforeLoad)?[SettingsKeys.weeklyMileageGoalMetres],
      );
      if (changes != null) await s.updateUniversal(changes);
      if (!identical(s, _settings)) return;
      await preferences.setGoalsOnServer(true);
    }
    await preferences.replaceGoals(goalsFromBag(s.universal));
  }

  /// Whether the phone's goal [id] is its copy of the account's weekly
  /// distance figure: before the phone's goals have moved to the account, the
  /// first weekly goal with a distance is the one older builds kept in step
  /// with `weekly_mileage_goal_m`, under a random id. Editing or deleting it
  /// is editing or deleting that figure. Ask before the edit lands locally.
  bool isWeeklyCopy(String id) {
    if (preferences.goalsOnServer) return false;
    for (final g in preferences.goals) {
      if (g.period == GoalPeriod.week && (g.distanceMetres ?? 0) > 0) {
        return g.id == id;
      }
    }
    return false;
  }

  /// Save [goal] to the account, then show the account's list. [asWeekly]
  /// ([isWeeklyCopy], asked before the edit) saves it as the weekly distance
  /// goal. Throws with no session or on a refusal, changing nothing on the
  /// phone; the caller decides what the runner keeps.
  Future<void> saveGoal(RunGoal goal, {bool asWeekly = false}) {
    final target = asWeekly
        ? RunGoal(
            id: kWeeklyGoalId,
            period: goal.period,
            title: goal.title,
            distanceMetres: goal.distanceMetres,
            timeSeconds: goal.timeSeconds,
            avgPaceSecPerKm: goal.avgPaceSecPerKm,
            runCount: goal.runCount,
          )
        : goal;
    return _writeGoal(goalSaveChanges(target, newGoalId()));
  }

  Future<void> removeGoal(String id, {bool asWeekly = false}) =>
      _writeGoal(goalRemoveChanges(asWeekly ? kWeeklyGoalId : id));

  /// The server kept another value than the one just saved: the phone shows
  /// what is stored before the caller hears of it.
  Future<void> _showKept(SettingsService s) async {
    _mirrorAppleWatchHrZones(s);
    if (preferences.goalsOnServer) {
      await preferences.replaceGoals(goalsFromBag(s.universal));
    }
    notifyListeners();
  }

  Future<void> _writeGoal(Map<String, dynamic> changes) async {
    final s = await _ensureService();
    try {
      await s.updateUniversal(changes);
    } on SettingsNotAppliedException {
      await _showKept(s);
      rethrow;
    }
    if (preferences.goalsOnServer) {
      await preferences.replaceGoals(goalsFromBag(s.universal));
    }
    notifyListeners();
  }

  /// Keep the server's copy of the runner's zone current (the `time_zone`
  /// universal pref): the coach roster picks their current plan by their
  /// local date (issue #1182). Written only when it changed, and only over a
  /// bag the server returned: an offline write would seed the cache with a
  /// bag that holds none of the runner's privacy zones. Auxiliary: a failure
  /// is logged and never fails the sign-in hydrate above it.
  Future<void> _syncTimeZone(SettingsService loaded) async {
    if (!loaded.isServerHydrated) return;
    try {
      final tz = timeZoneToWrite(
          loaded.universal[SettingsKeys.timeZone], await _timeZoneReader());
      if (tz == null) return;
      await loaded.updateUniversal(<String, dynamic>{SettingsKeys.timeZone: tz});
    } catch (e) {
      debugPrint('[SettingsSyncService] time zone sync failed: $e');
    }
  }

  Future<SettingsService> _loadService() {
    final loader = _serviceLoader;
    if (loader != null) return loader();
    final c = cache;
    return (c == null
            ? SettingsService(
                deviceId: preferences.deviceId,
                platform: _platformTag(),
                label: _deviceLabel(),
              )
            : SettingsService(
                deviceId: preferences.deviceId,
                platform: _platformTag(),
                label: _deviceLabel(),
                cache: c,
              ))
        .load();
  }

  /// The live [SettingsService], loaded on demand when [onSignedIn] never
  /// ran or failed.
  ///
  /// A null `_settings` used to turn every write into a silent no-op, which
  /// discarded whole answer bags — the setup wizard's units, primary goal
  /// and notification choices among them — with nothing thrown for the
  /// caller to catch and nothing left in the offline queue. It never meant
  /// "this write is impossible": [SettingsService.load] degrades to the
  /// on-disk cache plus the pending queue instead of failing, so the only
  /// state that genuinely can't accept a write is having no session at all,
  /// and that throws here so the caller can report it.
  ///
  /// The freshly-loaded bags are deliberately NOT overlaid onto local
  /// [Preferences]: this runs from a user-initiated write, so the local
  /// mirrors already hold the newer intent and applying the server copy
  /// would revert the very choice being saved.
  Future<SettingsService> _ensureService() async {
    final existing = _settings;
    if (existing != null) return existing;
    final loaded = await _loadService();
    _settings = loaded;
    _synced = true;
    return loaded;
  }

  /// [service], loading it first when [onSignedIn] never ran or failed: the
  /// read for a decision that must not run on a bag nobody loaded, such as
  /// which privacy zones a shared image withholds. Throws when there is no
  /// session or the bags cannot be loaded at all.
  Future<SettingsService> loadedService() => _ensureService();

  /// [loadedService] re-read from the server, for a decision that must see
  /// a change made on another device since sign-in — which zones a run is
  /// about to be published under. Not overlaid onto [Preferences]: the
  /// caller reads one key. Callers check [SettingsService.isServerHydrated],
  /// because a failed fetch still returns the cached bags.
  Future<SettingsService> reloadedService() async =>
      (await _ensureService()).load();

  /// Push the user's current distance-unit choice to the universal bag.
  /// Call from the settings-screen toggle handler. Throws when there is no
  /// session to write against — the local pref has already been saved by
  /// then, so callers treat the roam as L4 and disclose rather than block.
  Future<void> pushPreferredUnit() async {
    final s = await _ensureService();
    final change = <String, dynamic>{
      SettingsKeys.preferredUnit: preferences.useMiles ? 'mi' : 'km',
    };
    await s.updateUniversal(change);
    // This phone's own unit outranks the account's, and would undo the choice.
    if (s.device[SettingsKeys.preferredUnit] != null) {
      await s.updateDevice(change);
    }
    await preferences.settleUnitChoice();
    notifyListeners();
  }

  /// Push the user's spoken-split-announcements toggle to the device bag.
  Future<void> pushAudioCues() async {
    final s = await _ensureService();
    await s.updateDevice(<String, dynamic>{
      SettingsKeys.voiceFeedbackEnabled: preferences.audioCues,
    });
    notifyListeners();
  }

  /// Push the per-cue voice toggle map to the device bag. Only explicitly
  /// toggled ids are present — absent means on (see [VoiceCue]).
  Future<void> pushVoiceCueTypes() async {
    final s = await _ensureService();
    await s.updateDevice(<String, dynamic>{
      SettingsKeys.voiceCueTypes: preferences.voiceCueTypes,
    });
    notifyListeners();
  }

  /// Push the user's custom split interval to the device bag. The bag
  /// stores km as a double per settings.md; a local value of 0 ("use the
  /// activity-type default") clears the key so the default logic still
  /// runs.
  Future<void> pushSplitInterval() async {
    final s = await _ensureService();
    final metres = preferences.splitIntervalMetres;
    await s.updateDevice(<String, dynamic>{
      SettingsKeys.voiceFeedbackIntervalKm:
          metres > 0 ? metres / 1000.0 : null,
    });
    notifyListeners();
  }

  /// Merge [changes] into the universal bag. Thin passthrough used by the
  /// settings screen for keys that don't have a local [Preferences]
  /// mirror — the screen reads from and writes to the bag directly.
  ///
  /// These keys have no local fallback, so a failure here loses the value
  /// outright: it throws rather than reporting success (see [_ensureService]).
  Future<void> updateUniversal(Map<String, dynamic> changes) async {
    final s = await _ensureService();
    try {
      await s.updateUniversal(changes);
    } on SettingsNotAppliedException {
      await _showKept(s);
      rethrow;
    }
    _mirrorAppleWatchHrZones(s);
    if (changes.containsKey(kRunGoalsKey) ||
        changes.containsKey(SettingsKeys.weeklyMileageGoalMetres)) {
      if (preferences.goalsOnServer) {
        await preferences.replaceGoals(goalsFromBag(s.universal));
      } else if (changes.containsKey(SettingsKeys.weeklyMileageGoalMetres)) {
        await _followWeeklyFigure(
            changes[SettingsKeys.weeklyMileageGoalMetres]);
      }
    }
    notifyListeners();
  }

  /// Before the phone's goals have moved to the account, keep its copy of the
  /// weekly figure in step with a change made here, as older builds did: a
  /// cleared figure must not come back from the copy when the goals move.
  Future<void> _followWeeklyFigure(Object? metres) async {
    String? copyId;
    for (final g in preferences.goals) {
      if (isWeeklyCopy(g.id)) copyId = g.id;
    }
    if (metres is! num || metres <= 0) {
      if (copyId != null) await preferences.removeGoal(copyId);
      return;
    }
    final copy = preferences.goals.where((g) => g.id == copyId).firstOrNull;
    await preferences.upsertGoal(RunGoal(
      id: copy?.id ?? newGoalId(),
      period: GoalPeriod.week,
      title: copy?.title,
      distanceMetres: metres.toDouble(),
      timeSeconds: copy?.timeSeconds,
      avgPaceSecPerKm: copy?.avgPaceSecPerKm,
      runCount: copy?.runCount,
    ));
  }

  /// Merge [changes] into the device bag. See [updateUniversal].
  Future<void> updateDevice(Map<String, dynamic> changes) async {
    final s = await _ensureService();
    try {
      await s.updateDevice(changes);
    } on SettingsNotAppliedException {
      await _showKept(s);
      rethrow;
    }
    // Settings -> Devices can change one this phone keeps its own copy of.
    final now = <String, dynamic>{
      for (final key in changes.keys) key: s.device[key] ?? s.universal[key],
    };
    _applyUniversal(now);
    _applyDevice(now);
    _mirrorAppleWatchHrZones(s);
    notifyListeners();
  }

  /// Re-derive the Apple Watch's zone ladder from the bag and hand it over.
  ///
  /// Here because this class is where every write to the three inputs lands —
  /// the settings page edits `hr_zones` / `max_hr_bpm` / `date_of_birth`
  /// through [updateUniversal] with no [Preferences] mirror, and a runner who
  /// changes their max HR must not wait for the next launch to see it on the
  /// wrist. L4: nothing here may fail the bag write it follows.
  void _mirrorAppleWatchHrZones(SettingsService s) {
    try {
      final cutoffs = AppleWatchPrefsBridge.zoneCutoffsForWatch(
        hrZones: s.effective<Object>(SettingsKeys.hrZones),
        maxHrBpm: s.effective<Object>(SettingsKeys.maxHrBpm),
        dateOfBirth: s.effective<Object>(SettingsKeys.dateOfBirth),
        now: DateTime.now(),
      );
      unawaited(preferences.setAppleWatchHrZoneCutoffs(cutoffs).catchError(
        (Object e) => debugPrint('Apple Watch zone mirror failed: $e'),
      ));
    } catch (e) {
      debugPrint('Apple Watch zone mirror failed: $e');
    }
  }

  /// Test-only: drives the universal-bag overlay logic against a
  /// supplied Preferences instance. Lets unit tests exercise the
  /// key-by-key mapping without a Supabase round-trip.
  @visibleForTesting
  void debugApplyUniversal(Map<String, dynamic> prefs) =>
      _applyUniversal(prefs);

  /// Test-only: drives the device-bag overlay logic. See [debugApplyUniversal].
  @visibleForTesting
  void debugApplyDevice(Map<String, dynamic> prefs) => _applyDevice(prefs);

  void _applyUniversal(Map<String, dynamic> prefs) {
    final unit = prefs[SettingsKeys.preferredUnit];
    if (unit is String) {
      final useMiles = unit == 'mi';
      if (useMiles != preferences.useMiles) {
        preferences.setUseMiles(useMiles, byRunner: false);
      } else if (preferences.unitChosenHere != false) {
        unawaited(preferences.settleUnitChoice());
      }
    }
    final dat = prefs[SettingsKeys.defaultActivityType];
    if (dat is String && dat.isNotEmpty && dat != preferences.defaultActivityType) {
      preferences.setDefaultActivityType(dat);
    }
    final vfv = prefs[SettingsKeys.voiceFeedbackVerbosity];
    if (vfv is String && vfv.isNotEmpty && vfv != preferences.voiceFeedbackVerbosity) {
      preferences.setVoiceFeedbackVerbosity(vfv);
    }
    final spm = prefs[SettingsKeys.voiceSplitPaceMode];
    if (spm is String && spm != preferences.splitPaceMode) {
      preferences.setSplitPaceMode(spm);
    }
    _applyVoiceFeedbackEnabled(prefs);
    _applyVoiceCueTypes(prefs);
    // Body weight in kg — drives the run-detail calorie estimate.
    // null / non-positive clears the local cache so the calorie path
    // falls through to its documented 70 kg default.
    final bw = prefs[SettingsKeys.bodyWeightKg];
    if (bw is num) {
      preferences.setBodyWeightKg(bw > 0 ? bw.toDouble() : null);
    }
    // Race-fueling intake rates — null / non-positive resets the local
    // mirror to the documented default (60 g/hr · 500 ml/hr).
    final cph = prefs[SettingsKeys.carbsPerHour];
    if (cph is num) {
      preferences.setCarbsPerHourG(cph > 0 ? cph.toDouble() : null);
    }
    final fph = prefs[SettingsKeys.fluidPerHour];
    if (fph is num) {
      preferences.setFluidPerHourMl(fph > 0 ? fph.toDouble() : null);
    }
    // Default visibility for newly-saved runs. Public ⇒ is_public=true
    // on save, followers/private/unknown ⇒ false (no followers-only
    // column on `runs` today, conservative default).
    final pd = prefs[SettingsKeys.privacyDefault];
    if (pd is String) {
      preferences.setPrivacyDefault(pd);
    }
    // How long a destructive action stays reversible. Normalised through
    // undoWindowSFromPref inside setUndoWindowS, so a corrupt bag reads
    // back as the 8 s default rather than as no-limit.
    if (prefs.containsKey(SettingsKeys.undoWindowS)) {
      final uw = undoWindowSFromPref(prefs[SettingsKeys.undoWindowS]);
      if (uw != preferences.undoWindowS) preferences.setUndoWindowS(uw);
    }
    // Basemap for every map surface. Unknown values normalise to
    // `streets` inside setMapStyle.
    final ms = prefs[SettingsKeys.mapStyle];
    if (ms is String) {
      preferences.setMapStyle(ms);
    }
    // Display + entry unit for body / lift weights (Phase 4). Storage
    // stays canonical kg; this only flips how the number is shown/parsed.
    final wu = prefs[SettingsKeys.weightUnit];
    if (wu is String) {
      preferences.setWeightUnit(WeightFormat.unitFromWire(wu));
    }
    // A non-bool is dropped rather than read as "hidden": a corrupt bag must
    // not take away surfaces someone is using.
    final gym = prefs[SettingsKeys.showGym];
    if (gym is bool && gym != preferences.showGym) {
      preferences.setShowGym(gym);
    }
    final nutrition = prefs[SettingsKeys.showNutrition];
    if (nutrition is bool && nutrition != preferences.showNutrition) {
      preferences.setShowNutrition(nutrition);
    }
  }

  void _applyDevice(Map<String, dynamic> prefs) {
    _applyVoiceFeedbackEnabled(prefs);
    final intervalKm = prefs[SettingsKeys.voiceFeedbackIntervalKm];
    if (intervalKm is num) {
      // 0 is the activity's own interval. A negative or a few metres, which
      // older clients took, would leave it unset or speak without pause.
      final stored = (intervalKm * 1000).round();
      final metres = stored < 100 ? 0 : stored;
      if (metres != preferences.splitIntervalMetres) {
        preferences.setSplitIntervalMetres(metres);
      }
    }
    _applyVoiceCueTypes(prefs);
    final keep = prefs[SettingsKeys.keepScreenOn];
    if (keep is bool && keep != preferences.keepScreenOn) {
      preferences.setKeepScreenOn(keep);
    }
    final dim = prefs[SettingsKeys.dimScreenWhileRecording];
    if (dim is bool && dim != preferences.dimScreenWhileRecording) {
      preferences.setDimScreenWhileRecording(dim);
    }
    final haptic = prefs[SettingsKeys.hapticFeedbackEnabled];
    if (haptic is bool && haptic != preferences.hapticFeedback) {
      preferences.setHapticFeedback(haptic);
    }
  }

  /// `voice_feedback_enabled` is a UD key read from BOTH bags, same shape as
  /// [_applyVoiceCueTypes]: web can only write the universal one, this
  /// phone's own toggle writes the device one, and the universal-first
  /// device-second apply order lets a per-phone choice win whenever the
  /// device bag names the key. A non-bool value is dropped, never coerced —
  /// this is the MASTER cue gate on the recording stack, so a corrupt bag
  /// must neither silence cues nobody turned off nor un-mute an explicit
  /// off; the phone's last local choice stands.
  void _applyVoiceFeedbackEnabled(Map<String, dynamic> prefs) {
    final voice = prefs[SettingsKeys.voiceFeedbackEnabled];
    if (voice is bool && voice != preferences.audioCues) {
      preferences.setAudioCues(voice);
    }
  }

  /// `voice_cue_types` is a UD key, so it is read from BOTH bags: web's
  /// settings page can only write the universal one (a browser is its own
  /// device and never records), while this phone's own toggles write the
  /// device one. [onSignedIn] applies universal first and device second, and
  /// the merge is entry-by-entry, so a device value overrides the universal
  /// one per cue while ids only the universal bag names still land.
  void _applyVoiceCueTypes(Map<String, dynamic> prefs) {
    final cues = prefs[SettingsKeys.voiceCueTypes];
    if (cues is! Map) return;
    preferences.applyVoiceCueTypes(<String, bool>{
      for (final e in cues.entries)
        if (e.value is bool) e.key.toString(): e.value as bool,
    });
  }

  /// Push the user's race-fueling intake rates to the universal bag so they
  /// roam across devices. Reads the current local [Preferences] values.
  Future<void> pushFuelingPrefs() async {
    final s = await _ensureService();
    await s.updateUniversal(<String, dynamic>{
      SettingsKeys.carbsPerHour: preferences.carbsPerHourG,
      SettingsKeys.fluidPerHour: preferences.fluidPerHourMl,
    });
    notifyListeners();
  }

  /// Push the Gym / Nutrition visibility choices to the universal bag so the
  /// same app shape follows the runner to their other phone.
  Future<void> pushModalityVisibility() async {
    final s = await _ensureService();
    await s.updateUniversal(<String, dynamic>{
      SettingsKeys.showGym: preferences.showGym,
      SettingsKeys.showNutrition: preferences.showNutrition,
    });
    notifyListeners();
  }

  /// Push the user's keep-screen-on toggle to the device bag.
  Future<void> pushKeepScreenOn() async {
    final s = await _ensureService();
    await s.updateDevice(<String, dynamic>{
      SettingsKeys.keepScreenOn: preferences.keepScreenOn,
    });
    notifyListeners();
  }

  /// Push the user's run-vibration toggle to the device bag.
  Future<void> pushHapticFeedback() async {
    final s = await _ensureService();
    await s.updateDevice(<String, dynamic>{
      SettingsKeys.hapticFeedbackEnabled: preferences.hapticFeedback,
    });
    notifyListeners();
  }

  /// Push the user's dim-screen-while-recording toggle to the device bag.
  Future<void> pushDimScreenWhileRecording() async {
    final s = await _ensureService();
    await s.updateDevice(<String, dynamic>{
      SettingsKeys.dimScreenWhileRecording: preferences.dimScreenWhileRecording,
    });
    notifyListeners();
  }

  static String _platformTag() {
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isWindows) return 'windows';
    if (Platform.isLinux) return 'linux';
    return 'unknown';
  }

  static String _deviceLabel() {
    // `Platform.operatingSystemVersion` is a verbose string — good enough
    // for a human-readable label in the per-device list on the web.
    return Platform.operatingSystemVersion;
  }
}

// The app's one SettingsSyncService, for screens deep in a navigation stack
// that read a universal setting without threading the service through every
// constructor (the same pattern as `registerActivePreferences`).
SettingsSyncService? _activeSettingsSync;

void registerActiveSettingsSync(SettingsSyncService? s) {
  _activeSettingsSync = s;
}

/// The app's settings sync, or null when none is registered.
SettingsSyncService? activeSettingsSync() => _activeSettingsSync;

/// The app's settings bag, or null before it has loaded.
SettingsService? activeSettingsService() => _activeSettingsSync?.service;

/// One effective universal / device setting, null until the settings bag
/// has loaded or when unset.
Object? activeSetting(String key) =>
    _activeSettingsSync?.service?.effective<Object>(key);

/// Merge [changes] into the universal bag through the app's settings sync,
/// so every screen listening to it sees the edit. Throws [StateError] when
/// no sync is registered (signed out, or before `main.dart` has run).
Future<void> updateActiveUniversal(Map<String, dynamic> changes) {
  final sync = _activeSettingsSync;
  if (sync == null) {
    throw StateError('updateActiveUniversal: no settings sync registered');
  }
  return sync.updateUniversal(changes);
}

/// The runner's `week_start_day` ('monday' | 'sunday'), Monday until the
/// settings bag has loaded.
String activeWeekStartDay() =>
    _activeSettingsSync?.service
        ?.effective<String>(SettingsKeys.weekStartDay) ??
    'monday';
