import 'dart:async';
import 'dart:math';

import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart' show ValueNotifier, debugPrint;
import 'package:meta/meta.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'api_client.dart';
import 'settings_clock.dart';
import 'zone_changes.dart';

/// Registered key names for the `user_settings` / `user_device_settings` bags.
///
/// Keep in sync with [docs/backend/settings.md](../../../docs/backend/settings.md). Using
/// these constants everywhere (instead of string literals) is how we avoid
/// the class of bugs where one client writes `weeklyMileageGoal` and another
/// reads `weekly_mileage_goal_m`.
class SettingsKeys {
  SettingsKeys._();

  // Universal (U) or universal-default-with-device-override (UD)
  static const preferredUnit = 'preferred_unit';
  static const defaultActivityType = 'default_activity_type';
  static const hrZones = 'hr_zones';
  static const restingHrBpm = 'resting_hr_bpm';
  static const maxHrBpm = 'max_hr_bpm';
  static const bodyWeightKg = 'body_weight_kg';
  static const dateOfBirth = 'date_of_birth';
  static const privacyDefault = 'privacy_default';
  static const stravaAutoShare = 'strava_auto_share';
  /// Persona-hunt Round 3 finding Woman #2. Default true (every
  /// existing account stays findable until they actively opt out).
  /// `search_user_profiles` RPC (migration 20261015_001) reads
  /// this key.
  static const discoverableInSearch = 'discoverable_in_search';
  /// Opt-IN (default absent/false) for coarse-location "runners nearby"
  /// discovery (issue #466, migration `20270424000005`). Read SERVER-SIDE by
  /// the `discoverable_runners_near` SECURITY DEFINER reader, which also
  /// requires a `user_settings.discoverable_area` centroid to be set and
  /// honours [discoverableInSearch] — a search opt-out also removes you from
  /// nearby. Fail-closed: absent/false and nobody appears. The client surfaces
  /// are additionally gated behind the default-off `ENABLE_NEARBY_RUNNERS`
  /// deploy flag pending owner + CISO/counsel sign-off (decisions §270).
  static const discoverableNearby = 'discoverable_nearby';
  /// DEPRECATED (2026-07-06, docs/features/safety.md): the inert
  /// trusted-contacts scaffold was removed — `safety_contacts` (double
  /// opt-in, real delivery) is the single contact list, and the overdue
  /// escalation is [safetyOverdueMinutes]. The key stays registered so
  /// existing bag data remains readable/exportable; no surface writes
  /// or reads it any more — don't add new uses.
  static const trustedContacts = 'trusted_contacts';
  /// Overdue-escalation silence window in minutes (docs/features/safety.md).
  /// Absent = escalation off (fail-closed). Read SERVER-SIDE by the
  /// `enqueue_safety_overdue_emails()` pg_cron scan (migration 20270401_001);
  /// the clients only edit it (web /settings/safety + mobile Settings →
  /// Safety contacts).
  static const safetyOverdueMinutes = 'safety_overdue_minutes';
  /// Opt-in (default absent/false) for the off-route → auto-notify-contact
  /// escalation (docs/features/safety.md, persona-woman). When true AND the
  /// runner is on a live-shared run AND has a confirmed safety contact, a
  /// sustained departure from the planned route calls the
  /// `escalate_run_off_route` RPC, which alerts contacts via the same
  /// email/SMS path as the overdue scan. Read SERVER-SIDE by the RPC (the
  /// documented never-queried-placement exception, like [safetyOverdueMinutes]).
  /// Fail-closed: absent/false → the RPC never enqueues. Also gated behind the
  /// `OFF_ROUTE_ESCALATION_ENABLED` deploy flag on the client.
  static const safetyOffRouteAlerts = 'safety_off_route_alerts';
  static const coachPersonality = 'coach_personality';
  /// Which notification kinds are also delivered by email — `'all'` |
  /// `'important'` (default) | `'off'`. Read server-side by the Go
  /// worker's `notification_email` handler (migration 20261130_001);
  /// the in-app bell is unaffected.
  static const emailNotifications = 'email_notifications';
  /// Which notification kinds are delivered by web push — `'all'` |
  /// `'important'` (default) | `'off'`. Independent of [emailNotifications]
  /// (muting email must not mute push). Read server-side by the Go worker's
  /// `web_push` handler (migration 20261219_001).
  static const pushNotifications = 'push_notifications';
  /// Opt-IN consent for the weekly engagement digest — `'on'` | `'off'`
  /// (default `'off'`). Deliberately separate from the transactional
  /// [emailNotifications] key: marketing consent is never inferred from a
  /// transactional setting. Read server-side by the Go worker's
  /// `weekly_digest` handler; the send is gated separately (migration
  /// 20270108_001).
  static const emailWeeklyDigest = 'email_weekly_digest';
  /// Opt-IN consent for the lifecycle drip — `'on'` | `'off'` (default
  /// `'off'`). A SEPARATE key from both [emailNotifications] (transactional)
  /// and [emailWeeklyDigest] (the other engagement stream): opting into one
  /// engagement stream is never consent to the other. Read server-side by the
  /// Go worker's `lifecycle_drip` handler; the send is gated separately
  /// (migration 20270223_001).
  static const emailLifecycleDrip = 'email_lifecycle_drip';
  /// Opt-OUT for the new-device sign-in alert — `'on'` | `'off'` (default
  /// `'on'`; only the literal `'off'` mutes). A security notice, so unlike the
  /// two engagement opt-ins an absent choice means the runner hears about it.
  /// Read at send time by the Go worker's `security_email` handler (migration
  /// 20270804000002). The password-changed notice has no key: it cannot be
  /// turned off.
  static const emailNewDeviceAlerts = 'email_new_device_alerts';
  /// Opt-OUT for the morning "today's workout" reminder — `'on'` | `'off'`
  /// (default `'on'`; only the literal `'off'` mutes). Read by
  /// `enqueue_workout_reminders()`, which raises no notification at all for a
  /// muted runner, and by the Go worker's `kindMuted` on email and push
  /// (migration 20270913000001).
  static const notifyWorkoutReminder = 'notify_workout_reminder';
  /// Opt-OUT for the two race-start notices of a scheduled race,
  /// `race_starting_soon` and `race_start_moved` — `'on'` | `'off'` (default
  /// `'on'`; only the literal `'off'` mutes). Read by `race_sessions_tick()`,
  /// which raises no starting-soon row for a muted runner, and by the Go
  /// worker's `kindMuted` on push (migration 20271121002400).
  static const notifyRaceStartingSoon = 'notify_race_starting_soon';
  /// Opt-OUT for the park course month-close notice,
  /// `park_course_month_closed` — `'on'` | `'off'` (default `'on'`; only the
  /// literal `'off'` mutes). Read by `enqueue_park_course_month_notices()`,
  /// which raises no row for a muted runner, and by the Go worker's
  /// `kindMuted` on email and push (migration 20271226041343, issue #1343).
  static const notifyParkCourseMonth = 'notify_park_course_month';
  /// Where the AI Coach sits in the Messages inbox — `'pinned'` (default) |
  /// `'listed'` | `'hidden'`; anything else reads as pinned
  /// (`parseCoachInboxPlacement`, decisions § 2227). Never read in SQL.
  static const messagesCoachRow = 'messages_coach_row';
  /// The user's preferred language for server-sent email, as a BCP-47 tag
  /// (`en`/`de`/`fr`/`es`/`ja`/`pt-BR`). Written by the clients as a side
  /// effect of the language picker so the Go worker can localize email
  /// (decisions §120). Distinct from the per-device UI locale (§113).
  static const locale = 'locale';

  /// The runner's IANA time zone (`Europe/Berlin`), written by the clients
  /// from the device zone when it changes. Read server-side by
  /// `coach_roster_summary`, so a coach's roster picks the athlete's current
  /// plan by the athlete's local date (issue #1182); the server refuses a
  /// name Postgres does not know.
  static const timeZone = 'time_zone';
  static const weeklyMileageGoalMetres = 'weekly_mileage_goal_m';

  /// Every goal but the weekly distance, an object keyed by goal id and
  /// merged goal by goal (`run_goals.dart`, decisions § 3112).
  static const runGoals = 'run_goals';

  /// Asks for a weekly distance goal and lets the server decide whether one
  /// is already set (`merge_my_settings`, 20280308100200). Never stored.
  static const newWeeklyGoal = 'new_weekly_goal';
  static const weekStartDay = 'week_start_day';
  /// GDPR Art 9 reproductive-health settings behind the cycle / pregnancy
  /// plan adjustment (decisions § 231): written only under the cycle-plans
  /// gate AND health-data consent, nulled on withdrawal, so a value present
  /// here is consented data. Read on mobile only under `cyclePlansGate`.
  static const cycleTrackingMode = 'cycle_tracking_mode';
  static const cycleLengthDays = 'cycle_length_days';
  static const cycleLastPeriodStart = 'cycle_last_period_start';
  static const pregnancyDueDate = 'pregnancy_due_date';
  static const mapStyle = 'map_style';
  static const unitsPaceFormat = 'units_pace_format';
  /// Display + entry unit for body weight and lift weights (Phase 4
  /// gym/nutrition) — `'kg'` (default) | `'lbs'`. Storage stays canonical
  /// kg; this only changes how the number is shown and parsed, the same
  /// display-only split as [preferredUnit].
  static const weightUnit = 'weight_unit';
  /// Show the run-detail calorie estimate — default `true`. When `false`,
  /// the run-detail calorie cell is hidden (the estimate silently assumes a
  /// 70 kg default when no body weight is set, so a weight-conscious runner
  /// can opt out entirely). Display-only opt-out; mirrors web's
  /// `show_calories` read on `/runs/[id]`.
  static const showCalories = 'show_calories';
  /// Show Grisnir, the Threkir mascot — default `true`. When `false`, Home's
  /// rest-day card and the run share card leave him out. Mirrors web's
  /// `show_mascot` on `/dashboard` and the run share card.
  static const showMascot = 'show_mascot';
  /// Activity multiplier for the Mifflin-St Jeor nutrition target
  /// (`nutrition_targets.ts`/`.dart`) — `'sedentary' | 'light' | 'moderate'
  /// (default) | 'active' | 'very_active'`. An effort label, not a body
  /// measurement, so it is NOT special-category and auto-saves like other
  /// prefs (unlike height/weight which are consent-gated on
  /// `health_data_consent_at`). Phase 4 nutrition (`multi_modal.md`).
  static const nutritionActivityLevel = 'nutrition_activity_level';
  /// Weight-goal calorie delta applied after TDEE for the nutrition target —
  /// `'lose' | 'maintain' (default) | 'gain'` (−500 / 0 / +300 kcal). Same
  /// placement rationale as [nutritionActivityLevel]. Phase 4 nutrition.
  static const nutritionGoal = 'nutrition_goal';
  /// Target carbohydrate intake while racing, grams per hour. Backs the
  /// roadbook fueling plan (`fuel_plan.ts`/`.dart`). Plain pref (not Art 9),
  /// like [nutritionActivityLevel]. Default ~60 g/hr.
  static const carbsPerHour = 'carbs_per_hour';
  /// Target fluid intake while racing, millilitres per hour. Backs the
  /// roadbook fueling plan. Plain pref. Default ~500 ml/hr.
  static const fluidPerHour = 'fluid_per_hour';
  /// Opt-out (default false) that drops logged gym sessions from the run
  /// fitness/fatigue/form (CTL/ATL/TSB) curve, so a runner who wants a pure
  /// run-only readiness picture isn't dragged down by lifting. The gym cards
  /// + lift→load math elsewhere are unaffected; only the readiness series
  /// drops lifts. Web twin: `exclude_gym_from_readiness` (decisions §134).
  static const excludeGymFromReadiness = 'exclude_gym_from_readiness';
  /// Art 9: "my heart rate is affected by medication" (e.g. a beta blocker).
  /// Marks the HR-derived training load low-confidence and prompts for a
  /// measured max. Server-gated on health-data consent and dropped on its
  /// withdrawal (decisions § 2092). Web twin: `hr_medication_affected`.
  static const hrMedicationAffected = 'hr_medication_affected';
  /// Ask new training plans for the masters recovery calibration (72 h
  /// hard-day spacing + a 3-week cycle) at any age; it only ever adds
  /// recovery (decisions § 93). Web twin: `EXTRA_RECOVERY_KEY`.
  static const extraRecovery = 'extra_recovery';
  /// Explicit show/hide choice for the mobile Gym surfaces (Fitness hub tab,
  /// Log action, Home cards). Absent = shown only once a lift is logged.
  /// Mobile-only reader; web has no equivalent toggle (settings.md).
  static const showGym = 'show_gym';
  /// Explicit show/hide choice for the mobile Nutrition surfaces. Absent =
  /// shown only once a meal is logged. Mobile-only reader.
  static const showNutrition = 'show_nutrition';
  /// How long a destructive action stays reversible before its deferred
  /// server mutation commits — `8` (default) | `30` | `0` = no time limit.
  /// `0` is the WCAG 2.2.1 *Timing Adjustable* ("Turn off") route: a
  /// countdown must not be the only way to reach the only undo affordance.
  /// Universal so the accessibility choice follows the user to every device.
  /// An absent, non-numeric or unrecognised value falls back to `8` and
  /// NEVER to `0` — a corrupt bag must not pin every deletion open forever.
  static const undoWindowS = 'undo_window_s';
  /// The runner's primary goal, set by the post-signup setup wizard
  /// (`'general_fitness' | 'weight_loss' | '5k' | '10k' | 'half_marathon'
  /// | 'marathon'`). Drives the planned post-onboarding plan suggestion.
  /// Distance values map 1:1 to the training goal-event enum. Web twin:
  /// `primary_goal` (`onboarding.ts`). See settings.md.
  static const primaryGoal = 'primary_goal';
  /// Whether Home's "Training load" expander is open (`bool`, absent reads
  /// as closed). Only drawn, and only written, while the effective
  /// `disclosure_level` is `simple`; written by the expander itself, so it has
  /// no settings control. Web twin: `/dashboard`'s `TRAINING_LOAD_EXPANDED_KEY`.
  /// See settings.md.
  static const dashboardTrainingLoadExpanded =
      'dashboard_training_load_expanded';
  /// Trend groups hidden from Home (a list of `volume` / `fitness` /
  /// `performance` / `effort` / `recent`), read through `parseHiddenCards`.
  /// Web twin: `DASHBOARD_HIDDEN_CARDS_KEY` (`dashboard_layout.ts`). See
  /// settings.md.
  static const dashboardHiddenCards = 'dashboard_hidden_cards';

  // Device (D)
  static const voiceFeedbackEnabled = 'voice_feedback_enabled';
  static const voiceFeedbackVerbosity = 'voice_feedback_verbosity';
  /// Which pace the split cue reads out (`split` | `average` | `both`).
  /// Universal, so web Settings can set it. See settings.md.
  static const voiceSplitPaceMode = 'voice_split_pace_mode';
  static const voiceFeedbackIntervalKm = 'voice_feedback_interval_km';
  /// Per-cue voice toggles as a map of cue id → bool (splits,
  /// start_finish, off_route, pace_alerts, workout_steps, cutoff_catch_up,
  /// marker_targets, phase_transitions). Absent id = on. See settings.md.
  static const voiceCueTypes = 'voice_cue_types';
  static const hapticFeedbackEnabled = 'haptic_feedback_enabled';
  static const keepScreenOn = 'keep_screen_on';
  /// Dim the live map while recording (only when [keepScreenOn] is on) so
  /// an always-lit display costs less battery on a long run. Default off.
  /// Read by run_screen while building the recording view.
  static const dimScreenWhileRecording = 'dim_screen_while_recording';
  /// Start a live broadcast automatically when a run starts on THIS
  /// device (docs/features/safety.md). Default off — a live share makes
  /// the in-progress run publicly viewable by link, so it must be an
  /// explicit opt-in. Read by run_screen at _begin(); L4 (a failed share
  /// never blocks the recording).
  static const autoLiveShare = 'auto_live_share';

  /// ISO-8601 timestamp of the last time the solo-run safety nudge was
  /// surfaced on THIS device (docs/features/safety.md). The run screen
  /// stamps it when it shows the "recording solo after dark — share a
  /// live link" prompt so the nudge is throttled (see
  /// `safetyNudgeThrottleMs` in `safety_nudge.dart`); absent = never
  /// surfaced. Device-scoped like [autoLiveShare] — the nudge is a
  /// property of the recording phone. L4 (read/write failure never
  /// touches the recording).
  static const safetyNudgeDismissedAt = 'safety_nudge_dismissed_at';

  /// When the runner last dismissed Home's "build a plan from your recent
  /// 5K" suggestion, as a UTC ISO-8601 instant; absent = never. Universal so
  /// web and phone agree. Only a run started after it brings the suggestion
  /// back (`pickRecent5k`, `recent_5k_suggestion.dart`).
  static const planSuggestionDismissedAt = 'plan_suggestion_dismissed_at';

  /// Home plan-card occurrences the runner dismissed or reviewed, each
  /// `<plan id>:<kind>:<week index>`, newest last, at most 20
  /// (`withDismissedNudge`, `plan_nudges.dart`).
  static const planNudgesDismissed = 'plan_nudges_dismissed';
  /// The last break-of-a-week-or-more offer the runner answered, as
  /// `{plan_id, from, until}` (decisions § 2128). Universal so web and phone
  /// stop offering the same break, and so the plan nudge skips its weeks.
  static const planBreakDismissed = 'plan_break_dismissed';
}

/// Pluggable on-device cache for the two prefs bags. The mobile app
/// supplies a SharedPreferences-backed implementation so `SettingsService`
/// can pre-populate from disk before the network call, serve effective()
/// values when the user is offline, and queue writes to drain on next
/// successful network operation.
///
/// The api_client package itself ships a `_NoOpSettingsCache` default so
/// the class stays Flutter-binding-agnostic — server-side tests + the
/// web platform (which uses its own TS code path) don't pay for a
/// SharedPreferences dependency they don't need.
abstract class SettingsCache {
  /// Read the cached universal bag for [userId], or null when the cache
  /// has never been populated for this user.
  Map<String, dynamic>? readUniversal(String userId);

  /// Read the cached device bag for the (user, device) pair, or null.
  Map<String, dynamic>? readDevice(String userId, String deviceId);

  /// Persist the universal bag after a successful server fetch or
  /// optimistic local write.
  Future<void> writeUniversal(String userId, Map<String, dynamic> prefs);

  /// Persist the device bag.
  Future<void> writeDevice(
      String userId, String deviceId, Map<String, dynamic> prefs);

  /// Read the queue of changes the server is not known to hold: each is
  /// written here before it is sent and removed when it lands. Drained on
  /// the next successful load.
  List<PendingSettingsChange> readPending(String userId, String deviceId);

  /// Append a change to the queue, before it is sent.
  Future<void> appendPending(
      String userId, String deviceId, PendingSettingsChange change);

  /// Clear the queue after a successful drain.
  Future<void> clearPending(String userId, String deviceId);

  /// Store [queue] as the whole queue in one write, so a process death never
  /// leaves it half rewritten.
  Future<void> replacePending(
      String userId, String deviceId, List<PendingSettingsChange> queue);

  /// Drop every cached row for [userId]. Called on sign-out so a
  /// subsequent sign-in on the same device can't read the previous
  /// user's data.
  Future<void> dropUser(String userId);
}

/// What a [SettingsCache] also keeps when it can: what the order of this
/// phone's changes rests on across a restart. Without it each start of the app
/// counts on a line of its own and knows the server's clock once it has asked.
abstract class SettingsOrderStore {
  /// The line this phone's changes are numbered on, and the last number.
  ({String line, int n})? readLine(String userId, String deviceId);
  Future<void> writeLine(
      String userId, String deviceId, ({String line, int n}) line);

  /// What was last known of the server's clock ([SettingsClock.state]).
  Map<String, dynamic>? readClock(String userId);
  Future<void> writeClock(String userId, Map<String, int> state);
}

/// This phone's clock, which the runner can set. A test sets it too.
@visibleForTesting
DateTime Function() settingsWallClock = DateTime.now;

int _wallUs() => settingsWallClock().microsecondsSinceEpoch;

/// What a change is ordered by besides the time in its id. [n] counts this
/// phone's changes along [line], so between two of its own no clock is asked.
/// [ahead] is how far the server's clock was known to be ahead of the phone's
/// when the change was made, and [heard] the last server time it had heard: a
/// different [ahead] at the time of sending means the clock was moved.
class SettingsChangeStamp {
  const SettingsChangeStamp({
    required this.line,
    required this.n,
    this.ahead,
    this.heard,
  });
  final String line;
  final int n;
  final int? ahead;
  final int? heard;

  SettingsChangeStamp onLine(String line) =>
      SettingsChangeStamp(line: line, n: n, ahead: ahead, heard: heard);

  Map<String, dynamic> toJson() => {
        'line': line,
        'n': n,
        if (ahead != null) 'ahead': ahead,
        if (heard != null) 'heard': heard,
      };

  static SettingsChangeStamp? fromJson(Object? json) {
    if (json is! Map) return null;
    final (line, n) = (json['line'], json['n']);
    if (line is! String || n is! int) return null;
    final (ahead, heard) = (json['ahead'], json['heard']);
    return SettingsChangeStamp(
      line: line,
      n: n,
      ahead: ahead is int ? ahead : null,
      heard: heard is int ? heard : null,
    );
  }
}

/// The server answered, and holds something else for [keys] than the change
/// asked: a newer change had been made elsewhere, or the time of this one
/// could not be trusted and the narrower audience was kept (decisions
/// § 3695). The bags are already the server's, so a screen shows what is
/// stored by reading them again.
class SettingsNotAppliedException extends PostgrestException {
  const SettingsNotAppliedException(this.keys)
      : super(
            message: 'settings_change_not_applied', code: 'not_applied');
  final List<String> keys;
}

/// A refusal met by a request made ahead of a change, so it says nothing about
/// the change itself: a caller is told, and a drain keeps the queue.
class SettingsNotSentException extends PostgrestException {
  SettingsNotSentException(PostgrestException refusal)
      : super(
            message: refusal.message,
            code: refusal.code,
            details: refusal.details,
            hint: refusal.hint);
}

/// One queued write. Stored verbatim — `applyPrefsChanges` is
/// re-run on top of the live server bag when the queue drains, so
/// concurrent writes from other devices in the interim aren't clobbered.
///
/// [id] is what lets exactly this entry be removed once it lands, after the
/// queue has been written to storage and read back as new objects. An entry
/// stored before ids existed is given one when it is read, and
/// [storedWithoutId] says that id is not in storage yet. An id also holds when
/// the change was made ([madeAtUs]), which is what the server orders it by; one
/// given to an entry that had none says 0, older than anything dated.
class PendingSettingsChange {
  PendingSettingsChange({
    required this.isDevice,
    required this.changes,
    String? id,
    int? madeAtUs,
    this.stamp,
    this.storedWithoutId = false,
  }) : id = id ?? _newId(madeAtUs ?? _nextMade());
  final bool isDevice;
  final Map<String, dynamic> changes;
  final String id;
  final SettingsChangeStamp? stamp;
  final bool storedWithoutId;

  PendingSettingsChange onLine(String line) => PendingSettingsChange(
        isDevice: isDevice,
        changes: changes,
        id: id,
        stamp: stamp?.onLine(line),
        storedWithoutId: storedWithoutId,
      );

  static final Random _random = Random();
  static int _made = 0;
  static int _lastMadeUs = 0;

  /// This phone's time for a change made now, later than the one before it
  /// even within one tick. A clock that was moved back is followed.
  static int _nextMade() {
    final now = _wallUs();
    return _lastMadeUs = now <= _lastMadeUs && _lastMadeUs - now < 1000000
        ? _lastMadeUs + 1
        : now;
  }

  static String _newId(int madeAtUs) =>
      '${madeAtUs.toRadixString(36)}-'
      '${(_made++).toRadixString(36)}-'
      '${_random.nextInt(1 << 32).toRadixString(36)}';

  static final RegExp _datedId = RegExp(r'^([0-9a-z]+)-[0-9a-z]+-[0-9a-z]+$');

  /// When the change was made on this phone's clock, in microseconds, or 0 for
  /// an id that does not say.
  int get madeAtUs =>
      int.tryParse(_datedId.firstMatch(id)?.group(1) ?? '', radix: 36) ?? 0;

  Map<String, dynamic> toJson() =>
      {
        'id': id,
        'isDevice': isDevice,
        'changes': changes,
        if (stamp != null) 'stamp': stamp!.toJson(),
      };
  factory PendingSettingsChange.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final stored = id is String && id.isNotEmpty;
    return PendingSettingsChange(
      isDevice: json['isDevice'] as bool,
      changes: Map<String, dynamic>.from(json['changes'] as Map),
      id: stored ? id : null,
      madeAtUs: 0,
      stamp: SettingsChangeStamp.fromJson(json['stamp']),
      storedWithoutId: !stored,
    );
  }
}

/// The settings-bag keys held only with health-data consent: the client copy
/// of `private.health_consent_pref_keys()` (migration 20271230001390,
/// decisions § 2542). The database refuses a new `body_weight_kg` or
/// `hr_medication_affected` without consent (42501) and every writer stores
/// the rest only under it. `apps/web/src/lib/settings/
/// health_consent_pref_keys.test.ts` fails when this set, the web one and the
/// SQL one disagree.
const Set<String> healthConsentPrefKeys = {
  'hr_medication_affected',
  'date_of_birth',
  'body_weight_kg',
  'cycle_tracking_mode',
  'cycle_length_days',
  'cycle_last_period_start',
  'pregnancy_due_date',
};

/// [changes] without a consent-gated key that sets a value, or null when there
/// is none to remove. A gated key set to null is kept: removing a value is
/// never refused, and dropping it would keep a value the runner deleted.
/// Mirrors web's `withoutHealthConsentPrefs`.
Map<String, dynamic>? withoutHealthConsentPrefs(Map<String, dynamic> changes) {
  var stripped = false;
  final out = <String, dynamic>{};
  changes.forEach((k, v) {
    if (v != null && healthConsentPrefKeys.contains(k)) {
      stripped = true;
    } else {
      out[k] = v;
    }
  });
  return stripped ? out : null;
}

/// Whether [error] is the server refusing a settings write (RLS, CHECK, a
/// consent gate), which the identical payload will meet again, rather than a
/// failure worth retrying. PostgREST answers a refusal with a SQLSTATE or
/// `PGRST*` code. Transient, and so not a refusal: anything that is not a
/// [PostgrestException] (offline, DNS, a timeout); an unparseable 5xx body,
/// which postgrest-dart reports with the HTTP status as its code; PostgREST's
/// own could-not-reach-the-database codes (`PGRST000`-`PGRST003`); and the
/// SQLSTATE classes a retry can clear (08 connection, 40 rollback, 53
/// resources, 57 operator intervention including a statement timeout, and
/// 55P03 lock not available). Mirrors web's `classifyWriteFailure`, which
/// differs only in treating a 5xx as a refusal it surfaces.
bool settingsWriteRejected(Object error) {
  if (error is! PostgrestException) return false;
  final code = (error.code ?? '').trim();
  if (code.isEmpty) return false;
  if (RegExp(r'^5\d\d$').hasMatch(code)) return false;
  if (RegExp(r'^PGRST00[0-3]$').hasMatch(code)) return false;
  if (code == '55P03') return false;
  const transientClasses = {'08', '40', '53', '57'};
  if (code.length == 5 && transientClasses.contains(code.substring(0, 2))) {
    return false;
  }
  return true;
}

/// Push a universal change, and when the server refuses it for want of consent
/// (42501) push it again without its consent-gated values. A change queued
/// offline can replay after consent was withdrawn on another device; refusing
/// it whole would also drop the keys queued beside the weight. Any other
/// failure is rethrown. Mirrors web's `pushWithoutRefusedHealthPrefs`.
Future<void> pushWithoutRefusedHealthPrefs(
  Map<String, dynamic> changes,
  Future<void> Function(Map<String, dynamic> changes) push,
) async {
  try {
    await push(changes);
  } on PostgrestException catch (e) {
    if (e.code != '42501') rethrow;
    final rest = withoutHealthConsentPrefs(changes);
    if (rest == null) rethrow;
    await push(rest);
  }
}

/// Replay a pending queue in order, returning what is still unsent. A refused
/// entry is dropped: it can never succeed, and left at the head it blocks
/// every change behind it forever. A transport failure stops the drain and
/// keeps that entry and the rest, in order. Mirrors web's `drainQueue`.
Future<List<T>> drainSettingsQueue<T>(
  List<T> queue,
  Future<void> Function(T change) push,
) async {
  for (var i = 0; i < queue.length; i++) {
    try {
      await push(queue[i]);
    } catch (e) {
      if (e is SettingsNotSentException || !settingsWriteRejected(e)) {
        return queue.sublist(i);
      }
      debugPrint('settings: a queued change the server refused was dropped: '
          '${safeErrorLabel(e)}');
    }
  }
  return const [];
}

/// [queue] without what a write of [stored] to one bag has just replaced on
/// the server: replaying the older value on the next load would put it back.
/// Every entry in [queue] must be older than that write, which holds because
/// [SettingsService] sends one change at a time, in the order they were made.
/// An entry left with no key is dropped. `run_goals` is merged a level down,
/// so a stored goal replaces only the same goal id in an older entry, and
/// `new_weekly_goal` is kept because the server decides what it becomes. An
/// older entry that clears the whole `run_goals` key cannot be trimmed to
/// spare the newer goals, so it is kept and the stored goals are queued again
/// behind it, dated as [by], the change that stored them: the replay clears,
/// then puts back what was written after the clear. Privacy zones stored as an
/// edit of a list leave an older edit what they did not undo ([zonesLeft]).
/// Returns [queue] itself
/// when nothing changed.
List<PendingSettingsChange> withoutSupersededSettings(
  List<PendingSettingsChange> queue, {
  required bool isDevice,
  required Map<String, dynamic> stored,
  PendingSettingsChange? by,
}) {
  var anyChanged = false;
  var clearedBefore = false;
  final kept = <PendingSettingsChange>[];
  for (final c in queue) {
    var changed = false;
    if (c.isDevice != isDevice) {
      kept.add(c);
      continue;
    }
    final rest = <String, dynamic>{};
    final zones =
        c.changes.containsKey(zonesKey) && stored.containsKey(zonesKey);
    if (zones) {
      changed = true;
      if (stored[zonesFromKey] is List) {
        rest.addAll(zonesLeft(c.changes, stored) ?? const {});
      }
    }
    for (final e in c.changes.entries) {
      if (zones && (e.key == zonesKey || e.key == zonesFromKey)) continue;
      if (e.key == SettingsKeys.newWeeklyGoal || !stored.containsKey(e.key)) {
        rest[e.key] = e.value;
        continue;
      }
      final newer = stored[e.key];
      final older = e.value;
      if (e.key == SettingsKeys.runGoals && newer is Map) {
        if (older is! Map) {
          rest[e.key] = older;
          clearedBefore = true;
          continue;
        }
        final goals = <String, dynamic>{
          for (final g in older.entries)
            if (!newer.containsKey(g.key)) g.key.toString(): g.value,
        };
        if (goals.length == older.length) {
          rest[e.key] = older;
          continue;
        }
        if (goals.isNotEmpty) rest[e.key] = goals;
      }
      changed = true;
    }
    if (!changed) {
      kept.add(c);
      continue;
    }
    anyChanged = true;
    if (rest.isNotEmpty) {
      kept.add(PendingSettingsChange(
          isDevice: isDevice, changes: rest, id: c.id, stamp: c.stamp));
    }
  }
  final newer = stored[SettingsKeys.runGoals];
  if (clearedBefore && newer is Map) {
    final again = <String, dynamic>{
      for (final g in newer.entries)
        if (g.value != null) g.key.toString(): g.value,
    };
    if (again.isNotEmpty) {
      return [
        ...kept,
        PendingSettingsChange(
            isDevice: isDevice,
            changes: {SettingsKeys.runGoals: again},
            madeAtUs: by?.madeAtUs,
            stamp: by?.stamp),
      ];
    }
  }
  return anyChanged ? kept : queue;
}

class _NoOpSettingsCache implements SettingsCache {
  const _NoOpSettingsCache();
  @override
  Map<String, dynamic>? readUniversal(String userId) => null;
  @override
  Map<String, dynamic>? readDevice(String userId, String deviceId) => null;
  @override
  Future<void> writeUniversal(String userId, Map<String, dynamic> prefs) async {}
  @override
  Future<void> writeDevice(
      String userId, String deviceId, Map<String, dynamic> prefs) async {}
  @override
  List<PendingSettingsChange> readPending(String userId, String deviceId) =>
      const [];
  @override
  Future<void> appendPending(
      String userId, String deviceId, PendingSettingsChange change) async {}
  @override
  Future<void> clearPending(String userId, String deviceId) async {}
  @override
  Future<void> replacePending(String userId, String deviceId,
      List<PendingSettingsChange> queue) async {}
  @override
  Future<void> dropUser(String userId) async {}
}

/// Typed accessor for `user_settings` + `user_device_settings`.
///
/// The DB stores two opaque jsonb bags; this class is the only place that
/// knows how to merge them. Effective lookup order is:
///
///   1. device override (`user_device_settings.prefs`)
///   2. universal value (`user_settings.prefs`)
///   3. fallback supplied by the caller
///
/// Absent keys and explicit `null` both fall through. Clients that want
/// "device explicitly opts out" should store a sentinel value (e.g. the
/// string `"off"`), never `null`.
///
/// Offline behaviour: when a [SettingsCache] is supplied, `load()`
/// pre-populates from cache so the UI has values immediately, then
/// refreshes from the server; if the server call fails the cached values
/// stay live. Writes apply optimistically to the cache + in-memory
/// state and written to the pending queue, then pushed to the server one at
/// a time. A change leaves the queue when it lands; what is still there is
/// drained on the next successful load.
class SettingsService {
  SettingsService({
    required String deviceId,
    required String platform,
    String? label,
    SettingsCache cache = const _NoOpSettingsCache(),
  })  : _deviceId = deviceId,
        _platform = platform,
        _label = label,
        _cache = cache,
        _clientOverride = null;

  /// Test seam mirroring [ApiClient.withClient]: inject a
  /// [SupabaseClient] so wire-level behaviour is testable without
  /// booting `Supabase.initialize`.
  @visibleForTesting
  SettingsService.withClient(
    SupabaseClient client, {
    required String deviceId,
    required String platform,
    String? label,
    SettingsCache cache = const _NoOpSettingsCache(),
  })  : _deviceId = deviceId,
        _platform = platform,
        _label = label,
        _cache = cache,
        _clientOverride = client;

  final SupabaseClient? _clientOverride;

  SupabaseClient get _client {
    final override = _clientOverride;
    if (override != null) return override;
    if (!ApiClient.isInitialized) {
      throw StateError(
        'SettingsService called before Supabase.initialize() resolved.',
      );
    }
    return Supabase.instance.client;
  }

  final String _deviceId;
  final String _platform;
  final String? _label;
  final SettingsCache _cache;

  Map<String, dynamic> _universal = <String, dynamic>{};
  Map<String, dynamic> _device = <String, dynamic>{};
  bool _serverHydrated = false;
  Map<String, dynamic>? _cachedBeforeLoad;

  /// The universal bag this device had saved before the last [load] asked the
  /// server, or null when it had none: what the server held when this device
  /// last read it, for telling "cleared elsewhere" from "never set".
  Map<String, dynamic>? get universalBeforeLoad => _cachedBeforeLoad;

  /// How many pushes each bag has had answered. One answered while [load]'s
  /// reads are out is newer than what they return.
  int _universalLandings = 0;
  int _deviceLandings = 0;

  /// Every push, a write's or the queue drain's, runs after the one before it
  /// has settled, so the server receives changes in the order they were made
  /// and whatever is in the queue when a write lands is older than that write.
  Future<void> _pushes = Future<void>.value();

  /// Changes applied to the local bags whose push has not settled yet.
  final List<PendingSettingsChange> _unsettled = [];

  /// Ids of queue entries this instance wrote ahead of a push that has not
  /// settled: the drain leaves them to their own push, and they are not yet
  /// "saved on this phone only". Empty after a restart, so everything a
  /// killed process left in the queue is drained.
  final Set<String> _sending = {};

  Map<String, dynamic>? _serverUniversal;
  Map<String, dynamic>? _serverDevice;

  Future<void> _inOrder(Future<void> Function() task) {
    final run = _pushes.then((_) => task());
    _pushes = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  /// [bag] as the server returned it, with this device's changes the server
  /// does not hold yet (queued, or waiting their turn) applied in order.
  Map<String, dynamic> _withUnsent(
    String userId,
    Map<String, dynamic> bag, {
    required bool isDevice,
  }) {
    var out = bag;
    final queue = _cache.readPending(userId, _deviceId);
    final queued = {for (final c in queue) c.id};
    final waiting = _unsettled.where((c) => !queued.contains(c.id));
    for (final c in [...queue, ...waiting]) {
      if (c.isDevice == isDevice) out = applyPrefsChanges(out, c.changes);
    }
    return out;
  }

  String get deviceId => _deviceId;

  /// True once the server fetch has succeeded at least once on this
  /// instance. `false` means the data in [universal] / [device] is
  /// either empty or sourced entirely from the local cache. Callers can
  /// use this to badge a "currently offline" affordance — reads + writes
  /// still work in either state.
  bool get isServerHydrated => _serverHydrated;

  /// Fetch both rows for the current user. Upserts empty rows if either is
  /// missing so subsequent writes don't race on insert. Returns self so
  /// call sites can chain (`await SettingsService(...).load()`).
  ///
  /// Offline path: when a [SettingsCache] is wired, this method first
  /// hydrates [_universal] + [_device] from the on-disk cache so reads
  /// are immediately accurate even if the network call fails. If the
  /// server fetch succeeds the cache is overwritten and any
  /// previously-queued offline writes are drained on top. If the server
  /// fetch fails the method **always** returns successfully — even
  /// without a cache — with empty bags and [isServerHydrated] = false.
  /// Writes during this state apply to the cache + pending queue, and
  /// drain on the next successful load. This is the load-bearing
  /// difference vs the prior "rethrow when no cache" behaviour: a
  /// signed-in user who first opens the app offline still gets a usable
  /// Settings screen — their edits queue cleanly until the network
  /// returns. (Sign-out / drop-cache scenarios still throw at the
  /// auth-check above.)
  Future<SettingsService> load() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) throw Exception('Not authenticated');

    final cachedU = _cache.readUniversal(userId);
    final cachedD = _cache.readDevice(userId, _deviceId);
    _cachedBeforeLoad =
        cachedU == null ? null : Map<String, dynamic>.from(cachedU);
    // A bag the server never gave is not saved ([_saveBag]), so its changes
    // come back from the queue alone.
    if (cachedU != null) {
      _universal = Map<String, dynamic>.from(cachedU);
    } else if (_universal.isEmpty) {
      _universal = _withUnsent(userId, const {}, isDevice: false);
    }
    if (cachedD != null) {
      _device = Map<String, dynamic>.from(cachedD);
    } else if (_device.isEmpty) {
      _device = _withUnsent(userId, const {}, isDevice: true);
    }

    final universalBefore = _universalLandings;
    final deviceBefore = _deviceLandings;
    Map<String, dynamic> serverUniversal;
    Map<String, dynamic> serverDevice;
    try {
      final universalRes = await _client
          .from(UserSettingRow.table)
          .select()
          .eq(UserSettingRow.colUserId, userId)
          .maybeSingle();
      if (universalRes == null) {
        // ignoreDuplicates: concurrent load()s race select→insert and the
        // loser 409s into the offline path; an existing row stays untouched.
        await _client.from(UserSettingRow.table).upsert(
          <String, dynamic>{
            UserSettingRow.colUserId: userId,
            UserSettingRow.colPrefs: <String, dynamic>{},
          },
          onConflict: UserSettingRow.colUserId,
          ignoreDuplicates: true,
        );
        serverUniversal = <String, dynamic>{};
      } else {
        serverUniversal = _asMap(universalRes['prefs']);
      }

      final deviceRes = await _client
          .from(UserDeviceSettingRow.table)
          .select()
          .eq(UserDeviceSettingRow.colUserId, userId)
          .eq(UserDeviceSettingRow.colDeviceId, _deviceId)
          .maybeSingle();
      if (deviceRes == null) {
        await _client.from(UserDeviceSettingRow.table).upsert(
          <String, dynamic>{
            UserDeviceSettingRow.colUserId: userId,
            UserDeviceSettingRow.colDeviceId: _deviceId,
            UserDeviceSettingRow.colPlatform: _platform,
            if (_label != null) UserDeviceSettingRow.colLabel: _label,
            UserDeviceSettingRow.colPrefs: <String, dynamic>{},
          },
          onConflict:
              '${UserDeviceSettingRow.colUserId},${UserDeviceSettingRow.colDeviceId}',
          ignoreDuplicates: true,
        );
        serverDevice = <String, dynamic>{};
      } else {
        serverDevice = _asMap(deviceRes['prefs']);
        try {
          await _client
              .from(UserDeviceSettingRow.table)
              .update(<String, dynamic>{
                UserDeviceSettingRow.colLastSeenAt:
                    DateTime.now().toUtc().toIso8601String(),
              })
              .eq(UserDeviceSettingRow.colUserId, userId)
              .eq(UserDeviceSettingRow.colDeviceId, _deviceId);
        } catch (_) {}
      }
      // A change made while these reads were out goes back on top of what
      // they returned. One whose push was answered meanwhile already handed
      // back a newer bag, which stays.
      if (_universalLandings == universalBefore) {
        _serverUniversal = serverUniversal;
        _universal = _withUnsent(userId, serverUniversal, isDevice: false);
      }
      if (_deviceLandings == deviceBefore) {
        _serverDevice = serverDevice;
        _device = _withUnsent(userId, serverDevice, isDevice: true);
      }
      _serverHydrated = true;
      await _saveBag(userId, isDevice: false);
      await _saveBag(userId, isDevice: true);
      await _inOrder(() => _drainPending(userId));
    } catch (e) {
      _serverHydrated = false;
    }
    return this;
  }

  Future<void> _drainPending(String userId) async {
    final stored = _cache.readPending(userId, _deviceId);
    if (stored.isEmpty) return;
    // Ids given at this read must be the ones the next read finds.
    if (stored.any((c) => c.storedWithoutId)) {
      await _cache.replacePending(userId, _deviceId, stored);
    }
    final queue = [
      for (final c in stored)
        if (!_sending.contains(c.id)) c,
    ];
    final lost = <String>{};
    final unsent = await drainSettingsQueue(
      queue,
      (PendingSettingsChange change) async {
        if (change.isDevice) {
          lost.addAll(
              (await _pushDevice(userId, change, change.changes)).lost);
          return;
        }
        await pushWithoutRefusedHealthPrefs(change.changes, (c) async {
          // Another id for the part sent without the refused values: the
          // whole change, sent again, must be refused and not answered.
          final rest = !identical(c, change.changes);
          lost.addAll((await _pushUniversal(userId, change, c,
                  answeredAs: rest ? '${change.id}/rest' : null))
              .lost);
        });
      },
    );
    if (unsent.length != queue.length) {
      final left = {for (final c in unsent) c.id};
      await _dropQueued(userId, {
        for (final c in queue)
          if (!left.contains(c.id)) c.id,
      });
    }
    if (lost.difference(_ownKeys).isNotEmpty &&
        _client.auth.currentUser?.id == userId) {
      queuedChangeNotKept.value = true;
    }
    // From the server's own copies, so a change refused here is gone and one
    // still waiting is applied once.
    final universal = _serverUniversal;
    final device = _serverDevice;
    if (universal != null) {
      _universal = _withUnsent(userId, universal, isDevice: false);
    }
    if (device != null) {
      _device = _withUnsent(userId, device, isDevice: true);
    }
    await _saveBag(userId, isDevice: false);
    await _saveBag(userId, isDevice: true);
  }

  /// Effective value for [key], falling back through device → universal →
  /// [fallback]. Caller narrows the dynamic via the usual Dart casts.
  T? effective<T>(String key, {T? fallback}) {
    if (_device.containsKey(key) && _device[key] != null) {
      return _device[key] as T?;
    }
    if (_universal.containsKey(key) && _universal[key] != null) {
      return _universal[key] as T?;
    }
    return fallback;
  }

  Map<String, dynamic> get universal => Map.unmodifiable(_universal);

  /// Whether a universal [key] missing here is known to be unset: the server's
  /// bag is held, or the saved copy came from it. That the server answered is
  /// not enough, since an answer can be set aside. A copy that holds nothing
  /// but the changes still queued never came from the server, so it cannot say
  /// what else is set.
  bool isUniversalKnown(String key) =>
      _universal[key] != null || _bagKnown(isDevice: false);

  /// [isUniversalKnown] for a key this device keeps its own value of.
  bool isDeviceKnown(String key) =>
      _device[key] != null || _bagKnown(isDevice: true);

  bool _bagKnown({required bool isDevice}) {
    if ((isDevice ? _serverDevice : _serverUniversal) != null) return true;
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return false;
    final saved = isDevice
        ? _cache.readDevice(userId, _deviceId)
        : _cache.readUniversal(userId);
    if (saved == null) return false;
    final queued = {
      for (final c in _cache.readPending(userId, _deviceId))
        if (c.isDevice == isDevice) ...c.changes.keys,
    };
    return queued.isEmpty || saved.keys.any((k) => !queued.contains(k));
  }

  /// Whether a change to universal [key] is saved on this device only: its
  /// push failed, or the app closed before it was answered, and it waits in
  /// the queue for the next successful [load]. A change still being sent, or
  /// waiting its turn to be, is in the queue too but is not counted, so a
  /// healthy save never reads as "on this phone only".
  bool isUniversalQueued(String key) => _isQueued(key, isDevice: false);

  /// [isUniversalQueued] for a key this device keeps its own value of.
  bool isDeviceQueued(String key) => _isQueued(key, isDevice: true);

  bool _isQueued(String key, {required bool isDevice}) {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return false;
    return _cache.readPending(userId, _deviceId).any((c) =>
        c.isDevice == isDevice &&
        c.changes.containsKey(key) &&
        !_sending.contains(c.id));
  }

  Future<void> _dropQueued(String userId, Set<String> ids) async {
    if (ids.isEmpty) return;
    final queue = _cache.readPending(userId, _deviceId);
    final kept = [
      for (final c in queue)
        if (!ids.contains(c.id)) c,
    ];
    if (kept.length != queue.length) {
      await _cache.replacePending(userId, _deviceId, kept);
    }
  }
  Map<String, dynamic> get device => Map.unmodifiable(_device);

  /// Merge [changes] into the universal bag and persist. Existing keys
  /// not in [changes] are preserved. Keys set to `null` in [changes]
  /// are removed from the bag (not stored as null).
  ///
  /// **Offline behaviour:** the change is always applied to the local
  /// in-memory map + cache so [effective] reflects the user's edit
  /// immediately. The server push is best-effort — on failure (network
  /// down, server returns 5xx, etc.) the change is queued to a pending
  /// list and replayed on the next successful [load].
  ///
  /// **A refusal is not queued.** When the server refuses the change (RLS, a
  /// CHECK, the health-data consent gate: [settingsWriteRejected]) it would
  /// refuse the identical replay too, so queueing it showed "Saved" over a
  /// change that never landed and was later dropped. The local write is undone
  /// and the error rethrown for the caller to tell the runner, as web's
  /// `pushOrQueue` does. On the replay a change refused for want of consent
  /// is pushed again without the consent-gated values
  /// ([pushWithoutRefusedHealthPrefs]), and one still refused is dropped
  /// rather than left to block the queue.
  ///
  /// **A change the server did not apply** (a newer one was made elsewhere)
  /// throws [SettingsNotAppliedException], with the server's value already in
  /// the bag.
  ///
  /// **Concurrency note:** the server push merges the delta in one
  /// statement (`merge_my_settings_in_order`), so a concurrent writer — another
  /// device, or this app's own time-zone sync — is never overwritten.
  /// Same RPC as `apps/web/src/lib/settings/settings.ts: updateUniversal`.
  Future<void> updateUniversal(Map<String, dynamic> changes) async {
    final userId = _requireUser();
    await _write(userId, _newChange(userId, changes, isDevice: false));
  }

  /// Merge [changes] into the device bag and persist. Same null, offline
  /// and refusal semantics as [updateUniversal].
  Future<void> updateDevice(Map<String, dynamic> changes) async {
    final userId = _requireUser();
    await _write(userId, _newChange(userId, changes, isDevice: true));
  }

  /// True when a change that waited in the queue was sent and the server kept
  /// something else for a key of it. Nobody is waiting on that send, so the
  /// shell says it once and puts this back to false.
  static final ValueNotifier<bool> queuedChangeNotKept = ValueNotifier(false);

  /// Written without the runner choosing it, so there is nothing to tell.
  static const Set<String> _ownKeys = {SettingsKeys.timeZone};

  /// The line every instance in this run of the app numbers its changes on.
  static ({String line, int n})? _line;

  /// A reading of a clock nobody can move, taken as each change is made. It
  /// stops while the phone sleeps, so the wall clock may gain on it
  /// innocently; nothing but a moved clock makes it lose.
  static final Stopwatch _steady = Stopwatch()..start();
  static final Map<String, int> _madeSteady = {};

  /// How much more time passed on this phone's clock than by the steady one
  /// since a moment.
  static int _gained(int wallUs, int steadyUs) =>
      _wallUs() - wallUs - (_steady.elapsedMicroseconds - steadyUs);

  /// Both clocks when the server last answered this instance.
  ({int wall, int steady})? _heardAt;

  SettingsOrderStore? get _orderStore {
    final cache = _cache;
    return cache is SettingsOrderStore ? cache as SettingsOrderStore : null;
  }

  PendingSettingsChange _newChange(String userId, Map<String, dynamic> changes,
      {required bool isDevice}) {
    final store = _orderStore;
    _clock.restore(store?.readClock(userId));
    final mine = _line;
    final held = store == null
        ? mine
        : store.readLine(userId, _deviceId);
    final on = held?.line ?? _newLine();
    final next = (
      line: on,
      n: max(held?.n ?? 0, mine?.line == on ? mine!.n : 0) + 1,
    );
    _line = next;
    if (store != null) {
      unawaited(
          store.writeLine(userId, _deviceId, next).catchError((Object e) {
        debugPrint('settings: a change number was not saved: '
            '${safeErrorLabel(e)}');
      }));
    }
    // A clock put back since the server was heard no longer differs from it by
    // what is known. One that gained is most often a phone that slept: what is
    // known is kept, and counts only if it still holds when the change is sent
    // ([_dated]; the server answers a send whose clock is off with its own).
    final heardAt = _heardAt;
    final putBack = heardAt != null &&
        _gained(heardAt.wall, heardAt.steady) < -SettingsClock.sameUs;
    final change = PendingSettingsChange(
      isDevice: isDevice,
      changes: changes,
      stamp: SettingsChangeStamp(
        line: next.line,
        n: next.n,
        ahead: putBack ? null : _clock.ahead,
        heard: putBack ? null : _clock.heard,
      ),
    );
    _madeSteady[change.id] = _steady.elapsedMicroseconds;
    return change;
  }

  /// A line the server knows further than this phone has counted: the phone was
  /// put back to an earlier state (a restored backup), so its next numbers read
  /// as old ones. It goes on counting under a new name, and a change made under
  /// the old one is then ordered by its time. Mirrors web's
  /// `stampAfterRestore`.
  static final Map<String, String> _renamed = {};

  Future<SettingsChangeStamp?> _stampAfterRestore(
      String userId, SettingsChangeStamp stamp, Object? known) async {
    final store = _orderStore;
    if (!_renamed.containsKey(stamp.line)) {
      final held = store?.readLine(userId, _deviceId);
      final mine = _line;
      final counted = [
        stamp.n,
        if (held?.line == stamp.line) held!.n,
        if (mine?.line == stamp.line) mine!.n,
      ].reduce(max);
      if (known is! num || known <= counted) return null;
      final line = _newLine();
      _renamed[stamp.line] = line;
      if (mine?.line == stamp.line) _line = (line: line, n: mine!.n);
      try {
        if (held?.line == stamp.line) {
          await store?.writeLine(userId, _deviceId, (line: line, n: held!.n));
        }
        final queue = _cache.readPending(userId, _deviceId);
        if (queue.any((c) => c.stamp?.line == stamp.line)) {
          await _cache.replacePending(userId, _deviceId, [
            for (final c in queue)
              c.stamp?.line == stamp.line ? c.onLine(line) : c,
          ]);
        }
      } catch (e) {
        debugPrint('settings: a new line was not saved: ${safeErrorLabel(e)}');
      }
    }
    return stamp.onLine(_renamed[stamp.line]!);
  }

  static String _newLine() =>
      Random().nextInt(1 << 32).toRadixString(36) +
      Random().nextInt(1 << 32).toRadixString(36);

  /// When [change] was made on the server's clock, and whether that is known.
  /// It is when the phone's clock was not moved between the making and now:
  /// the difference from the server's is what it was then, or this run of the
  /// app saw both moments and as much time passed by the steady clock.
  /// Otherwise it is a guess, no earlier than the last the server was heard
  /// before it. Mirrors web's `dated`.
  ({int madeUs, bool certain}) _dated(PendingSettingsChange change) {
    final at = change.madeAtUs;
    final ahead = _clock.ahead;
    if (at <= 0 || ahead == null) return (madeUs: 0, certain: false);
    final madeUs = _clock.at(at) ?? 0;
    final then = _madeSteady[change.id];
    final gain = then == null ? null : _gained(at, then);
    final stamp = change.stamp;
    final ahead0 = stamp?.ahead;
    final certain = gain != null && gain <= SettingsClock.sameUs
        ? gain >= -SettingsClock.sameUs
        : ahead0 != null && (ahead0 - ahead).abs() <= SettingsClock.sameUs;
    return (
      madeUs: certain ? madeUs : max(madeUs, stamp?.heard ?? 0),
      certain: certain,
    );
  }

  /// A bag built on nothing but this phone's changes is not saved: read back,
  /// it would pass for the account's. Its changes are in the queue.
  Future<void> _saveBag(String userId, {required bool isDevice}) async {
    if (isDevice) {
      if (_serverDevice == null &&
          _cache.readDevice(userId, _deviceId) == null) {
        return;
      }
      await _cache.writeDevice(userId, _deviceId, _device);
    } else {
      if (_serverUniversal == null && _cache.readUniversal(userId) == null) {
        return;
      }
      await _cache.writeUniversal(userId, _universal);
    }
  }

  /// The change shows locally at once and is written to the queue before it
  /// is sent, so one that is still waiting its turn when the app is killed is
  /// replayed by the next [load] instead of being lost to the server's bag.
  /// Its push waits for every earlier one ([_inOrder]). When it lands it
  /// leaves the queue and replaces what the entries ahead of it held for the
  /// same keys ([withoutSupersededSettings]); when it fails it stays where it
  /// is, behind everything older; when it is refused it leaves the queue.
  Future<void> _write(String userId, PendingSettingsChange change) async {
    final isDevice = change.isDevice;
    final base = isDevice ? _device : _universal;
    final local = applyPrefsChanges(base, change.changes);
    if (isDevice) {
      _device = local;
    } else {
      _universal = local;
    }
    _unsettled.add(change);
    _sending.add(change.id);
    try {
      // All three start before the first await, so the change takes its
      // place in the queue and in the send order at the call, not when a
      // local save happens to finish.
      final ahead = _cache.appendPending(userId, _deviceId, change);
      await Future.wait([
        _saveBag(userId, isDevice: isDevice),
        _inOrder(() async {
          try {
            await ahead;
          } catch (e) {
            debugPrint('settings: a change could not be queued before it was '
                'sent: ${safeErrorLabel(e)}');
          }
          await _pushWrite(userId, change, base);
        }),
      ]);
    } finally {
      _unsettled.remove(change);
      _sending.remove(change.id);
    }
  }

  Future<void> _pushWrite(
    String userId,
    PendingSettingsChange change,
    Map<String, dynamic> base,
  ) async {
    final isDevice = change.isDevice;
    final ({bool stamped, List<String> lost}) answer;
    try {
      answer = isDevice
          ? await _pushDevice(userId, change, change.changes)
          : await _pushUniversal(userId, change, change.changes);
    } catch (e) {
      _sending.remove(change.id);
      if (!settingsWriteRejected(e)) {
        _unsettled.remove(change);
        return;
      }
      _unsettled.remove(change);
      await _dropQueued(userId, {change.id});
      final server = isDevice ? _serverDevice : _serverUniversal;
      // With no answer from the server yet, the bag from before this change
      // stands in for it; changes made since are still waiting and go back on.
      final undone = _withUnsent(userId, server ?? base, isDevice: isDevice);
      if (isDevice) {
        _device = undone;
      } else {
        _universal = undone;
      }
      await _saveBag(userId, isDevice: isDevice);
      rethrow;
    }
    _unsettled.remove(change);
    _sending.remove(change.id);
    final queue = _cache.readPending(userId, _deviceId);
    final at = queue.indexWhere((c) => c.id == change.id);
    // Everything ahead of this change in the queue was made before it.
    final older = at == -1
        ? [
            for (final c in queue)
              if (!_sending.contains(c.id)) c,
          ]
        : queue.sublist(0, at);
    final newer = at == -1
        ? [
            for (final c in queue)
              if (_sending.contains(c.id)) c,
          ]
        : queue.sublist(at + 1);
    final kept = withoutSupersededSettings(older,
        isDevice: isDevice,
        stored: change.changes,
        by: change);
    if (at != -1 || !identical(kept, older)) {
      await _cache.replacePending(userId, _deviceId, [...kept, ...newer]);
    }
    if (!answer.stamped) return;
    if (isDevice) {
      _device = _withUnsent(userId, _device, isDevice: true);
    } else {
      _universal = _withUnsent(userId, _universal, isDevice: false);
    }
    await _saveBag(userId, isDevice: isDevice);
    if (answer.lost.isNotEmpty) throw SettingsNotAppliedException(answer.lost);
  }

  final SettingsClock _clock = SettingsClock();

  /// How many times one send may be answered "your clock is wrong" before it
  /// is left queued for a later [load].
  static const int _clockTries = 3;

  /// How long a send may spend on reading the clock again when the answers
  /// are slow.
  static const Duration _clockReadLimit = Duration(seconds: 4);

  /// Every request acts on whoever is signed in when it leaves, so one for
  /// another account than the change's is not made: the change stays queued
  /// for its owner.
  void _requireOwner(String userId) {
    if (_client.auth.currentUser?.id != userId) {
      throw StateError('settings_account_changed');
    }
  }

  void _hear(Object? clockUs, int sentUs) {
    final received = _wallUs();
    _clock.hear(clockUs, sentUs, received);
    _heardAt = (wall: received, steady: _steady.elapsedMicroseconds);
  }

  /// Reads the server's clock until it is known closely, or the time for that
  /// is up.
  Future<void> _readClock(String userId) async {
    final spent = Stopwatch()..start();
    for (var reads = 0;
        reads < _clockTries && _clock.wide && spent.elapsed < _clockReadLimit;
        reads++) {
      _requireOwner(userId);
      final asked = _wallUs();
      try {
        _hear(await _client.rpc<Object?>('settings_clock_us'), asked);
      } on PostgrestException catch (e) {
        if (_clock.ahead != null) return;
        throw SettingsNotSentException(e);
      }
    }
  }

  /// One merge, dated by the server's clock (decisions § 3695). A change the
  /// server already holds a newer value for is not applied there, and the
  /// answer names its keys as lost. An answer without a bag means our
  /// idea of the clock was off and nothing was applied: the answer corrects it
  /// and the send is made again. Mirrors web's `mergeInOrder`.
  Future<({Object? prefs, List<String> lost})> _mergeInOrder(
    String userId,
    PendingSettingsChange change,
    Map<String, dynamic> changes,
    Future<Object?> Function(Map<String, dynamic> params) merge, {
    String? answeredAs,
  }) async {
    final store = _orderStore;
    final whole = answeredAs ?? change.id;
    var id = whole;
    var stamp = change.stamp;
    var asked = changes;
    var kept = const <String>[];
    _clock.restore(store?.readClock(userId));
    for (var tries = 1; tries <= _clockTries; tries++) {
      await _readClock(userId);
      _requireOwner(userId);
      final sent = _wallUs();
      final sentUs = _clock.at(sent);
      if (sentUs == null) break;
      final made = _dated(change);
      final answer = await merge({
        'p_changes': asked,
        'p_change_id': id,
        'p_made_us': made.madeUs,
        'p_sent_us': sentUs,
        'p_certain': made.certain,
        if (stamp != null) ...{'p_line': stamp.line, 'p_n': stamp.n},
      });
      if (answer is! Map) continue;
      _hear(answer['clock_us'], sent);
      final known = _clock.state;
      if (known != null) {
        try {
          await store?.writeClock(userId, known);
        } catch (e) {
          debugPrint('settings: the clock was not saved: ${safeErrorLabel(e)}');
        }
      }
      if (answer.containsKey('prefs')) {
        final refused = answer['not_applied'];
        final lost = [
          if (refused is List)
            for (final key in refused) key.toString(),
        ];
        // Zones are not ordered by number, so another line changes nothing.
        final again = {
          for (final key in lost)
            if (key != zonesKey && asked.containsKey(key)) key: asked[key],
        };
        final moved = stamp != null && again.isNotEmpty && id == whole
            ? await _stampAfterRestore(userId, stamp, answer['line_n'])
            : null;
        if (moved == null) {
          return (prefs: answer['prefs'] as Object?, lost: [...kept, ...lost]);
        }
        kept = [
          for (final key in lost)
            if (!again.containsKey(key)) key,
        ];
        asked = again;
        stamp = moved;
        id = '$whole/line';
        tries = 0;
      }
    }
    // Nothing was stored, and nothing is wrong with the change: it stays
    // queued.
    throw StateError('settings_clock_unread');
  }

  /// The merge runs server-side in one statement
  /// (`merge_my_settings_in_order`, issue #1212). A read-merge-write here
  /// lost updates: two writers in flight each read the bag before the other's write landed, and the
  /// later write put the earlier one's key back. The RPC is also an upsert,
  /// so a missing client-provisioned row is created rather than 0-row
  /// no-op'd (#234). A null value in [changes] removes the key.
  Future<({bool stamped, List<String> lost})> _pushUniversal(String userId,
      PendingSettingsChange change, Map<String, dynamic> changes,
      {String? answeredAs}) async {
    final answer = await _mergeInOrder(
      userId,
      change,
      changes,
      (params) => _client.rpc<Object?>('merge_my_settings_in_order',
          params: params),
      answeredAs: answeredAs,
    );
    final merged = answer.prefs;
    // Stamp with the server's union so this device picks up the other
    // writers' keys, not just its own delta.
    _universalLandings++;
    if (merged is! Map) return (stamped: false, lost: const <String>[]);
    _universal = _asMap(merged);
    _serverUniversal = _universal;
    await _cache.writeUniversal(userId, _universal);
    return (stamped: true, lost: answer.lost);
  }

  /// Same atomic merge as [_pushUniversal]; the insert arm needs platform
  /// (NOT NULL) + label, matching the load() provision row.
  Future<({bool stamped, List<String> lost})> _pushDevice(String userId,
      PendingSettingsChange change, Map<String, dynamic> changes) async {
    final answer = await _mergeInOrder(
      userId,
      change,
      changes,
      (params) => _client.rpc<Object?>(
        'merge_my_device_settings_in_order',
        params: <String, dynamic>{
          'p_device_id': _deviceId,
          'p_platform': _platform,
          'p_label': _label,
          ...params,
        },
      ),
    );
    _deviceLandings++;
    final merged = answer.prefs;
    if (merged is! Map) return (stamped: false, lost: const <String>[]);
    _device = _asMap(merged);
    _serverDevice = _device;
    await _cache.writeDevice(userId, _deviceId, _device);
    return (stamped: true, lost: answer.lost);
  }

  String _requireUser() {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) throw Exception('Not authenticated');
    return userId;
  }

  static Map<String, dynamic> _asMap(dynamic v) {
    if (v is Map<String, dynamic>) return Map<String, dynamic>.from(v);
    if (v is Map) return v.map((k, val) => MapEntry(k.toString(), val));
    return <String, dynamic>{};
  }

  /// Pure helper: apply [changes] on top of [base], returning a fresh
  /// map. Keys with null values in [changes] are removed from the
  /// result (not stored as null). Keys not in [changes] are preserved
  /// from [base]. Lifted to a `@visibleForTesting` static so the
  /// merge semantics — the load-bearing part of the read-merge-write
  /// concurrency fix — can be unit-tested without standing up
  /// Supabase.
  ///
  /// Mirrors the merge loop in `apps/web/src/lib/settings/settings.ts:
  /// updateUniversal` / `updateDevice`. Subtle difference vs the
  /// JS version: Dart maps don't have a JS-style `undefined`, so the
  /// "delete key" trigger is purely `value == null`. JS treats both
  /// `null` and `undefined` as delete-triggers; the resulting bag
  /// shape is identical.
  ///
  /// [SettingsKeys.runGoals] is the one key merged a level down, goal by goal
  /// under the same rule, and `new_weekly_goal` is applied last, as
  /// `merge_my_settings` does (decisions § 3112).
  static Map<String, dynamic> applyPrefsChanges(
    Map<String, dynamic> base,
    Map<String, dynamic> changes,
  ) {
    var merged = Map<String, dynamic>.from(base);
    for (final entry in changes.entries) {
      final value = entry.value;
      if (entry.key == SettingsKeys.newWeeklyGoal ||
          entry.key == zonesFromKey) {
        continue;
      }
      if (entry.key == zonesKey && changes[zonesFromKey] is List) {
        merged[zonesKey] =
            zonesChanged(merged[zonesKey], changes[zonesFromKey], value);
      } else if (value == null) {
        merged.remove(entry.key);
      } else if (entry.key == SettingsKeys.runGoals && value is Map) {
        final held = _asMap(merged[entry.key]);
        for (final goal in value.entries) {
          if (goal.value == null) {
            held.remove(goal.key);
          } else {
            held[goal.key.toString()] = goal.value;
          }
        }
        merged[entry.key] = held;
      } else {
        merged[entry.key] = value;
      }
    }
    if (changes.containsKey(SettingsKeys.newWeeklyGoal)) {
      merged = applyNewWeeklyGoal(merged, changes[SettingsKeys.newWeeklyGoal]);
    }
    return merged;
  }

  /// `new_weekly_goal` over [bag], as `private.apply_new_weekly_goal` does it.
  /// Mirrors web's `applyNewWeeklyGoal`.
  static Map<String, dynamic> applyNewWeeklyGoal(
    Map<String, dynamic> bag,
    Object? claim,
  ) {
    if (claim is! Map) return bag;
    final id = claim['id'];
    final distance = claim['distance_m'];
    final entry = claim['entry'];
    if (id is! String || distance is! num || !(distance > 0) || entry is! Map) {
      return bag;
    }
    final extras = claim['extras'] is Map ? claim['extras'] as Map : null;
    final goals = _asMap(bag[SettingsKeys.runGoals]);
    final figure = bag[SettingsKeys.weeklyMileageGoalMetres];
    if (!(figure is num && figure > 0)) {
      final movedId = claim['moved_id'];
      final weekly = goals['weekly'];
      if (weekly is Map && movedId is String) goals[movedId] = weekly;
      goals
        ..remove(id)
        ..remove('weekly');
      if (extras != null) goals['weekly'] = extras;
      return {
        ...bag,
        SettingsKeys.weeklyMileageGoalMetres: distance.round(),
        SettingsKeys.runGoals: goals,
      };
    }
    if (claim['if_taken'] == 'drop') {
      if (extras == null || goals.containsKey('weekly')) return bag;
      return {
        ...bag,
        SettingsKeys.runGoals: {...goals, 'weekly': extras},
      };
    }
    return {
      ...bag,
      SettingsKeys.runGoals: {...goals, id: entry},
    };
  }
}
