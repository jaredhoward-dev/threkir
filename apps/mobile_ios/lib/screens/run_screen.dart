import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:core_models/core_models.dart'
    show
        ActivityType,
        DistanceUnit,
        PlanWorkoutRow,
        RunElevationGainAccumulator;
import 'package:flutter/foundation.dart'
    show
        TargetPlatform,
        ValueListenable,
        defaultTargetPlatform,
        kDebugMode,
        listEquals,
        visibleForTesting;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppButtonStyles, AppInsets, AppMenuRow, AppSpace;
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:geolocator/geolocator.dart' hide ActivityType;
import 'package:pedometer/pedometer.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:run_recorder/run_recorder.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppMotion,
        AppRadius,
        AppSemanticColors,
        FirstThatFits,
        SheetScaffold,
        StatTile,
        StatusPill,
        ListCard,
        MapOverlayChip,
        MapUnderPanel,
        ReportSize,
        motionDuration;
import 'package:uuid/uuid.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../health_consent_gate.dart';
import '../mascot.dart';
import '../widgets/grisnir_moments.dart';
import '../auth_change_aware.dart';
import '../auth_error.dart';
import '../audio_cues.dart';
import '../backend_timeout.dart';
import '../barometer_bridge.dart';
import '../battery_reader.dart';
import '../ble_heart_rate.dart';
import '../ble_readiness_labels.dart';
import '../ble_treadmill.dart';
import '../course_timing_note.dart';
import '../course_walk_left.dart';
import '../dev_auto_login.dart' show isLocalSupabaseUrl;
import '../glance_courses.dart' show GlanceCourseSource;
import '../gnss_location_bridge.dart';
import '../double_tap_gate.dart';
import '../embedded_bests.dart';
import '../goal_time.dart';
import '../guided_runs.dart';
import '../health_connect_exporter.dart';
import '../activity_type_labels.dart';
import '../fitness_surface_requests.dart';
import '../screen_names.dart';
import '../training.dart' show workoutKindFromDb;
import '../training_labels.dart' show workoutKindLabel;
import '../hold_to_stop_hint.dart';
import '../hr_prescription_gate.dart';
import '../workout_target_label.dart';
import '../in_progress_recovery.dart'
    show
        finishedFromPartial,
        inProgressStats,
        keepPartialFor,
        keepSetAsideRecordings;
import '../l10n/gen/app_localizations.dart';
import '../l10n/list_format.dart';
import '../local_route_store.dart';
import '../local_run_store.dart';
import '../live_broadcaster.dart';
import '../live_hub_client.dart';
import '../live_publish_point.dart';
import '../main.dart' show pendingArmGuidedRun, pendingStartWorkout;
import '../cutoff_plan.dart';
import '../live_cutoff_eta.dart';
import '../off_route_flag.dart';
import '../preferences.dart';
import '../pre_run_status.dart'
    show
        PlatformPreRunProbe,
        PreRunExtra,
        PreRunProbe,
        requestActivityForStepDistance;
import '../privacy.dart';
import '../off_route_alert.dart';
import '../orphaned_recording.dart';
import '../line_calibration.dart' show LineCalibrationCapture;
import '../race_controller.dart';
import '../race_finish.dart';
import '../widgets/race_banner.dart';
import '../reactive_ble_watch_transport.dart';
import '../review_prompt.dart';
import '../race_phases.dart';
import '../roadbook.dart';
import '../route_geometry.dart';
import '../route_markers.dart' show kindSpec, parseTarget;
import '../run_route_request.dart';
import '../run_stop_dock.dart';
import '../safety_live_audience.dart';
import '../streamer_overlay.dart';
import '../safety_nudge.dart';
import '../settings_sync.dart';
import '../sign_out.dart' show liveShareEnders;
import '../calories.dart' show estimateRunCalories;
import '../viewer_gender.dart';
import '../sim_watch_link.dart' show maybeDevBackendUrl;
import '../sim_watch_sync.dart' show WatchBleTransport, WatchSyncClient;
import '../route_voice.dart';
import '../turn_guide.dart' show kAtTurnM;
import '../route_progress_text.dart';
import '../typed_decimal.dart';
import '../watch_park_courses.dart' show WatchParkCourses;
import 'park_courses_screen.dart' show loadParkCourseRoute;
import 'public_route_screen.dart' show publicRouteStartTarget;
import '../watch_settings.dart';
import '../web_base_url.dart';
import '../widgets/idle_setup_chip.dart';
import '../widgets/pre_run_status.dart';
import '../widgets/race_strategy_sheet.dart';
import '../widgets/cutoff_card.dart';
import '../widgets/course_loaded_note.dart';
import '../widgets/course_timing_cue.dart';
import '../widgets/finished_course_claims.dart';
import '../gate_crossing.dart' show Gate, gateUsable;
import '../live_course_timing.dart';
import '../event_course_run_offer.dart'
    show
        eventCourseOfferedOnIdleRun,
        GoingCourseRuns,
        eventCourseRunAfter,
        eventCourseRunIdleLead;
import '../nearby_courses.dart'
    show
        GroupRunCourse,
        GroupRunCourseRead,
        NearbyCourseRead,
        readNearbyCourses;
import '../walk_in.dart' show DirectionsEnd;
import '../long_course_rate.dart';
import '../widgets/route_picker_sheet.dart';
import '../live_activity_bridge.dart';
import '../lock_screen_route.dart';
import '../lock_screen_step.dart';
import '../run_notification_bridge.dart';
import '../run_haptics_bridge.dart';
import '../step_haptics.dart';
import '../run_stats.dart';
import '../share_sheet.dart';
import '../social_service.dart';
import '../plan_workout_steps.dart';
import '../training.dart' show isWorkoutCompleted, toIsoDate;
import '../training_service.dart';
import '../fab_clearance.dart';
import '../widgets/collapsible_panel.dart';
import '../widgets/countdown_route_card.dart';
import '../widgets/followed_route_sheet.dart';
import '../widgets/ghost_pacer.dart';
import '../widgets/live_run_map.dart';
import '../widgets/next_turn_pill.dart';
import '../widgets/run_side_panel.dart';
import '../widgets/expected_return_dialog.dart';
import '../widgets/live_share_indicator.dart';
import '../widgets/streamer_overlay_sheet.dart';
import '../widgets/loaded_workout_card.dart';
import '../widgets/race_stop_sheet.dart';
import '../widgets/safety_nudge_banner.dart';
import '../widgets/top_banner.dart';
import '../widgets/workout_execution_band.dart';
import 'explore_screen.dart';
import '../widgets/activity_chips.dart';
import '../widgets/confirm_destructive.dart';
import '../widgets/destructive_alert_dialog.dart';

/// Whether the recording view should darken the live map's tiles to save
/// battery (issue #271), leaving the route, track, dot and controls bright.
/// Only while actually recording (not during the countdown, which paints its
/// own scrim) and only when the wakelock is holding the screen on — with the
/// display already free to sleep there is nothing to dim.
bool shouldDimRecordingMap({
  required bool isCountdown,
  required bool keepScreenOn,
  required bool dimWhileRecording,
}) =>
    !isCountdown && keepScreenOn && dimWhileRecording;

/// Broadcasts whether a run is actively recording so the nav shell
/// (`home_screen.dart`) can lock the bottom-nav swipe gesture mid-run — an
/// accidental swipe off the recording surface is disorienting and risky
/// (issue #490). Deliberate bottom-nav taps still navigate (they drive the
/// page controller directly, which a locked swipe physics doesn't block);
/// only the drag gesture is suppressed. Defaults to false and is reset to
/// false on tear-down, so a missed update leaves the nav swipeable
/// (fail-open — the lock is a safety nicety, never a core guarantee).
final ValueNotifier<bool> runRecordingActive = ValueNotifier<bool>(false);

/// Whether the Run page is showing a finished run's summary rather than its
/// start surface, so the shell does not count a runner looking at their last
/// run as already on the start screen ([RunSummaryDismissRequests]).
final ValueNotifier<bool> runSummaryShowing = ValueNotifier<bool>(false);

/// Whether the Run page shows its start screen, so the shell's docked centre
/// button can be the recorder's Start there ([RunStartRequests]). True by
/// default and on tear-down: a recorder is built idle, and a tap the recorder
/// cannot honour is dropped by it rather than starting anything.
final ValueNotifier<bool> runIdleShowing = ValueNotifier<bool>(true);

/// Whether the recorder is counting down to a start, so the docked centre
/// button cancels it rather than offering a second Start.
final ValueNotifier<bool> runCountdownShowing = ValueNotifier<bool>(false);

/// Whether a start is under way but its countdown has not begun: the
/// location question (and a planned workout still loading) sits between
/// the tap and the 3-2-1. The Run page
/// still shows its start screen then, so the shell's docked Start reads this
/// to say the start is pending rather than offering a second one.
final ValueNotifier<bool> runStartPending = ValueNotifier<bool>(false);

/// Whether a process-killed run recovered at cold start still waits on the
/// runner's Resume / Finish / Discard. Set before the first frame by the app
/// when a resumable partial is found, since the Run page may not be built yet,
/// and cleared once the prompt is answered.
final ValueNotifier<bool> runResumePending = ValueNotifier<bool>(false);

/// Whether any part of a run is on screen or owed: a start under way, the
/// countdown, the recording, its summary, or a recovered run awaiting its
/// prompt. What must never be covered by an app-level page such as the
/// required-update page (decisions § 2874).
final ValueListenable<bool> runSessionBusy = _RunSessionBusy([
  runStartPending,
  runCountdownShowing,
  runRecordingActive,
  runSummaryShowing,
  runResumePending,
]);

class _RunSessionBusy extends ChangeNotifier implements ValueListenable<bool> {
  final List<ValueListenable<bool>> _parts;
  bool _last = false;

  _RunSessionBusy(this._parts) {
    for (final part in _parts) {
      part.addListener(_changed);
    }
    orphanedRecording.addListener(_changed);
    _last = value;
  }

  @override
  bool get value =>
      _parts.any((p) => p.value) || orphanedRecording.value != null;

  void _changed() {
    final now = value;
    if (now == _last) return;
    _last = now;
    notifyListeners();
  }
}

/// How far the live pace may sit from the target before the pace cue speaks.
/// Held against both watches by `scripts/check_shared_constants.mjs`
/// (decisions § 1716): a ~200 m look-back moves by ~15 s/km on GNSS noise
/// alone, so a tighter gate speaks on jitter rather than on the runner.
const int kPaceAlertDriftSecPerKm = 30;

/// The quiet interval after a pace cue before another may speak.
const int kPaceAlertRateLimitSeconds = 30;

/// Diameter of the idle Start circle for an idle view [height] tall.
///
/// 140 is the designed size; on a short viewport (landscape, split screen)
/// the circle gives way so the pinned Start never takes the whole view from
/// the cards above it, and it never drops below a size that still reads as
/// the primary control.
double idleStartButtonSize(double height) {
  if (!height.isFinite) return 140;
  return (height * 0.28).clamp(96.0, 140.0);
}

/// Height of the fade above the idle Start, where the cards scrolling behind
/// it dissolve into the page instead of ending on a hard edge.
const double kIdleStartFadeHeight = 32;

/// Height of the area the idle Start floats in over the scrolling cards, for
/// a Start circle [buttonSize] across above a docked bar [dockInset] tall.
/// The scroll is padded by at least this much so its last card can scroll
/// wholly clear of Start.
double idleStartAreaHeight(double buttonSize, double dockInset) =>
    kIdleStartFadeHeight + buttonSize + 16 + dockInset;

/// The backing behind the countdown's "Tap to cancel", over the 0.45 black
/// scrim: white on it is 11.71:1 over a white basemap (the old 0.7-alpha
/// white straight on the scrim was 2.46:1).
@visibleForTesting
const Color kCountdownHintBacking = Color(0x99000000);

/// A followed route's park course as the Run page holds it, from the course
/// row the page reads when the route is chosen: what times it, and what the
/// course card and the map show before Start. Null when the course cannot be
/// timed live. Each part the card or the map alone reads is L4: a throw
/// there costs that part, never the timing geometry.
FollowedCourse? followedCourseOf(cm.ParkCourseListing listing) {
  final geometry = liveCourseGeometry(listing);
  if (geometry == null) return null;
  final course = listing.course;
  List<({double lat, double lng})>? walkIn;
  try {
    walkIn = followedCourseWalk(course);
  } catch (e) {
    debugPrint('course walk read failed: $e');
  }
  ({({double lat, double lng}) to, DirectionsEnd end})? directions;
  try {
    directions = followedCourseDirections(course, geometry);
  } catch (e) {
    debugPrint('course directions read failed: $e');
  }
  var hasTurn = false;
  try {
    hasTurn = followedCourseHasTurn(course, geometry);
  } catch (e) {
    debugPrint('course turn read failed: $e');
  }
  return FollowedCourse(
    geometry: geometry,
    walkIn: walkIn,
    directions: directions,
    hasTurn: hasTurn,
    laps: course.laps,
    courseId: course.id,
    name: course.shortName ?? listing.segment.name,
  );
}

/// Reads [routeId]'s park course as the Run page holds it: from [lookup]
/// when the page was given one, else the course row [fetchListing] returns,
/// assembled by [followedCourseOf]. Null when the route is no course's, the
/// course cannot be timed live, or there is nothing to read with. A failed
/// read throws, for the caller's own L4 catch.
Future<FollowedCourse?> readFollowedCourse(
  String routeId, {
  Future<FollowedCourse?> Function(String routeId)? lookup,
  Future<cm.ParkCourseListing?> Function(String routeId)? fetchListing,
}) async {
  if (lookup != null) return lookup(routeId);
  if (fetchListing == null) return null;
  final listing = await fetchListing(routeId);
  return listing == null ? null : followedCourseOf(listing);
}

/// Main run recording screen with GPS tracking, live stats, sync, audio cues,
/// auto-pause, countdown, and optional route following.
class RunScreen extends StatefulWidget {
  final ApiClient? apiClient;
  final LocalRunStore runStore;
  final LocalRouteStore routeStore;
  final Preferences preferences;
  final AudioCues audioCues;
  final SocialService social;
  final RaceController? raceController;
  final TrainingService training;
  final BleHeartRate heartRate;
  final BleTreadmill treadmill;

  /// The route followed from the first frame. The shell hands a route over
  /// with [runRouteRequests] instead, because this page outlives many runs.
  final cm.Route? initialRoute;
  /// Source of the user's privacy zones for the live-broadcast path.
  /// Wired by the host (HomeScreen → SettingsSyncService.effective) so
  /// the LiveBroadcaster can drop in-zone pings client-side before
  /// they leave the device. Without this, the Go-hub transport leaks
  /// in-zone pings to anonymous spectators — the Supabase trigger
  /// only protects the legacy path. See decisions §33.
  final SettingsSyncService? settingsSync;
  /// Pre-loaded planned workout. When set, the run starts in
  /// "structured workout" mode — the [WorkoutExecutionBand] mounts and
  /// `_finishRun` writes `plan_workout_id` + `workout_step_results` +
  /// `workout_adherence` to `runs.metadata`.
  final PlanWorkoutRow? initialWorkout;

  /// Backend URL the custom-watch guided-run arm is gated on. The watch is
  /// research-tier with no hardware in anyone's hands ([decisions.md § 71]),
  /// so the push only runs against a loopback backend — the same rail the
  /// route-detail course push and the Sim Watch link use. Production reads
  /// dotenv; tests pass a URL to drive either side of the gate.
  final String? devBackendUrl;

  /// Injectable BLE transport for that push. Defaults to the production
  /// `flutter_reactive_ble` client; tests pass a fake so the arm is exercised
  /// with no radio attached.
  final WatchBleTransport Function()? watchTransportFactory;

  /// An in-progress partial recovered at cold start whose process was killed
  /// mid-run. When set, RunScreen prompts the user to Resume (re-hydrate the
  /// recorder and continue the SAME run), Finish (finalize into a completed
  /// run), or Discard it. Resume is the primary path — it's the fix for a
  /// multi-day effort being split into two disjoint runs by a process kill.
  final cm.Run? initialResumablePartial;

  /// Whether the shell is showing this page. The page is kept alive behind
  /// the others, so coming back to it re-reads the plan card: a run matched
  /// on another device or the web would otherwise stay "to do" here.
  final ValueListenable<bool>? shown;

  /// The platform calls behind the idle page's GPS and permission status.
  @visibleForTesting
  final PreRunProbe preRunProbe;

  /// The live broadcaster's throttle clock. Tests advance it instead of
  /// sleeping out the real 5 s ping window.
  @visibleForTesting
  final DateTime Function()? liveClock;

  /// Reads the park course a followed route belongs to, for live course
  /// timing (#1446). Defaults to [ApiClient.fetchParkCourseForRoute]; tests
  /// hand a course in without a backend.
  @visibleForTesting
  final Future<FollowedCourse?> Function(String routeId)? liveCourseLookup;

  /// Opens directions from the course card in the maps app. Defaults to the
  /// platform's launcher; tests read the link instead.
  @visibleForTesting
  final Future<bool> Function(Uri uri)? courseDirectionsLaunch;

  /// Reads the park courses whose start is near ([lat], [lng]) for a run
  /// that chose no course, to follow in silence (#1661). Defaults to
  /// [readNearbyCourses], the read the idle page's course chip makes; tests
  /// hand candidates in without a backend.
  @visibleForTesting
  final Future<List<LiveCourseCandidate>> Function(double lat, double lng)?
      liveCourseNearbyLookup;

  /// Builds the run's recorder. Defaults to the platform's [RunRecorder];
  /// tests hand in one that records what the screen asks of it.
  @visibleForTesting
  final RunRecorder Function()? recorderFactory;

  /// Asks for a store rating from the summary's Done. Defaults to
  /// [appReviewPrompter]; tests hand in one with no store behind it.
  @visibleForTesting
  final ReviewPrompter? reviewPrompter;

  const RunScreen({
    super.key,
    this.apiClient,
    this.liveClock,
    required this.runStore,
    required this.routeStore,
    required this.preferences,
    required this.audioCues,
    this.settingsSync,
    required this.social,
    this.raceController,
    required this.training,
    required this.heartRate,
    required this.treadmill,
    this.initialRoute,
    this.initialWorkout,
    this.devBackendUrl,
    this.watchTransportFactory,
    this.initialResumablePartial,
    this.shown,
    this.preRunProbe = const PlatformPreRunProbe(),
    this.liveCourseLookup,
    this.courseDirectionsLaunch,
    this.liveCourseNearbyLookup,
    this.recorderFactory,
    this.reviewPrompter,
  });

  @override
  State<RunScreen> createState() => _RunScreenState();
}

enum _ScreenState { idle, countdown, recording, paused, finished }

/// The user's choice at the cold-start resume prompt for a process-killed
/// partial: continue the same run, finalize it as-is, or drop it.
enum _ResumeChoice { resume, finish, discard }

enum _GpsStartBlock { servicesOff, permissionNeeded, permissionDenied }

enum _NoGpsStartChoice { openSettings, timeOnly }

class _RunScreenState extends State<RunScreen>
    with WidgetsBindingObserver, AuthChangeAware {
  _ScreenState _state = _ScreenState.idle;

  /// Single write path for [_state] so the cross-widget [runRecordingActive]
  /// signal can't drift from the screen's real state. A manual mid-session
  /// pause keeps [_state] at `recording` (it's tracked via `_manualPaused`),
  /// so the swipe lock stays on through a pause — the run isn't finished.
  void _setScreenState(_ScreenState next) {
    _state = next;
    runRecordingActive.value = next == _ScreenState.recording;
    runSummaryShowing.value = next == _ScreenState.finished;
    runIdleShowing.value = next == _ScreenState.idle;
    runCountdownShowing.value = next == _ScreenState.countdown;
  }

  /// Puts the cross-widget run signals back to "no run on screen". Called
  /// from [dispose], which runs while the framework finalises the tree:
  /// setting them then rebuilds the shell's listeners (HomeScreen's
  /// `ValueListenableBuilder` on [runRecordingActive]) with the tree locked,
  /// a "setState() called when widget tree was locked" assertion in a debug
  /// build (the iOS store capture popping a Run screen it pushed). So inside
  /// a frame they are set once the frame ends, still before anything can
  /// read them.
  void _releaseShellSignals() {
    void release() {
      runRecordingActive.value = false;
      runSummaryShowing.value = false;
      runIdleShowing.value = true;
      runCountdownShowing.value = false;
      runStartPending.value = false;
    }

    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      binding.addPostFrameCallback((_) => release());
    } else {
      release();
    }
  }

  RunRecorder? _recorder;
  StreamSubscription<RunSnapshot>? _snapshotSub;

  // Heart-rate samples collected during a run via the paired BLE chest
  // strap (if any). Averaged on stop and written into `metadata.avg_bpm`.
  // Empty list + null avg when no strap is paired, which is fine —
  // metadata just omits the key.
  StreamSubscription<int>? _hrSub;
  // Auto-reconnect status of the BLE strap so a mid-run drop is disclosed
  // rather than the BPM readout silently flat-lining. Persona android #13.
  StreamSubscription<BleHrStatus>? _hrStatusSub;
  BleHrStatus _hrStatus = BleHrStatus.disconnected;
  final List<int> _bpmSamples = [];
  int? _currentBpm;

  // Treadmill (FTMS belt) live-mode toggle. Opt-in L4 distance-source
  // override: when on, belt samples drive the recorder's headline distance
  // via setTreadmillSample; when off the GPS/pedometer path is authoritative.
  // The belt link is the same app-owned singleton paired in Settings, so a
  // belt failure can never disturb the L0 clock / L1 distance path.
  StreamSubscription<TreadmillSample>? _treadmillSub;
  StreamSubscription<BleTreadmillStatus>? _treadmillStatusSub;
  bool _treadmillMode = false;

  // A belt fed distance at some point this run, so the GPS line no longer
  // spans it and averages fall back to the clock.
  bool _treadmillUsed = false;
  bool _treadmillPaired = false;

  // The runner said on the idle page that the next run is indoors. Held
  // from that tap to the end of the run it starts.
  bool _indoorArmed = false;

  // When an idle-page fix button was last tapped. The app leaving the
  // screen within [_idleFixTripWindow] of it is that button's settings trip.
  DateTime? _idleFixActionAt;
  static const Duration _idleFixTripWindow = Duration(seconds: 5);
  BleTreadmillStatus _treadmillStatus = BleTreadmillStatus.disconnected;
  double? _treadmillSpeedKmh;

  // Countdown
  int _countdownValue = 3;
  Timer? _countdownTimer;

  // Selected route (optional)
  cm.Route? _selectedRoute;

  // What to say about the followed route: its turns, laps and end, decided by
  // the pure core in route_voice.dart from the recorder's route model. Rebuilt
  // whenever the selected route changes; null when no route is followed. The
  // next-turn slot of the top overlay reads the same `guide`.
  RouteVoice? _routeVoice;

  // The one off-route handler's state, for a followed route and a timed park
  // course alike.
  final OffRouteWatch _offRouteWatch = OffRouteWatch();

  // Bumped when the route being followed changes or the run ends, so a cue
  // about it still waiting to be spoken is dropped.
  int _routeCueEpoch = 0;

  // The newest cue decided for a turn. One waiting behind it would give the
  // same instruction twice.
  RouteCue? _latestTurnCue;

  /// Queues a cue about the followed route. [compose] words it when its turn
  /// comes, and is not asked once the route or the run it was for is over.
  void _announceRouteCue(String label, String? Function() compose) {
    final epoch = _routeCueEpoch;
    _ttsCue(
        label,
        () => widget.audioCues.announceRouteCue(
            () => epoch == _routeCueEpoch ? compose() : null));
  }

  void _rebuildRouteVoice() {
    _routeCueEpoch++;
    _offRouteWatch.reset();
    final route = _selectedRoute;
    if (route == null) {
      _routeVoice = null;
      return;
    }
    try {
      _routeVoice = RouteVoice.forRoute(route.waypoints);
    } catch (e) {
      debugPrint('route voice could not be built: $e');
      _routeVoice = null;
    }
  }

  // Roadbook cutoff legs for the followed route, when it carries course
  // markers with cutoffs. Drives the live "next cut-off" card so an ultra
  // runner sees their cutoff buffer without doing the math by hand at hour 60
  // — the same engine (roadbook + live_cutoff_eta) the spectator /live/[id]
  // and planner surfaces already use. Empty when no route / no cutoffs.
  List<RoadbookLeg> _cutoffLegs = const [];

  // Course markers on the followed route that carry a target time
  // (meta.target_elapsed_s), sorted by position — the marker-cue set.
  List<_TargetMarker> _targetMarkers = const [];
  // The markers behind both, kept so Start can measure the cut-offs from the
  // true start whether or not the network answers, and so a failed reload
  // keeps them for that route and direction and drops them for any other.
  CutoffPlan? _cutoffPlan;
  // Distance-along-route at the previous fix; a marker between this and the
  // current along-value has just been crossed.
  double? _lastAlongM;
  // Marker indices already announced this recording — GPS jitter can walk
  // the along-value backwards across a marker and would re-announce it.
  final Set<int> _announcedTargetMarkers = <int>{};
  DateTime? _lastCutoffCueAt;
  LiveCutoffStatus? _lastCutoffCueStatus;

  // Race pacing strategy: chosen pre-run, built into distance-
  // bounded phases at start. Empty plan = no strategy. The goal is kept
  // as the RAW text and re-parsed against the currently-resolved
  // distance — parsing once at sheet-OK time would freeze the "3:30 vs
  // 25:00" disambiguation against whatever route happened to be selected
  // then. _strategyDistanceM is a manual override only (null = follow
  // the selected route).
  RacePhasePreset? _strategyPreset;
  String _strategyGoalText = '';
  double? _strategyDistanceM;
  List<RacePhase> _phasePlan = const [];
  int _phaseIndex = -1;

  int? get _strategyGoalTimeS =>
      parseGoalTimeS(_strategyGoalText, distanceM: _resolvedStrategyDistanceM);

  double? get _strategyGoalPaceSecPerKm {
    final t = _strategyGoalTimeS;
    final d = _resolvedStrategyDistanceM;
    if (t == null || d == null || d <= 0) return null;
    return goalPaceSecPerKm(d, t.toDouble());
  }

  double? get _resolvedStrategyDistanceM {
    final manual = _strategyDistanceM;
    if (manual != null && manual > 0) return manual;
    final route = _selectedRoute;
    if (route == null || route.waypoints.length < 2) return null;
    return polylineLengthMetres(route.waypoints);
  }

  /// Load the followed route's cutoff legs. Best-effort (L4): fetched once at
  /// route selection (the runner is typically online at the start line) and
  /// cached; any failure — offline, no markers, malformed geometry — leaves
  /// the card hidden, never disturbing the core live stats. A mid-run dead
  /// zone simply keeps whatever was loaded at the start.
  ///
  /// The cutoff clocks are measured from the run's start. Before it, that is
  /// "about now" — the runner is staging — so the pre-start card still reads
  /// true; [_startRecording] and the partial-run restore rebind them once the
  /// real start is known ([_rebindCutoffLegs]).
  Future<void> _loadCutoffLegs() async {
    final route = _selectedRoute;
    final api = widget.apiClient;
    final routeId = route?.id;
    if (route == null ||
        api == null ||
        routeId == null ||
        routeId.isEmpty ||
        route.waypoints.length < 2) {
      _dropCutoffLegs();
      return;
    }
    try {
      final markers = await api.fetchRouteMarkers(routeId);
      final plan = CutoffPlan.forRoute(route, markers);
      if (plan.isFor(_selectedRoute)) _applyCutoffPlan(plan);
    } catch (e) {
      debugPrint('cutoff-leg load failed: $e');
      if (!(_cutoffPlan?.isFor(_selectedRoute) ?? false)) _dropCutoffLegs();
    }
  }

  /// Measure the held cut-offs from the start as it now stands. Start and the
  /// partial-run restore call it before asking the server again, so a runner
  /// out of signal at the line still gets limits counted from when they set
  /// off rather than from when they chose the route.
  void _rebindCutoffLegs() {
    final plan = _cutoffPlan;
    if (plan == null || !plan.isFor(_selectedRoute)) return;
    _applyCutoffPlan(plan);
  }

  /// The followed route's aid stations, cut-offs and other markers, as the
  /// route page draws them. Held with the plan, so the map keeps them out of
  /// signal.
  List<MapMarkerPin> _routeMarkerPins = const [];

  void _applyCutoffPlan(CutoffPlan plan) {
    final targets = <_TargetMarker>[
      for (final m in plan.markers)
        if (m.positionM != null && parseTarget(m.meta)?.elapsedS != null)
          _TargetMarker(
            positionM: m.positionM!,
            kind: m.kind,
            label: m.label,
            targetS: parseTarget(m.meta)!.elapsedS!,
          ),
    ]..sort((a, b) => a.positionM.compareTo(b.positionM));
    // A cutoff clock is a wall-clock time and resolves to an elapsed limit
    // only against the start's time of day.
    final legs = plan.legsFrom(_runStartedAtWall ?? DateTime.now());
    _cutoffPlan = plan;
    if (!mounted) return;
    setState(() {
      _routeMarkerPins = [
        for (final m in plan.markers)
          if (m.lat.isFinite && m.lng.isFinite)
            MapMarkerPin(
              id: m.id,
              label: m.label,
              color: kindSpec(m.kind).color,
              lat: m.lat,
              lng: m.lng,
            ),
      ];
      _cutoffLegs = legs;
      _targetMarkers = targets;
    });
  }

  void _dropCutoffLegs() {
    _cutoffPlan = null;
    if ((_cutoffLegs.isEmpty &&
            _targetMarkers.isEmpty &&
            _routeMarkerPins.isEmpty) ||
        !mounted) {
      return;
    }
    setState(() {
      _routeMarkerPins = const [];
      _cutoffLegs = const [];
      _targetMarkers = const [];
    });
  }

  /// The next-cutoff projection for the current live position, or null when
  /// there's no route with cutoffs / no fix yet / the runner is past the last
  /// cutoff. `stale` suppresses the verdict (the helper returns
  /// [LiveCutoffStatus.unknown]) rather than fabricating an ETA off an old fix.
  LiveCutoffEta? _cutoffEta(_LiveStats stats, bool stale) {
    if (_cutoffLegs.isEmpty) return null;
    // Off the route is the route model's call, with its 40 m to leave and
    // 20 m to return, so this card, the banner, the voice and the alert to
    // contacts cannot disagree. A runner still on the way to the route has
    // every cut-off ahead of them: the card names the first and withholds
    // the estimate, as it does off the route.
    final state = stats.routeProgress?.state;
    final approaching = state == cm.RouteState.approaching;
    final distAlong = approaching ? 0.0 : stats.routeAlong;
    if (distAlong == null) return null;
    try {
      final eta = nextCutoffEta(
        distAlongRouteM: distAlong,
        elapsedS: stats.elapsed.inSeconds.toDouble(),
        recentPaceSecPerKm: stats.pace,
        legs: _cutoffLegs,
        stale: stale,
        offRoute: approaching || state == cm.RouteState.offRoute,
      );
      return eta.checkpoint == null ? null : eta;
    } catch (e) {
      debugPrint('cutoff eta projection failed: $e');
      return null;
    }
  }

  /// Spoken fallback for a target marker with no label — the localized
  /// kind name, mirroring the route-markers panel's list labels.
  String _markerKindLabel(String kind) {
    final l10n = _l10n;
    return switch (kind) {
      'aid_station' => l10n.routeMarkerKindAidStation,
      'cutoff' => l10n.routeMarkerKindCutoff,
      'crew_access' => l10n.routeMarkerKindCrewAccess,
      'hazard' => l10n.routeMarkerKindHazard,
      'note' => l10n.routeMarkerKindNote,
      'climb' => l10n.routeMarkerKindClimb,
      _ => l10n.routeMarkerKindCustom,
    };
  }

  // Live stats. Mirror fields kept for internal consumers (_saveInProgress,
  // _refreshLockScreenNotification, the _formattedX getters). The hot-path
  // UI updates come through _statsNotifier so the per-second snapshot
  // rebuilds only the subtrees that actually show these values — not the
  // whole _buildRecording Stack (chips, banners tied to _gpsLost /
  // _permissionLost, layout widgets).
  Duration _elapsed = Duration.zero;
  double _distanceMetres = 0;
  double? _pace;
  // The run's line, as the recorder's snapshot carries it: what the map, the
  // elevation gain and every live reader draw from.
  List<cm.Waypoint> _track = [];
  // Every fix the recorder stored, off-track ones included: what the crash
  // checkpoint persists, so a resumed or recovered run keeps the input the
  // server replays (gps_distance.md § Stored track). Nothing draws from it.
  List<cm.Waypoint> _storedTrack = [];
  cm.Waypoint? _currentPosition;
  // Where the recorder matched the runner on the followed route, metres from
  // its start. Everything that places the runner on the route (turn cues,
  // marker-target cues, the cut-off ETA) reads this rather than re-projecting
  // a position onto the whole line: the recorder remembers the previous match,
  // so a loop's start is not its finish and an out-and-back's return leg is
  // not its outbound one, and it only moves on a fix the distance chain
  // accepted.
  double? _routeAlong;
  int _lastTickNotified = 0;
  final ValueNotifier<_LiveStats> _statsNotifier =
      ValueNotifier(_LiveStats.empty);

  // Manual pause only — there is no longer any auto-pause layer. The clock
  // runs continuously during a run (except when the user explicitly taps
  // pause), and "moving time" is computed as a derived metric on the
  // finished-run screen from the GPS track.
  bool _manualPaused = false;
  DateTime? _lastSnapshotAt;

  // Has any GPS fix arrived during this run? Drives the indoor-mode
  // distance fallback below — when false, we use `steps × stride` instead
  // of `0` so a treadmill session shows a plausible distance even though
  // GPS never produced a fix. Flipped true on the first non-null
  // snapshot.currentPosition; reset on discard.
  bool _everHadGpsFix = false;

  bool _timeOnlyChosen = false;

  /// The system's location prompt has been raised by a Start on this page.
  bool _locationAsked = false;

  // Running elevation gain, updated incrementally as new waypoints arrive
  // in _onSnapshot. The naive O(n) rescan of the full track on every
  // build was the hottest per-frame work in the run screen — a 60-minute
  // run rescans 3600+ points every tween tick (~60 Hz). This is the same
  // noise gate + dropout carry computeRunElevationGain applies to the
  // finished track, over the same barometer-or-GPS series, so the live
  // figure and the run-detail figure agree.
  final RunElevationGainAccumulator _elevationGain =
      RunElevationGainAccumulator();
  int _elevationProcessedCount = 0;

  // The race-finish detector interpolates between consecutive fixes, so it
  // must see each fix once at its own instant, not the last one again on
  // every recorder tick (#1304 section 4).
  DateTime? _raceFixOfferedAt;

  // Same rule the finished summary applies ([movingTimeOf]), so the live
  // Avg pace cannot disagree with it.
  final MovingTimeAccumulator _moving = MovingTimeAccumulator();

  // Wall-clock time recording last started or resumed; null while paused or
  // idle. The first fix accepted after it sets [_stillSince], the fix-clock
  // anchor of the "Stopped" chip, so the chip cannot open on a resume.
  DateTime? _activeSince;
  DateTime? _stillSince;

  /// For the live calorie estimate, as run detail reads it; null until read.
  String? _viewerGender;
  String? _viewerGenderOwner;
  DateTime? _latestFixAt;

  // Reentrancy guard on start — prevents rapid taps from spawning
  // multiple recorders.
  bool _startRequested = false;

  // Reentrancy guard on stop — _stop() awaits the recorder, the local save,
  // and the cloud push, and never nulls _recorder. Without this, a second
  // trigger (the lock-screen Stop action racing the on-screen hold-to-stop,
  // or a cold-start Stop intent flushed after the run already finished) would
  // re-run the whole stop path: a second runStore.save / clearInProgress and,
  // worse, a duplicate cloud saveRun + race-result submission. Set on the
  // first _stop, cleared on discard so the next run can stop cleanly.
  bool _stopRequested = false;

  // Crash-safe incremental persistence. A partial Run is serialised every
  // [_incrementalSaveInterval] during a recording; the id is generated at
  // _begin() so the saved run has a stable identity across ticks and across
  // a crash+recover cycle.
  static const _incrementalSaveInterval = Duration(seconds: 10);
  static const _uuid = Uuid();
  Timer? _incrementalSaveTimer;
  String? _runId;
  DateTime? _runStartedAtWall;

  /// Who was signed in when this recording started, or when its link was
  /// shared ahead of it: the run is theirs whoever is signed in by the end
  /// (decisions § 3476). Null when nobody was, as for a legacy checkpoint.
  String? _startedBy;

  /// The account that started this recording has been deleted. The recorder
  /// goes on until Stop, but nothing more of the run is sent or written down,
  /// and Stop drops it (decisions § 3501).
  bool get _ownerErased => widget.runStore.isErased(_startedBy);

  String? _signedInAccount() {
    try {
      final id = widget.runStore.currentUserIdProvider?.call();
      return id == null || id.isEmpty ? null : id;
    } catch (e) {
      debugPrint('signed-in account not read: $e');
      return null;
    }
  }

  /// The server connection while it may act on this recording: null once its
  /// owner is no longer the one signed in, so nothing of the run is sent as
  /// somebody else's. L4 only; the recording itself never asks.
  ApiClient? get _recordingApi => _apiFor(_startedBy);

  /// [_recordingApi] for a run whose summary may be closed by now, which
  /// leaves the screen with no recording and so no owner to ask about.
  ApiClient? _apiFor(String? owner) {
    if (widget.runStore.isErased(owner)) return null;
    final api = widget.apiClient;
    return owner == null || api?.userId == owner ? api : null;
  }

  @override
  ApiClient? get authApi => widget.apiClient;

  /// A finished run's summary goes with its owner once another account signs
  /// in (decisions § 3490). A sign-out alone leaves it: the usual one is an
  /// expired session. A recording is left to run, and closes when it stops.
  @override
  void onAuthUserChanged(String? userId) {
    _refreshLiveShareChip();
    if (_state != _ScreenState.finished || !_replaced(_startedBy)) return;
    final question = _keepPublicQuestion;
    if (question != null && question.isActive) {
      question.navigator?.removeRoute(question);
    }
    _discard();
  }

  /// The chip says positions are going out, so it follows what [_onSnapshot]
  /// publishes by: a broadcast running, for the account that is signed in.
  /// It lights again when that account comes back, as the pings do.
  void _refreshLiveShareChip() {
    _liveShareActive.value =
        (_liveBroadcaster?.isActive ?? false) && _recordingApi != null;
    if (_liveShareRequested && _state == _ScreenState.idle && mounted) {
      setState(() {});
    }
  }

  void _onOwnerMayBeErased() {
    if (_ownerErased) _refreshLiveShareChip();
  }

  /// Whether the idle options show a share as set: the runner's intent, not
  /// only a running broadcast, and theirs alone.
  bool get _liveShareArmed =>
      (_liveShareActive.value || _liveShareRequested) && _recordingApi != null;

  void _nameRecording() {
    if (_runId != null) return;
    _runId = _uuid.v4();
    _startedBy = _signedInAccount();
  }

  /// A link shared ahead of the start belongs to who shared it. After a change
  /// of account the run gets an id of its own and is not shared.
  void _dropShareOfAnotherAccount() {
    if (_runId == null || _startedBy == _signedInAccount()) return;
    _liveBroadcaster?.detach();
    _runId = null;
    _liveShareRequested = false;
    _liveBroadcastBegun = false;
    _liveBroadcastPublic = false;
    _liveConcludeOwed = false;
    _liveShareActive.value = false;
  }

  /// Whether an account other than [owner] is signed in. With nobody signed in
  /// a recording still counts as the runner's own: the phone may have lost its
  /// session mid-run.
  bool _replaced(String? owner) {
    final current = _signedInAccount();
    return owner != null && current != null && owner != current;
  }

  Future<void> _keepForItsOwner(cm.Run partial) async {
    try {
      await keepPartialFor(
          widget.runStore, partial, recordingOwner(partial)!);
      await widget.runStore.clearInProgress();
    } catch (e) {
      debugPrint('Unfinished run not put away: $e');
    }
  }

  Future<void> _dropForErasedOwner() async {
    await widget.runStore.clearInProgress();
    if (mounted) {
      _showTopBanner(_l10n.runNotKeptAccountDeleted,
          duration: const Duration(seconds: 8));
    }
  }

  // Live spectator broadcast. Off by default — flips on when the user
  // taps "Share live link". Holds the throttled ping pump that runs
  // alongside `_onSnapshot` while a run is in flight. Only constructed
  // when an authenticated ApiClient is available — anonymous /
  // offline-only sessions skip the broadcaster entirely.
  LiveBroadcaster? _liveBroadcaster;
  // The runner explicitly asked to share this run's live link. Kept so the
  // broadcast is (re)attached when the run starts even if the pre-GO begin
  // failed transiently and the auto-live-share pref is off — otherwise a
  // shared link would stay permanently dead (persona-woman safety finding).
  bool _liveShareRequested = false;
  // A live broadcast was begun for this run id (the is_public=true stub
  // exists server-side), whether or not it is still active at stop. The
  // stop path uses it to resolve the saved run's visibility — the live
  // window's public opt-in must not silently outlive the run (issue #664).
  bool _liveBroadcastBegun = false;
  // The begun stub is (or was made) public. A broadcast on the safety-contacts
  // audience (decisions § 1964) never was, so the stop path has no public flip
  // to resolve for it.
  bool _liveBroadcastPublic = false;
  // The server's safety_audience gate, probed once per screen. Fail closed:
  // false until the probe answers, so nothing defaults on before then.
  bool _safetyAudienceEnabled = false;
  // The server's `live_overlay` gate (decisions § 2265), read once; closed
  // until it answers, so the overlay row never shows on a guess.
  bool _liveOverlayEnabled = false;
  // The `runs.concluded_at` stamp is owed for this run id and hasn't landed.
  // Tracked separately from the broadcaster's attached state: an explicit
  // stop-share detaches the pump whether or not its conclude call succeeded,
  // so keying the stop path's retry off the broadcaster left a spectator on a
  // frozen live feed for good when that call failed.
  bool _liveConcludeOwed = false;
  // Drives the persistent live-share indicator on the recording chrome
  // (issue #613). Flipped true once the broadcaster is attached and false
  // only when the broadcast is torn down (run finish, or an explicit
  // stop-share) — navigating away / minimizing keeps it true because the
  // run screen is a keep-alive tab. A dedicated notifier (not a read of
  // `_liveBroadcaster.isActive`) because attach/detach happen outside
  // setState, so the indicator needs its own rebuild signal.
  final ValueNotifier<bool> _liveShareActive = ValueNotifier<bool>(false);

  // GPS signal state. If snapshots stop arriving for > _gpsLostThreshold we
  // show a banner warning the runner so they're not surprised at stop time.
  static const _gpsLostThreshold = Duration(seconds: 10);
  bool _gpsLost = false;
  Timer? _gpsLostCheckTimer;

  // Weak-GPS (accuracy-gate) state. The recorder drops low-accuracy fixes so
  // distance stops advancing under tree cover / in an urban canyon. Without a
  // banner the runner thinks the app froze. `_weakGpsLatest` mirrors the most
  // recent snapshot's flag (written in _onSnapshot, no setState — hot path);
  // `_weakGps` is the debounced UI flag flipped by _checkGpsHealth's setState.
  bool _weakGpsLatest = false;
  bool _weakGps = false;

  // Mirrors [RunRecorder.preciseLocationOff] for the approximate-location
  // strip. It cannot ride on `_weakGps`: an approximate grant may deliver no
  // fix at all, so there is nothing for the accuracy gate to reject.
  bool _preciseLocationOff = false;

  /// Whether the idle page may hold a position stream: false from the moment
  /// a recorder is built until it is torn down ([_newRecorder]).
  final ValueNotifier<bool> _preRunFixesAllowed = ValueNotifier<bool>(true);

  // Foreground-only ("While using the app") location disclosure state.
  // `_leftForegroundAt` is the wall-clock moment the app left the screen
  // during an active recording; `_backgroundLimitDisclosed` keeps the
  // telling to once per run so an app switch every kilometre doesn't nag.
  DateTime? _leftForegroundAt;
  bool _backgroundLimitDisclosed = false;

  // Permission watchdog — polls Geolocator.checkPermission() so we can
  // warn the runner if location permission is revoked mid-run in Android
  // settings.
  Timer? _permissionWatchdogTimer;
  bool _permissionLost = false;

  // Pedometer resubscribe back-off — if the stream errors we wait a bit,
  // then try again. Failures during a run shouldn't silently drop the
  // cadence widget forever.
  int _pedometerRetries = 0;
  static const _pedometerMaxRetries = 5;

  // Hold-to-stop UX — the progress ticker now lives inside
  // _HoldToStopButton so the 60 Hz rebuild is scoped to that button,
  // not the whole RunScreen. RunScreen just exposes `_stop` as the
  // `onHoldComplete` callback; nothing else is needed here.

  // Laps
  int _lapCount = 0;

  // Activity type — defaults to ActivityType.run so it's safe to read
  // before initState; initState overrides from the user's
  // `default_activity_type` setting (mirrored into Preferences).
  ActivityType _activityType = ActivityType.run;

  // ── Structured workout execution ──
  // Mounted when the run was started from a planned workout. The
  // runner consumes _onSnapshot output and emits transition / drift
  // events into _workoutEventsSub. Band UI listens via _workoutBand.
  WorkoutRunner? _workoutRunner;
  final RunHapticsBridge _runHaptics = const RunHapticsBridge();
  StreamSubscription<WorkoutExecEvent>? _workoutEventsSub;
  String? _activeWorkoutId;

  /// The planned workout the runner is executing, for its effort /
  /// heart-rate target line on the band (decisions § 2092).
  PlanWorkoutRow? _activeWorkoutRow;
  final ValueNotifier<WorkoutBandState> _workoutBand =
      ValueNotifier(WorkoutBandState.empty);

  // ── Guided run ──
  // Armed from the idle state and consumed by the L4 cue block in
  // _onSnapshot. Null when this recording has no coach script.
  GuidedRun? _guidedRun;

  // The highest whole second of RECORDING time already dispatched. Only ever
  // advances, so a repeated or rewound tick can't re-fire a mark the runner
  // has already heard — `cuesDue` is idempotent over a range, but only if the
  // range's floor never walks backwards.
  int _guidedCueSec = -1;

  bool get _guidedCuesEnabled =>
      widget.preferences.voiceCueEnabled(VoiceCue.guidedRun);

  // Pace alerts
  DateTime? _lastPaceAlertAt;
  // Session-only mute for live pace cues. Not persisted — a group-run
  // runner silences the pace nagging for this run, their saved audio-cue
  // preference is untouched (round-5 social-group).
  bool _paceCuesMuted = false;

  // False when the user picked minimal voice feedback — suppresses the
  // chatty in-rep progress + pace-drift cues (round-5 older).
  bool get _voiceVerbose =>
      widget.preferences.voiceFeedbackVerbosity != 'minimal';

  bool get _workoutCuesEnabled =>
      widget.preferences.voiceCueEnabled(VoiceCue.workoutSteps);

  // Everything the recorder's route model says about where the runner is on
  // the followed route. The chip, the off-route banner and handler, the
  // cut-off card and the voice all read this one answer.
  cm.RouteProgress? _routeProgress;

  // The last fix the route model placed: the point the turn state measures a
  // return to a missed turn from. A fix the recording does not trust for
  // position never moves it.
  cm.LinePoint? _routeFix;

  /// A short line in the top overlay's notice slot (a split, "Route
  /// complete", "Back on route"); null hides it.
  final ValueNotifier<String?> _runNotice = ValueNotifier(null);
  Timer? _runNoticeTimer;

  // Where on the route the current workout step began, for the pace dot.
  final GhostAnchor _ghostAnchor = GhostAnchor();

  // Off-route → auto-notify safety contact (docs/features/safety.md).
  // Created at Start only when the deploy flag + the runner's opt-in pref are
  // on and a route is selected; null = inert. It owns the once-per-run latch,
  // which closes only when the server has answered.
  OffRouteEscalation? _offRouteEscalation;

  // Solo-safety nudge — a persistent, dismissible in-tree banner (not a
  // transient toast) so it can't be missed. Set true by _maybeShowSafetyNudge
  // at run start; cleared when the runner acts.
  bool _safetyNudgeVisible = false;

  // Phone barometer, levelled against GPS altitude inside the recorder.
  StreamSubscription<double>? _baroSub;

  // Step tracking
  StreamSubscription<StepCount>? _stepSub;
  int _startSteps = 0;
  // The pedometer's cumulative counter is only meaningful relative to a
  // baseline taken once recording starts. `_startSteps == 0` cannot stand in
  // for "not baselined yet": on resume the computed baseline is legitimately
  // 0 whenever no sensor event has landed, and re-baselining then threw away
  // the steps carried over from the crashed run.
  bool _stepBaselineSet = false;
  // Steps a resumed partial brought with it; the baseline is biased by this
  // so (event.steps - _startSteps) continues from there rather than 0.
  int _stepsCarriedIn = 0;
  int _steps = 0;
  int _cadence = 0;
  final List<_StepSample> _stepSamples = [];

  // Prepare-phase state. The recorder, GPS stream, pedometer, and wakelock
  // are warmed up at the start of the countdown so begin() is instant when
  // the 3 seconds are up.
  Future<void>? _prepareFuture;
  // Error from the in-flight [prepare], held (not swallowed) so _begin can
  // surface the typed error object through _notifyGpsUnavailable.
  Object? _prepareError;

  // Finished run
  cm.Run? _finishedRun;

  /// False while the checkpoint is the only copy of [_finishedRun].
  bool _finishedRunSaved = false;

  /// The open "keep the run public?" dialog of a shared run.
  Route<dynamic>? _keepPublicQuestion;
  bool _synced = false;
  // Health-data consent, read when the run starts so the finish never waits
  // on the network: true / false, or null when it could not be read. Heart
  // rate shows live either way; without consent it is not saved
  // (decisions § 2514).
  bool? _healthConsent;
  // The finished run had heart rate that was not saved for want of consent.
  bool _heartRateNotSaved = false;
  String? _syncError;

  // Active-plan overview; drives Today's workout in the idle Options sheet.
  ActivePlanOverview? _planOverview;

  // Replaces geolocator's "Run in progress" foreground-service notification
  // with live time / distance / pace so the lock screen is useful mid-run.
  final RunNotificationBridge _lockScreen = RunNotificationBridge();
  DateTime? _lastNotificationAt;

  // The same live run on iOS's lock screen and Dynamic Island, which has no
  // ongoing-notification equivalent. Fed the identical localized strings the
  // notification carries, so neither platform's lock screen can drift from
  // the other's; no-op on Android, and its own 10s cadence gate means the
  // per-second offers below cost nothing on either.
  final LiveActivityBridge _liveActivity = LiveActivityBridge();

  // Ephemeral top-anchored notices ("split done", "lap marked",
  // "no GPS") render via the shared `showTopBanner` Overlay helper
  // (lib/widgets/top_banner.dart). The recording surface keeps no
  // local banner state — single global entry, single dismiss path.

  // Localizations resolved once per dependency change (locale / theme
  // swap) and reused everywhere on the recording hot path — the
  // per-second `_onSnapshot` handler and the status announcers must never
  // call `AppLocalizations.of(context)` at GPS rate. See
  // apps/mobile_android/CLAUDE.md "Hot-path exception".
  late AppLocalizations _l10n;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _l10n = AppLocalizations.of(context);
  }

  @override
  void initState() {
    super.initState();
    _statsNotifier.addListener(_syncOffRouteWarned);
    _offCourseCue.addListener(_onOffCourseCue);
    WidgetsBinding.instance.addObserver(this);
    liveShareEnders.add(_endShareAtSignOut);
    unawaited(_readViewerGender());
    widget.preferences.addListener(_onPrefsChange);
    widget.runStore.addListener(_onPrefsChange);
    widget.runStore.addListener(_onOwnerMayBeErased);
    widget.training.addListener(_onTrainingChange);
    widget.shown?.addListener(_onShownChange);
    pendingStartWorkout.addListener(_onPendingStartWorkout);
    pendingArmGuidedRun.addListener(_onPendingArmGuidedRun);
    runStopRequests.addListener(_onDockedStopRequest);
    runRouteRequests.addListener(_onRouteRequest);
    widget.routeStore.addListener(_dropDeletedRoute);
    runStartRequests.addListener(_onDockedStartRequest);
    runSummaryDismissRequests.addListener(_onSummaryDismissRequest);
    widget.raceController?.addListener(_onRaceChange);
    widget.raceController?.onStartLineCrossed = _onRaceStartCrossed;
    _activityType =
        ActivityType.fromName(widget.preferences.defaultActivityType);
    _selectedRoute = widget.initialRoute;
    unawaited(_lookUpFollowedCourse());
    _loadTreadmillPairing();
    _rebuildRouteVoice();
    _loadCutoffLegs();
    _maybePreloadWorkoutRunner();
    _showSavedPlanOverview();
    _refreshPlanOverview();
    unawaited(_probeSafetyAudience());
    unawaited(_probeLiveOverlay());
    // Drain after first frame: if a deeper screen set
    // `pendingStartWorkout` *before* this State existed (lazy tab
    // construction), we'd have missed the listener fire. Run once
    // post-frame to consume whatever was queued.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _onPendingStartWorkout();
      _onPendingArmGuidedRun();
      // Before the start: Start run on a route page sends both, and the
      // countdown must be for that route.
      _onRouteRequest();
      _onDockedStartRequest();
    });
    // A process-killed run was recovered as resumable at cold start. Prompt
    // once, after first frame (so `_l10n` + a Navigator context exist), to
    // Resume / Finish / Discard it — resume the primary path. A recording
    // handed on by a torn-down predecessor is newer than any cold-start
    // partial, and is the same session if both exist.
    orphanedRecording.addListener(_onOrphanedRecording);
    final resumable = widget.initialResumablePartial;
    if (orphanedRecording.value != null) {
      _onOrphanedRecording();
    } else if (resumable != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _promptResume(resumable);
      });
    }
  }

  /// Offer Resume / Finish / Discard on a recording a torn-down run screen
  /// handed on ([orphanedRecording]). Listened to as well as read at
  /// `initState`, because a replacement screen is built before the one it
  /// replaces is disposed. Taken only while idle, so it never interrupts a
  /// run this screen is already recording.
  void _onOrphanedRecording() {
    if (orphanedRecording.value == null) return;
    // The callback alone asks for no frame, so an idle page would never run it.
    WidgetsBinding.instance.ensureVisualUpdate();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final orphan = orphanedRecording.value;
      if (!mounted ||
          orphan == null ||
          _state != _ScreenState.idle ||
          _startRequested) {
        return;
      }
      orphanedRecording.value = null;
      _promptResume(orphan);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed && widget.shown?.value != false) {
      _onTrainingChange();
    }
    // Foreground time for the recording's battery summary. `inactive` is a
    // passing state (the notification shade, the app switcher) and changes
    // nothing.
    if (state == AppLifecycleState.resumed) {
      _recorder?.setAppForeground(true);
    } else if (state != AppLifecycleState.inactive) {
      _recorder?.setAppForeground(false);
    }
    // A settings page one of the idle page's own fix buttons opened is not
    // the runner leaving: the indoor choice is still there on the way back.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      final fixAt = _idleFixActionAt;
      if (fixAt == null ||
          DateTime.now().difference(fixAt) > _idleFixTripWindow) {
        _disarmIndoor();
      }
    } else if (state == AppLifecycleState.resumed) {
      _idleFixActionAt = null;
    }
    // L4 auxiliary: this only ever decides whether to show a disclosure.
    // Nothing in here may touch recording state, so it carries its own
    // catch rather than riding any recording path's.
    try {
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.hidden) {
        if (_state == _ScreenState.recording && !_manualPaused) {
          _leftForegroundAt = DateTime.now();
        }
        return;
      }
      if (state != AppLifecycleState.resumed) return;
      final leftAt = _leftForegroundAt;
      _leftForegroundAt = null;
      if (leftAt == null) return;
      if (!shouldDiscloseBackgroundLocationLimit(
        limitedGrant: _recorder?.backgroundLocationLimited == true,
        recording: _state == _ScreenState.recording,
        manualPaused: _manualPaused,
        alreadyDisclosed: _backgroundLimitDisclosed,
        leftForegroundAt: leftAt,
        returnedAt: DateTime.now(),
        lastFixAt: _lastSnapshotAt,
      )) {
        return;
      }
      _backgroundLimitDisclosed = true;
      _notifyBackgroundLocationLimited();
    } catch (e) {
      debugPrint('background-location disclosure failed: $e');
    }
  }

  /// Best-effort check for a previously-paired treadmill. The mode toggle
  /// only renders when a belt is paired — otherwise it would do nothing, so
  /// the user is pointed at Settings → Integrations instead. L4: a read
  /// failure leaves the toggle hidden rather than disturbing the screen.
  Future<void> _loadTreadmillPairing() async {
    try {
      final name = await widget.treadmill.pairedName();
      if (!mounted) return;
      setState(() => _treadmillPaired = name != null);
    } catch (e) {
      debugPrint('treadmill pairedName check failed: $e');
    }
  }

  void _onPendingStartWorkout() {
    final wo = pendingStartWorkout.value;
    if (wo == null) return;
    if (!mounted) return;
    if (_state != _ScreenState.idle) {
      // A run is already in progress / saving — don't clobber. Leave
      // the notifier set; the user can finish or discard, return to
      // idle, and the post-frame drain on the next state transition
      // would still need to be revisited if we want to honour it.
      debugPrint('pendingStartWorkout dropped: state=$_state');
      return;
    }
    pendingStartWorkout.value = null;
    final load = _startStructuredWorkout(wo).catchError((Object e) {
      debugPrint('workout load failed: $e');
      return true;
    });
    _workoutLoad = load;
    unawaited(load.whenComplete(() {
      if (identical(_workoutLoad, load)) _workoutLoad = null;
    }));
  }

  /// A planned workout still loading onto this recorder. A Start that
  /// arrives with it (Today's workout, a plan's Start) waits for the load,
  /// so the runner is armed before the 3-2-1 rather than part-way into the
  /// run; the load ends within [_startCheckWait] and a failed one leaves
  /// a plain run to start. Resolves false when the workout is no longer what
  /// the runner asked for, and then nothing starts.
  Future<bool>? _workoutLoad;

  /// A guided-run surface elsewhere in the app armed a script for this
  /// recorder. Resolve the parked id against the library for THIS screen's
  /// locale and arm it down the same path the idle picker uses, so the watch
  /// push, the cue cursor and the metadata stamp cannot diverge between the
  /// two entry points.
  /// A completed hold on the shell's docked Stop, which stands in for the
  /// panel's own on the phone layout ([RunStopDock]).
  void _onDockedStopRequest() {
    if (_state != _ScreenState.recording) return;
    unawaited(_requestStop());
  }

  /// A tap on the shell's docked centre button while this page is not
  /// recording, or Home's quick Start ([RunStartRequests]). Start goes
  /// through [_beginCountdown], so the permission checks and the cancellable
  /// 3-2-1 are the panel's own; cancel is the countdown's tap-to-cancel.
  /// A route page or a park course asking the next run to follow its route.
  /// Taken on the start screen, or over a finished run's summary, which a new
  /// run closes as Done does. During a run or its countdown it is refused, and
  /// the runner is told: a request dropped in silence left them following a
  /// route they believed they had just replaced.
  void _onRouteRequest() {
    if (!mounted) return;
    final route = runRouteRequests.take();
    if (route == null) return;
    if (_state == _ScreenState.finished) _discard();
    if (_state != _ScreenState.idle || _startRequested) {
      final message = _l10n.runRouteRefused(route.name);
      _showTopBanner(message, duration: const Duration(seconds: 6));
      _announceA11yState(message);
      return;
    }
    _setFollowedRoute(route);
    _announceA11yState(_l10n.runFollowingRoute(route.name));
  }

  /// The chosen route was deleted, here or on another device. Not mid-run: the
  /// runner is following its line, and the end of the run lets it go anyway.
  void _dropDeletedRoute() {
    final route = _selectedRoute;
    if (!mounted ||
        route == null ||
        _state != _ScreenState.idle ||
        _startRequested) {
      return;
    }
    final id = widget.routeStore.currentRouteId(route.id);
    if (id != route.id) {
      final moved =
          widget.routeStore.routes.where((r) => r.id == id).firstOrNull;
      if (moved != null) setState(() => _selectedRoute = moved);
      return;
    }
    if (!widget.routeStore.wasDeleted(route.id)) return;
    _setFollowedRoute(null);
    _showTopBanner(_l10n.runRouteDeleted(route.name));
    _announceA11yState(_l10n.runRouteDeleted(route.name));
  }

  void _onDockedStartRequest() {
    if (!mounted) return;
    final request = runStartRequests.take();
    switch (request) {
      case RunStartRequest.start when _state == _ScreenState.idle:
        unawaited(_beginCountdown());
      case RunStartRequest.cancel when _state == _ScreenState.countdown:
        _discard();
      case _:
        if (request != null) {
          debugPrint('run start request dropped: $request, state=$_state');
        }
    }
  }

  bool _raceEndedShown = false;
  bool _raceLateShown = false;

  /// The race moved under the recording: GO for a recording started while
  /// it was armed (joined here), the host ended it, or the start was judged
  /// late. Each is said once; none touches L0/L1. On the idle page a race
  /// arriving or going changes what the next run is offered.
  void _onRaceChange() {
    final rc = widget.raceController;
    if (rc == null || !mounted) return;
    if (_state == _ScreenState.idle) {
      // The page reads the race as it builds; a remembered "was racing" went
      // stale across a recording and then matched the change it should draw.
      if (rc.active != null) _disarmIndoor();
      setState(() {});
      return;
    }
    if (_state != _ScreenState.recording) return;
    if (_ownerErased) return;
    if (!_stopRequested) _attachToRunningRace();
    // A finish the detector found replaying fixes at GO, or when the course
    // arrived, rather than on a live fix.
    final replayed = rc.takePendingFinish();
    if (replayed != null) unawaited(_onRaceAutoFinish(replayed));
    if (rc.raceEnded && !_raceEndedShown) {
      _raceEndedShown = true;
      _showTopBanner(_l10n.runRaceEnded, duration: const Duration(seconds: 8));
      _announceA11yState(_l10n.runRaceEnded);
    }
    if (rc.lateStart && !_raceLateShown) {
      _raceLateShown = true;
      _showTopBanner(_l10n.runRaceLateStart,
          duration: const Duration(seconds: 6));
    }
  }

  /// The course of the race this recording is bound to, for the map's start
  /// and finish lines; null when not racing.
  RaceCourse? get _raceCourse {
    final rc = widget.raceController;
    return rc != null && rc.isHosting ? rc.course : null;
  }

  bool _raceStopSheetOpen = false;

  /// Every Stop entry point lands here. During a live race with no outcome
  /// yet, Stop is a pause: the recorder pauses and the runner picks Resume
  /// race or Finish race (decisions § 1843). Anything else stops outright.
  /// A Finish race is timed at this Stop, not at the later tap that chose
  /// it, and is still filed if the host ends the race while the choice is
  /// open (decisions § 1857).
  Future<void> _requestStop() async {
    final rc = widget.raceController;
    if (rc == null || !rc.stopNeedsRaceChoice) return _stop();
    if (_raceStopSheetOpen || _stopRequested || _recorder == null) return;
    final stoppedAt = DateTime.now();
    if (!_manualPaused) _toggleManualPause();
    _raceStopSheetOpen = true;
    final RaceStopChoice? choice;
    try {
      choice = await showRaceStopSheet(context,
          coverageMet: rc.coverageMet(_distanceMetres));
    } finally {
      _raceStopSheetOpen = false;
    }
    if (!mounted || _stopRequested) return;
    switch (choice) {
      case RaceStopChoice.resume:
        if (_manualPaused) _toggleManualPause();
      case RaceStopChoice.finish:
        rc.decideStop(coveredM: _distanceMetres, now: stoppedAt);
        await _stop();
      case null:
        break;
    }
  }

  /// The runner reached the finish. A finish-line crossing files the result
  /// at once and holds the recording paused for [kRaceUndoWindow] behind
  /// "Not finished? Resume" (#1307 m11), then stops; any other automatic
  /// finish stops the recorder, which files it through
  /// [RaceController.submitResult].
  Future<void> _onRaceAutoFinish(RaceFinish finish) async {
    if (!mounted || _stopRequested || _raceUndoOpen) return;
    final rc = widget.raceController;
    final gun = rc?.gunTimeTo(finish.at);
    final message = _raceFinishSaid(_l10n, gun);
    // L4: each cue on its own; neither may cost the runner the finish.
    try {
      _runHaptic(RunHapticPattern.workoutComplete);
    } catch (e) {
      debugPrint('race finish haptic failed: $e');
    }
    try {
      if (widget.preferences.audioCues) {
        _ttsCue('raceFinishCue',
            () => widget.audioCues.announceGuidedCue(message));
      }
    } catch (e) {
      debugPrint('race finish cue failed: $e');
    }
    _announceA11yState(message);
    if (rc == null || finish.detection != RaceFinishDetection.gate) {
      _showTopBanner(message, duration: const Duration(seconds: 6));
      await _stop();
      return;
    }
    // The card says the finish. On a small phone a banner lies on its Resume
    // and takes the taps.
    hideTopBanner();
    if (!_manualPaused) _toggleManualPause();
    unawaited(rc.fileOutcomeNow(
      durationS: _elapsed.inSeconds,
      distanceM: _distanceMetres,
    ));
    setState(() {
      _raceUndoOpen = true;
      _raceUndoGunS = gun;
    });
    _raceUndoTimer?.cancel();
    _raceUndoTimer = Timer(kRaceUndoWindow, () {
      if (!mounted || !_raceUndoOpen) return;
      setState(() => _raceUndoOpen = false);
      unawaited(_stop());
    });
  }

  String _raceFinishSaid(AppLocalizations l10n, int? gunS) => gunS == null
      ? l10n.runRaceFinishRecorded
      : l10n.runRaceFinishedAuto(_formatDuration(Duration(seconds: gunS)));

  bool _raceUndoOpen = false;
  int? _raceUndoGunS;
  Timer? _raceUndoTimer;

  /// "Not finished? Resume": void the line finish and record on. The rest of
  /// this race finishes by hand (Stop, then Finish race).
  Future<void> _onRaceUndo() async {
    final rc = widget.raceController;
    _raceUndoTimer?.cancel();
    _raceUndoTimer = null;
    if (!_raceUndoOpen || rc == null) return;
    setState(() => _raceUndoOpen = false);
    if (_manualPaused) _toggleManualPause();
    _showTopBanner(_l10n.runRaceFinishUndone,
        duration: const Duration(seconds: 6));
    _announceA11yState(_l10n.runRaceFinishUndone);
    await rc.voidAutoFinish();
  }

  /// The start line committed this runner's start (#1307 cues). Each cue is
  /// its own L4 effect.
  void _onRaceStartCrossed() {
    if (!mounted || _state != _ScreenState.recording) return;
    try {
      _runHaptic(RunHapticPattern.stepWork);
    } catch (e) {
      debugPrint('race start haptic failed: $e');
    }
    try {
      if (widget.preferences.audioCues) {
        _ttsCue('raceStartCue',
            () => widget.audioCues.announceGuidedCue(_l10n.runRaceStartCrossed));
      }
    } catch (e) {
      debugPrint('race start cue failed: $e');
    }
    try {
      _announceA11yState(_l10n.runRaceStartCrossed);
    } catch (e) {
      debugPrint('race start announce failed: $e');
    }
  }

  /// The course the runner chose, timed live: the park course their
  /// followed route belongs to. Null when no route is followed, the route is
  /// no park course's, or the course could not be read (offline at the
  /// start: nothing is said live). Everything a course shows, says or buzzes
  /// during a recording reads this, and nothing but a followed route sets
  /// it: a course merely near the runner goes to [_courseDetector], which
  /// has no way to the screen (#1661).
  LiveCourseTracker? _liveCourse;
  int _liveCourseLoad = 0;

  /// The chosen course's name, for the to-go chip and "Timing started".
  String? _liveCourseName;

  /// What is left of the followed course's walk to its start line, one
  /// follower for the page before Start and the recording, and the recording's
  /// latest reading; null reads the straight line.
  CourseWalkLeft? _courseWalkLeft;
  List<({double lat, double lng})>? _courseWalkLeftOf;
  double? _courseWalkToStartM;

  /// The followed route's course lookup has settled, so a run without one
  /// may look for a course near the runner.
  bool _liveCourseSettled = false;

  /// The receiver rate long-course mode last asked the recorder for (#1446).
  final LongCourseRateSwitch _longCourseRate =
      LongCourseRateSwitch(log: (message) => debugPrint(message));

  /// The route a resumed run was following. Kept apart from
  /// [_selectedRoute] so the run stays linked to it even when its line could
  /// not be restored.
  String? _resumedRouteId;

  /// A route has been followed at some point in this run.
  bool _followedThisRun = false;

  /// The run whose followed line is already stored beside its checkpoint.
  String? _routeStoredForRun;

  /// The line a crash-recovered resume restored: an earlier process already
  /// timed it and said its cues, so a course read now is fed it silently
  /// before the first live fix.
  List<cm.Waypoint> _resumedLine = const [];

  /// The courses near a run that chose none, followed in silence so the
  /// finished summary can know a time offline ([LiveCourseDetector.times]).
  /// Kept after Stop, until the summary is left.
  LiveCourseDetector? _courseDetector;

  /// The courses [_courseDetector] timed, read once as the recording stops:
  /// the finished summary's "You also ran" lines.
  List<CoveredCourse> _coveredCourses = const [];
  int _courseLooks = 0;
  bool _courseLookInFlight = false;

  /// The last nearby-course read failed, so "no detector" does not mean "no
  /// course": the stop asks once more ([_lookForCoursesAtStop]).
  bool _courseLookFailed = false;

  /// The off-course warning's sentence while it shows; null hides it.
  final ValueNotifier<String?> _offCourseCue = ValueNotifier(null);

  void _onOffCourseCue() {
    if (mounted) setState(() {});
  }

  /// Whether the next-turn pill is the way back to the route.
  bool _offRouteWarned = false;

  void _syncOffRouteWarned() {
    final now =
        _statsNotifier.value.routeProgress?.state == cm.RouteState.offRoute &&
            !_routeOffRouteQuiet;
    if (now != _offRouteWarned && mounted) {
      setState(() => _offRouteWarned = now);
    }
  }

  /// The big message over the map while it shows; null hides it.
  final ValueNotifier<String?> _courseCue = ValueNotifier(null);
  Timer? _courseCueTimer;

  /// The runner stopped a course whose timing had started before the board
  /// would time it; the finished summary says so.
  bool _courseStoppedShort = false;

  /// The recording stopped on a course the board times only as it ends (its
  /// last stretch in the finish box or within the slack short of it), so no
  /// live fix said "Finished!": the course time, for the finished summary.
  double? _courseSettledSeconds;

  /// Whether live course timing started, and finished, at any point in this
  /// recording: what `metadata.course_timing` says at the final save.
  bool _courseEverStarted = false;
  bool _courseEverFinished = false;

  /// The followed route's park course, read as the route is chosen so its
  /// start and finish boxes are on the map before Start; null when the route
  /// is no course's or the read failed.
  ({String routeId, FollowedCourse course})? _followedCourse;
  int _followedCourseLoad = 0;

  FollowedCourse? _followedCourseFor(String? routeId) {
    final followed = _followedCourse;
    return followed != null && followed.routeId == routeId
        ? followed.course
        : null;
  }

  Future<FollowedCourse?> _readCourseForRoute(String routeId) =>
      readFollowedCourse(routeId,
          lookup: widget.liveCourseLookup,
          fetchListing: widget.apiClient?.fetchParkCourseForRoute);

  /// The park courses near the runner for the Look around map (issue
  /// #1630); none without a backend.
  late final GlanceCourseSource? _glanceCourses = widget.apiClient == null
      ? null
      : GlanceCourseSource.api(widget.apiClient!, widget.preferences);

  /// The nearby read behind the idle map's course chip (#1661); none
  /// without a backend, or with a race loaded.
  NearbyCourseRead? get _preRunCourseRead {
    final api = widget.apiClient;
    if (api == null || _raceCourse != null) return null;
    return (lat, lng) => readNearbyCourses(api, lat, lng);
  }

  /// What the idle page's last good read said about the group runs on park
  /// courses the runner is going to; null when none has succeeded.
  GoingCourseRuns? _goingCourseRuns;

  /// Whether the server will count this silent time through a group run;
  /// null when the phone cannot tell.
  bool? _isGroupRunTime(LiveCourseCandidate candidate, DateTime? startedAt) {
    final going = _goingCourseRuns;
    final courseId = candidate.courseId;
    if (going == null ||
        courseId == null ||
        startedAt == null ||
        going.userId != widget.apiClient?.userId) {
      return null;
    }
    return going.counts(courseId: courseId, startedAt: startedAt);
  }

  /// The read behind the idle page's group run course (#1627): the soonest
  /// group run on an open course the runner is going to and could be
  /// starting now. None without a backend, or with a race loaded.
  GroupRunCourseRead? get _preRunGroupRunRead {
    final api = widget.apiClient;
    if (api == null || _raceCourse != null) return null;
    return () async {
      final userId = api.userId;
      final readAt = DateTime.now();
      final going = await widget.social
          .fetchGoingOccurrences(
            window: eventCourseRunIdleLead,
            startedWithin: eventCourseRunAfter,
          )
          .timeout(kBackendLoadTimeout);
      _goingCourseRuns = GoingCourseRuns(
        userId: userId,
        readAt: readAt,
        runs: [
          for (final event in going)
            if (event.parkCourse case final course?)
              (courseId: course.id, start: event.nextInstanceStart),
        ],
      );
      final now = DateTime.now();
      for (final event in going) {
        final course = event.parkCourse;
        if (course == null ||
            !eventCourseOfferedOnIdleRun(
              start: event.nextInstanceStart,
              courseStatus: course.status,
              now: now,
            )) {
          continue;
        }
        // The event carries the course's name and status, not its route.
        final found = await api
            .fetchParkCourseById(course.id)
            .timeout(kBackendLoadTimeout);
        if (found == null) return null;
        return GroupRunCourse(
          listing: found.course,
          eventTitle: event.row.title,
          startsAt: event.nextInstanceStart,
        );
      }
      return null;
    };
  }

  bool _nearbyCourseLoading = false;

  /// The chip's "Run it": reads the course's route as the course page's Run
  /// this course does and follows it. Start never waits on the read: a run
  /// started while it loads follows the course when it lands, in the
  /// countdown or the recording ([_setFollowedRoute] takes all three), so a
  /// course the runner chose is not dropped in silence. A failure says so,
  /// with Retry.
  Future<void> _runNearbyCourse(cm.ParkCourseListing course) async {
    final api = widget.apiClient;
    final routeId = course.course.routeId;
    if (api == null || routeId == null || _nearbyCourseLoading) return;
    _nearbyCourseLoading = true;
    try {
      final viewable = await loadParkCourseRoute(api, routeId);
      final route = viewable?.route;
      if (viewable == null || route == null || viewable.waypoints.length < 2) {
        throw StateError('course route $routeId has no line to follow');
      }
      if (!mounted) return;
      final running = _state == _ScreenState.idle ||
          _state == _ScreenState.countdown ||
          _state == _ScreenState.recording ||
          _state == _ScreenState.paused;
      // Another route or a race chosen meanwhile is the runner's later word.
      if (!running || _selectedRoute != null || _raceCourse != null) return;
      unawaited(WatchParkCourses().courseNavigated(course));
      _setFollowedRoute(publicRouteStartTarget(route, viewable.waypoints));
    } catch (e) {
      debugPrint('nearby course load failed: $e');
      if (!mounted) return;
      if (_state == _ScreenState.idle) {
        showTopBanner(
          context,
          _l10n.parksRunThisCourseFailed,
          actionLabel: _l10n.errorStateRetry,
          onAction: () => _runNearbyCourse(course),
        );
      } else {
        _showRunNotice(_l10n.parksRunThisCourseFailed);
      }
    } finally {
      _nearbyCourseLoading = false;
    }
  }

  /// The stored walk to the followed course's start line, for the map.
  List<({double lat, double lng})>? get _courseWalkIn => _raceCourse != null
      ? null
      : _followedCourseFor(_selectedRoute?.id)?.walkIn;

  /// Reads the followed route's park course for the map. L4: a failure
  /// leaves the map without boxes and nothing else.
  Future<void> _lookUpFollowedCourse() async {
    final load = ++_followedCourseLoad;
    final routeId = _selectedRoute?.id;
    if (routeId == null) {
      if (_followedCourse != null) setState(() => _followedCourse = null);
      return;
    }
    if (_followedCourseFor(routeId) != null) return;
    try {
      final course = await _readCourseForRoute(routeId);
      if (!mounted ||
          load != _followedCourseLoad ||
          _selectedRoute?.id != routeId) {
        return;
      }
      setState(() => _followedCourse =
          course == null ? null : (routeId: routeId, course: course));
    } catch (e) {
      debugPrint('followed course lookup failed: $e');
    }
  }

  /// The start and finish boxes of the course being timed or followed, for
  /// the map. A race draws its own lines instead.
  ({Gate start, Gate finish})? get _courseBoxes {
    if (_raceCourse != null) return null;
    final segment =
        _liveCourse?.segment ?? _followedCourseFor(_selectedRoute?.id)?.geometry;
    final s = segment?.startGate;
    final e = segment?.endGate;
    if (s == null || e == null || !gateUsable(s) || !gateUsable(e)) {
      return null;
    }
    return (start: s, finish: e);
  }

  /// Reads the followed route's park course for this recording. Every
  /// failure leaves the recording untimed live and nothing else.
  Future<void> _loadLiveCourse() async {
    final load = ++_liveCourseLoad;
    _liveCourse = null;
    _liveCourseSettled = false;
    final routeId = _selectedRoute?.id;
    if (routeId == null) {
      _liveCourseSettled = true;
      return;
    }
    try {
      // Read when the route was chosen, so a start with no signal still
      // times the course.
      final followed =
          _followedCourseFor(routeId) ?? await _readCourseForRoute(routeId);
      if (!mounted || load != _liveCourseLoad || followed == null) return;
      _followedCourse = (routeId: routeId, course: followed);
      final course = LiveCourseTracker.forSegment(followed.geometry,
          activityType: _activityType.name);
      if (course != null && _resumedLine.isNotEmpty) {
        course.offer(_resumedLine);
      }
      _liveCourse = course;
      _armCourseWalk(followed.walkIn);
      _liveCourseName = course == null ? null : followed.name;
      if (course?.phase == LiveCoursePhase.waiting) _onCourseArmed();
      if (course != null) unawaited(_loadLineSpread(followed.courseId, course));
    } catch (e) {
      debugPrint('live course lookup failed: $e');
    } finally {
      if (load == _liveCourseLoad) _liveCourseSettled = true;
    }
  }

  /// Reads how widely runners' GPS spreads sideways of [tracker]'s course
  /// line, so its off-course warning allows that much more where the line
  /// runs under trees or down a canyon (#1588). L4: offline, a failed read
  /// or a course with no survey leaves the warning as it was.
  Future<void> _loadLineSpread(
      String? courseId, LiveCourseTracker tracker) async {
    final api = widget.apiClient;
    if (courseId == null || api == null) return;
    try {
      final spread =
          CourseLineSpread(await api.fetchParkCourseLineSpread(courseId));
      if (!spread.isEmpty) tracker.lineSpread = spread;
    } catch (e) {
      debugPrint('course line spread read failed: $e');
    }
  }

  /// Looks for park courses starting near a run that chose none, once at
  /// the first fix and, when that finds none or fails, once more
  /// [kLiveCourseSecondLookM] in, and hands them to [_courseDetector]. Every
  /// failure is silent: the run records as before and the server still
  /// times it after upload.
  Future<void> _lookForNearbyCourse(double lat, double lng) async {
    final load = _liveCourseLoad;
    _courseLookInFlight = true;
    _courseLooks++;
    try {
      final candidates = await _nearbyCourseCandidates(lat, lng);
      if (candidates == null) return;
      _courseLookFailed = false;
      if (!mounted || load != _liveCourseLoad || _liveCourse != null) return;
      // A read that answers after Stop missed the settle: the stop's own
      // read replays the line instead.
      if (_stopRequested) return;
      final detector =
          LiveCourseDetector(candidates, activityType: _activityType.name);
      if (detector.isEmpty) return;
      if (_resumedLine.isNotEmpty) detector.offer(_resumedLine);
      _courseDetector = detector;
    } catch (e) {
      _courseLookFailed = true;
      debugPrint('nearby course lookup failed: $e');
    } finally {
      if (load == _liveCourseLoad) _courseLookInFlight = false;
    }
  }

  /// The courses starting near a point, or null with nothing to ask. Bounded
  /// as the idle page's read is, so a request that never answers still frees
  /// the next look.
  Future<List<LiveCourseCandidate>?> _nearbyCourseCandidates(
      double lat, double lng) async {
    final lookup = widget.liveCourseNearbyLookup;
    if (lookup != null) return lookup(lat, lng).timeout(kBackendLoadTimeout);
    final api = widget.apiClient;
    if (api == null) return null;
    final listings =
        await readNearbyCourses(api, lat, lng).timeout(kBackendLoadTimeout);
    return nearbyCourseCandidates(listings, lat, lng);
  }

  /// A run whose nearby-course reads failed, or whose read is still out at
  /// Stop, has no detector, so its summary would offer nothing for a course
  /// the server goes on to time. One more read as it stops, with the whole
  /// line replayed, gives the summary the answer run detail gets. L4 and
  /// never awaited: the save does not wait on it, and a failure leaves the
  /// summary as it was.
  Future<void> _lookForCoursesAtStop(
      List<cm.Waypoint> track, String? followedRouteId) async {
    final load = _liveCourseLoad;
    try {
      final start = track.first;
      final candidates = await _nearbyCourseCandidates(start.lat, start.lng);
      if (candidates == null) return;
      _courseLookFailed = false;
      if (!mounted ||
          load != _liveCourseLoad ||
          _liveCourse != null ||
          _courseDetector != null) {
        return;
      }
      final detector =
          LiveCourseDetector(candidates, activityType: _activityType.name);
      if (detector.isEmpty) return;
      detector.offer(track);
      detector.settle(track);
      final covered = _coveredBy(detector, followedRouteId);
      setState(() {
        _courseDetector = detector;
        _coveredCourses = covered;
      });
    } catch (e) {
      debugPrint('nearby course lookup at stop failed: $e');
    }
  }

  List<CoveredCourse> _coveredBy(
          LiveCourseDetector detector, String? followedRouteId) =>
      [
        for (final t in detector.times)
          if (followedRouteId == null || t.candidate.routeId != followedRouteId)
            (
              name: t.candidate.name,
              timeSeconds: t.timeSeconds,
              segmentId: t.candidate.segmentId,
              routeId: t.candidate.routeId,
              groupRun: _isGroupRunTime(t.candidate, t.startedAt),
            ),
      ];

  /// Feeds the line to the chosen course, whose events reach the screen, or
  /// to the nearby courses of a run that chose none, which have none. L4:
  /// called inside its own try/catch.
  void _offerLiveCourse(List<cm.Waypoint> track, double distanceMetres) {
    final course = _liveCourse;
    if (course == null) {
      final detector = _courseDetector;
      if (detector != null) {
        detector.offer(track);
        return;
      }
      final pos = track.isEmpty ? null : track.last;
      final mayLook = _liveCourseSettled &&
          !_courseLookInFlight &&
          pos != null &&
          (_courseLooks == 0 ||
              (_courseLooks == 1 && distanceMetres >= kLiveCourseSecondLookM));
      if (mayLook) unawaited(_lookForNearbyCourse(pos.lat, pos.lng));
      return;
    }
    for (final event in course.offer(track)) {
      _onLiveCourseEvent(event);
    }
    _followCourseWalk();
  }

  /// The follower of [walk], kept while the walk is the same. L4, as
  /// [_followCourseWalk]: a walk that cannot be measured leaves the chip the
  /// straight line and the course timed.
  CourseWalkLeft? _courseWalkLeftFor(List<({double lat, double lng})>? walk) {
    if (listEquals(walk, _courseWalkLeftOf)) return _courseWalkLeft;
    _courseWalkLeftOf = walk;
    _courseWalkLeft = null;
    try {
      _courseWalkLeft = CourseWalkLeft.of(walk);
    } catch (e) {
      debugPrint('course walk measure failed: $e');
    }
    return _courseWalkLeft;
  }

  /// Follows [walk] for the recording: on from where the page before Start
  /// had the runner, or along the line already recorded.
  void _armCourseWalk(List<({double lat, double lng})>? walk) {
    _courseWalkToStartM = null;
    final left = _courseWalkLeftFor(walk);
    try {
      if (_track.isNotEmpty && _liveCourse?.phase == LiveCoursePhase.waiting) {
        left?.retrace([
          for (final p in _track)
            if (!p.offTrack) (lat: p.lineLat, lng: p.lineLng),
        ]);
      }
    } catch (e) {
      left?.reset();
      debugPrint('course walk retrace failed: $e');
    }
    _followCourseWalk();
  }

  /// Reads the distance to the start along the stored walk for the latest
  /// fix, on the fix rather than in build, which a locked phone never runs.
  void _followCourseWalk() {
    final walk = _courseWalkLeft;
    if (walk == null) return;
    try {
      final at = _liveCourse?.progress;
      if (at is CourseToStart && _raceCourse == null) {
        _courseWalkToStartM = walk.toStartM(at);
      } else {
        _courseWalkToStartM = null;
        if (at is CourseToFinish) walk.reset();
      }
    } catch (e) {
      _courseWalkToStartM = null;
      debugPrint('course walk distance failed: $e');
    }
  }

  /// Long-course mode: sparse receiver fixes mid-course, full rate near the
  /// start, the finish and every checkpoint ([LongCourseRateSwitch]). Off
  /// unless the runner turned it on and the recorder has a receiver stream.
  void _updateLongCourseRate(List<cm.Waypoint> track) {
    final recorder = _recorder;
    final last = track.isEmpty ? null : track.last;
    _longCourseRate.onFix(
      setInterval: recorder != null && recorder.hasReceiverStream
          ? recorder.setReceiverFixInterval
          : null,
      enabled: widget.preferences.longCourseSparseFixes && !_stopRequested,
      course: _liveCourse,
      last: last == null ? null : (lat: last.lat, lng: last.lng),
    );
  }

  void _restoreFullFixRate() =>
      _longCourseRate.restoreFull(_recorder?.setReceiverFixInterval);

  /// The off-course sentence for [course], or null while it is on course.
  String? _offCourseMessage(LiveCourseTracker course) {
    if (!course.offCourse) return null;
    final next = course.nextCheckpoint;
    return next == null
        ? _l10n.runCourseOffCourseLine
        : _l10n.runCourseOffCourseCheckpoint(next);
  }

  /// The one off-route handler, for a followed route and a timed park course
  /// alike: on leaving, a buzz, the way back spoken and read to screen
  /// readers; the same again as a reminder while the runner stays away; and
  /// "back on route" on return. While a course is timed its tracker says
  /// whether the runner is off and the sentence names its next checkpoint;
  /// otherwise the route model does, with the one distance the banner and
  /// the chip show.
  void _watchOffRoute(RunSnapshot snapshot) {
    final progress = snapshot.routeProgress;
    final course = _liveCourse;
    final timed = course != null && course.phase == LiveCoursePhase.timing;
    final state = progress?.state;
    if (_stopRequested ||
        (!timed &&
            state != cm.RouteState.following &&
            state != cm.RouteState.offRoute)) {
      // Not on a route yet, finished it, or following none: there is nothing
      // to come back to, so a departure in progress ends without a word.
      _offRouteWatch.reset();
      return;
    }
    final off = timed ? course.offCourse : state == cm.RouteState.offRoute;
    final event = _offRouteWatch.update(off: off, elapsed: snapshot.elapsed);
    if (event == null) return;
    final unit = widget.preferences.unit;
    final String? Function() sentence;
    if (event == OffRouteEvent.back) {
      final message = timed ? _l10n.ttsBackOnCourse : _l10n.ttsBackOnRoute;
      sentence = () => _offRouteWatch.off ? null : message;
      try {
        _showRunNotice(message);
      } catch (e) {
        debugPrint('back-on-route notice failed: $e');
      }
    } else {
      sentence = () {
        if (!_offRouteWatch.off) return null;
        final timedCourse = _liveCourse;
        if (timedCourse != null &&
            timedCourse.phase == LiveCoursePhase.timing) {
          return _offCourseMessage(timedCourse);
        }
        final now = _routeProgress;
        if (now == null || now.state != cm.RouteState.offRoute) return null;
        return offRouteUtterance(
            now.offRouteM, wayBackSide(now.back?.turnDeg), unit);
      };
      try {
        _runHaptic(RunHapticPattern.paceSpeedUp);
      } catch (e) {
        debugPrint('off-route haptic failed: $e');
      }
    }
    try {
      if (widget.preferences.audioCues &&
          widget.preferences.voiceCueEnabled(VoiceCue.offRoute)) {
        _announceRouteCue('offRouteCue', sentence);
      }
    } catch (e) {
      debugPrint('off-route cue failed: $e');
    }
    try {
      final message = sentence();
      if (message != null) _announceA11yState(message);
    } catch (e) {
      debugPrint('off-route announce failed: $e');
    }
  }

  /// Speaks what [RouteVoice] decides for this fix: a turn, worded with the
  /// distance that is true when it is spoken and dropped if the turn has been
  /// passed by then, and the end of the route or of a lap, said once.
  void _followRouteCues(RunSnapshot snapshot) {
    final voice = _routeVoice;
    final progress = snapshot.routeProgress;
    final at = _routeFix;
    if (voice == null || progress == null || at == null) return;
    final unit = widget.preferences.unit;
    final speak = widget.preferences.audioCues &&
        widget.preferences.turnByTurnCues &&
        !_stopRequested;
    for (final cue in voice.update(progress, at)) {
      final turn = cue.turn;
      if (turn != null) {
        if (!speak) continue;
        _latestTurnCue = cue;
        _announceRouteCue('routeTurnCue', () {
          if (!identical(cue, _latestTurnCue)) return null;
          final d = voice.distanceTo(cue);
          if (d == null) return null;
          return turnUtterance(
            turn.direction,
            distanceM: cue.atTurn || d <= kAtTurnM ? null : d,
            then: turn.then,
            unit: unit,
          );
        });
        continue;
      }
      final lap = cue.lap;
      final message = lap == null
          ? _l10n.ttsRouteComplete
          : _l10n.ttsRouteLapComplete(lap);
      try {
        _showRunNotice(message);
      } catch (e) {
        debugPrint('route complete notice failed: $e');
      }
      try {
        if (speak) {
          _announceRouteCue('routeCompleteCue', () => message);
        }
      } catch (e) {
        debugPrint('route complete cue failed: $e');
      }
      try {
        _announceA11yState(message);
      } catch (e) {
        debugPrint('route complete announce failed: $e');
      }
    }
  }

  /// Shows [message] in the top overlay's notice slot for a few seconds.
  void _showRunNotice(String message,
      {Duration duration = const Duration(seconds: 4)}) {
    if (!mounted) return;
    _runNoticeTimer?.cancel();
    _runNotice.value = message;
    _runNoticeTimer = Timer(duration, () => _runNotice.value = null);
  }

  /// The checkpoints to draw on the live map: numbered, and ticked once the
  /// attempt has passed them. Empty when no course is timed live.
  List<LiveCheckpointMark> _liveCheckpointMarks() {
    try {
      final course = _liveCourse;
      if (course == null) return const [];
      final passed = course.checkpointsPassed;
      return [
        for (final (i, c) in course.segment.checkpoints.indexed)
          LiveCheckpointMark(
              lat: c.lat, lng: c.lng, number: i + 1, passed: i < passed),
      ];
    } catch (e) {
      debugPrint('live checkpoint marks failed: $e');
      return const [];
    }
  }

  /// The chosen course's timing started, or the board would now time it.
  /// Each effect is its own L4 step: none can touch the recording, and none
  /// stops the others.
  void _onLiveCourseEvent(LiveCourseEvent event) {
    if (!mounted || _stopRequested) return;
    // Leaving and rejoining the line is the one off-route handler's
    // ([_watchOffRoute]), which reads the tracker after every fix.
    if (event.kind == LiveCourseEventKind.offCourse ||
        event.kind == LiveCourseEventKind.backOnCourse) {
      return;
    }
    if (event.kind == LiveCourseEventKind.checkpoint) {
      _onCourseCheckpoint(event);
      return;
    }
    if (event.kind == LiveCourseEventKind.missedCheckpoint) {
      _onMissedCheckpoint(event);
      return;
    }
    final finished = event.kind == LiveCourseEventKind.finished;
    _courseEverStarted = true;
    if (finished) _courseEverFinished = true;
    final name = _liveCourseName;
    final message = finished
        ? _l10n.runCourseFinished(formatEffortTime(event.timeSeconds!))
        : name != null
            ? _l10n.runCourseTimingStartedNamed(name)
            : _l10n.runCourseTimingStarted;
    try {
      _runHaptic(finished
          ? RunHapticPattern.workoutComplete
          : RunHapticPattern.stepWork);
    } catch (e) {
      debugPrint('course timing haptic failed: $e');
    }
    try {
      if (_courseVoiceOn) {
        _ttsCue('courseTimingCue',
            () => widget.audioCues.announceGuidedCue(message));
      }
    } catch (e) {
      debugPrint('course timing cue failed: $e');
    }
    try {
      _courseCue.value = message;
      _courseCueTimer?.cancel();
      _courseCueTimer = Timer(
        finished ? const Duration(seconds: 12) : const Duration(seconds: 5),
        () {
          if (mounted) _courseCue.value = null;
        },
      );
    } catch (e) {
      debugPrint('course timing card failed: $e');
    }
    try {
      _announceA11yState(message);
    } catch (e) {
      debugPrint('course timing announce failed: $e');
    }
  }

  /// Whether the park course cues speak: voice on, and the runner has not
  /// turned off the park course cue under Voice cues (#1438). Read per cue,
  /// so a change in Settings mid-run takes effect at the next one.
  bool get _courseVoiceOn =>
      widget.preferences.audioCues &&
      widget.preferences.voiceCueEnabled(VoiceCue.parkCourse);

  /// A checkpoint passed ("Checkpoint 2 of 6"), on a course timed live
  /// (#1438). Each effect is its own L4 step: none can touch the
  /// recording, and none stops the others.
  void _onCourseCheckpoint(LiveCourseEvent event) {
    final number = event.checkpoint;
    final count = event.checkpointCount;
    if (number == null || count == null) return;
    final message = _l10n.runCourseCheckpoint(number, count);
    try {
      _runHaptic(RunHapticPattern.stepWork);
    } catch (e) {
      debugPrint('course checkpoint haptic failed: $e');
    }
    try {
      if (_courseVoiceOn) {
        _ttsCue('courseCheckpointCue',
            () => widget.audioCues.announceGuidedCue(message));
      }
    } catch (e) {
      debugPrint('course checkpoint cue failed: $e');
    }
    try {
      _announceA11yState(message);
    } catch (e) {
      debugPrint('course checkpoint announce failed: $e');
    }
  }

  /// The runner got past a checkpoint without passing it, or entered the
  /// finish box without it (#1438): the board will not time the run unless
  /// they go back. Warned with a buzz, the course card for 8 s, a
  /// screen-reader announcement and, under the park course voice toggle,
  /// spoken. Each effect is its own L4 step.
  void _onMissedCheckpoint(LiveCourseEvent event) {
    final number = event.checkpoint;
    if (number == null) return;
    final message = _l10n.runCourseMissedCheckpoint(number);
    try {
      _runHaptic(RunHapticPattern.paceSpeedUp);
    } catch (e) {
      debugPrint('missed checkpoint haptic failed: $e');
    }
    try {
      if (_courseVoiceOn) {
        _ttsCue('courseMissedCheckpointCue',
            () => widget.audioCues.announceGuidedCue(message));
      }
    } catch (e) {
      debugPrint('missed checkpoint cue failed: $e');
    }
    try {
      _courseCue.value = message;
      _courseCueTimer?.cancel();
      _courseCueTimer = Timer(const Duration(seconds: 8), () {
        if (mounted) _courseCue.value = null;
      });
    } catch (e) {
      debugPrint('missed checkpoint card failed: $e');
    }
    try {
      _announceA11yState(message);
    } catch (e) {
      debugPrint('missed checkpoint announce failed: $e');
    }
  }

  /// The top chip's two lines. On a course the route's figure is wrong (it
  /// runs to the end of the route line, the walk-in from the car park
  /// included), so the course speaks; otherwise the route model does.
  RouteChipText? _topChip(cm.RouteProgress? progress) {
    String short(double m) => UnitFormat.shortDistance(m, _unit);
    final course = _liveCourse;
    if (course?.phase == LiveCoursePhase.finished) return null;
    // Until timing starts the runner reads the hint on reaching the box, not
    // only at Start.
    final hint = course?.phase == LiveCoursePhase.waiting
        ? _l10n.runCourseTimingHint
        : null;
    return switch (course?.progress) {
      CourseToStart(:final metres) => (
          label: _l10n.runCourseToStart(short(_courseWalkToStartM ?? metres)),
          hint: hint,
          name: null,
        ),
      CourseInStartBox() =>
        (label: _l10n.runCourseInStartBox, hint: hint, name: null),
      CourseToFinish(:final metres) => (
          label: _l10n.runRouteRemaining(short(metres)),
          hint: hint,
          name: _liveCourseName,
        ),
      null => routeChipText(_l10n, progress, _unit),
    };
  }

  /// The course time starts on leaving the start box, not at Start.
  void _onCourseArmed() {
    if (!mounted || _stopRequested) return;
    final message = _l10n.runCourseTimingHint;
    try {
      if (_courseVoiceOn) {
        _ttsCue('courseTimingHint',
            () => widget.audioCues.announceGuidedCue(message));
      }
    } catch (e) {
      debugPrint('course timing hint cue failed: $e');
    }
    try {
      _announceA11yState(message);
    } catch (e) {
      debugPrint('course timing hint announce failed: $e');
    }
  }

  /// The route's off-route banner stands down while a followed course is
  /// timed: the course's own sentence, which names the checkpoint to head
  /// for, takes its place. Before the route is joined there is nothing to
  /// stand down, because the route model does not call that off route.
  bool get _routeOffRouteQuiet =>
      _liveCourse?.phase == LiveCoursePhase.timing;

  void _clearLiveCourse() {
    _liveCourseLoad++;
    _liveCourse = null;
    _liveCourseName = null;
    _courseWalkLeft = null;
    _courseWalkLeftOf = null;
    _courseWalkToStartM = null;
    _liveCourseSettled = false;
    _courseDetector = null;
    _coveredCourses = const [];
    _courseLooks = 0;
    _courseLookFailed = false;
    _courseLookInFlight = false;
    _restoreFullFixRate();
    _offCourseCue.value = null;
    _courseCueTimer?.cancel();
    _courseCueTimer = null;
    _courseCue.value = null;
    _courseStoppedShort = false;
    _courseSettledSeconds = null;
    _courseEverStarted = false;
    _courseEverFinished = false;
    _resumedLine = const [];
  }

  /// The summary's Done. A clean, synced finish that earned a moment may ask
  /// for a store rating, after the screen has gone back to idle; a Log-run
  /// action over the summary (the runner is starting another) never does
  /// (decisions § 2685).
  void _doneFromSummary() {
    final run = _finishedRun;
    final clean = run != null &&
        _synced &&
        _syncError == null &&
        run.metadata?[cm.MetadataKeys.isDnf] != true;
    ReviewMoment? moment;
    var completedRuns = 0;
    if (clean) {
      final runs = widget.runStore.runs;
      completedRuns = runs.length;
      moment = ReviewPromptPolicy.momentFor(
        courseFinished: _courseSettledSeconds != null && !_courseStoppedShort,
        milestone: localMilestone(run, runs),
        completedRuns: completedRuns,
      );
    }
    _discard();
    final prompter = widget.reviewPrompter ?? appReviewPrompter;
    unawaited(prompter.maybeAsk(
      moment: moment,
      // A disposed screen reads as recording: nothing is asked over a page
      // the runner has left.
      isRecording: () => !mounted || _state != _ScreenState.idle,
      hadError: !clean,
      completedRuns: completedRuns,
    ));
  }

  /// A Log-run action over the finished summary: the same exit as its Done.
  void _onSummaryDismissRequest() {
    if (!mounted || _state != _ScreenState.finished) return;
    _discard();
  }

  void _onPendingArmGuidedRun() {
    final id = pendingArmGuidedRun.value;
    if (id == null) return;
    if (!mounted) return;
    // Spent on arrival even when it can't be honoured. Holding it would make
    // a second tap on the SAME run a no-op notifier write (the value never
    // changes, so no listener fires), and arming mid-recording rewinds the
    // cue cursor, replaying every mark the runner has already passed in one
    // burst on the next tick.
    pendingArmGuidedRun.value = null;
    if (_state != _ScreenState.idle) {
      debugPrint('pendingArmGuidedRun dropped: state=$_state');
      return;
    }
    final guided = findGuidedRun(_l10n, id);
    if (guided == null) {
      debugPrint('pendingArmGuidedRun dropped: unknown id=$id');
      return;
    }
    _armGuidedRun(guided);
  }

  /// Build a [WorkoutRunner] from the incoming planned workout — its
  /// `structure` jsonb plus the plan's `paces` bag — so the run starts
  /// already aware of its first step.
  Future<void> _maybePreloadWorkoutRunner() async {
    final wo = widget.initialWorkout;
    if (wo == null) return;
    final paces = await _planPacesFor(wo);
    if (!mounted) return;
    final steps = expandPlanWorkoutSteps(wo, paces: paces);
    if (steps.isEmpty) return;
    final runner = WorkoutRunner(steps: steps);
    _workoutEventsSub = runner.events.listen(_onWorkoutEvent);
    setState(() {
      _workoutRunner = runner;
      _activeWorkoutId = wo.id;
      _activeWorkoutRow = wo;
    });
    _publishWorkoutBand();
    if (paces == null && workoutUsesPlanPaces(wo)) {
      showTopBanner(context, _l10n.runWorkoutPacesUnread,
          duration: kTopBannerMaxDuration);
    }
  }

  /// The paces of [wo]'s plan, or null when they could not be read, which a
  /// plan the server has no row for counts as. Then the plan this phone already
  /// holds answers, when it has the workout. Both reads together end within
  /// [_startCheckWait], because a Start waits on them: the paces are a hint on
  /// the run, never a reason to hold it back (decisions § 3452).
  Future<Map<String, int>?> _planPacesFor(PlanWorkoutRow wo) async {
    try {
      final plan = await widget.training
          .fetchPlanForWorkout(wo)
          .timeout(kBackendLoadTimeout)
          .timeout(_startCheckWait - _savedPlanWait);
      if (plan != null) return planPaceBag(plan);
      debugPrint('no plan found for ${wo.id}');
    } catch (e) {
      debugPrint('fetchPlanForWorkout failed for ${wo.id}: $e');
    }
    var held = _planOverview;
    try {
      held ??= await widget.training
          .savedActiveOverview()
          .timeout(_savedPlanWait);
    } catch (e) {
      debugPrint('saved plan read failed: $e');
    }
    return held != null && held.weeks.any((w) => w.id == wo.weekId)
        ? planPaceBag(held.plan)
        : null;
  }

  void _onWorkoutEvent(WorkoutExecEvent e) {
    // Every announceX returns a Future and can reject if the TTS engine
    // hasn't initialised (Play Services TTS update mid-run, missing
    // language pack on a fresh install). The synchronous try/catch
    // we used to use only caught sync throws — async rejections leaked
    // out as unhandled errors. _ttsCue() does the unawaited+catchError
    // dance so the cue is fire-and-forget but the rejection is logged
    // instead of escaping.
    //
    // The buzz sits outside every voice gate: it is the cue that still
    // reaches a runner with the audio off or the voice set to minimal.
    _runHaptic(stepHapticFor(e));
    if (e is StepTransitionEvent) {
      _publishWorkoutBand();
      if (widget.preferences.audioCues && _workoutCuesEnabled) {
        _ttsCue(
            'announceWorkoutStepTransition',
            () => widget.audioCues
                .announceWorkoutStepTransition(e.step, widget.preferences.unit));
      }
    } else if (e is StepProgressEvent) {
      // Chatty in-rep progress ("halfway", "ten seconds to go") — dropped
      // in minimal voice-feedback mode (round-5 older).
      if (widget.preferences.audioCues && _workoutCuesEnabled && _voiceVerbose) {
        _ttsCue(
            'announceWorkoutStepProgress',
            () => widget.audioCues.announceWorkoutStepProgress(
                e.kind, widget.preferences.unit));
      }
    } else if (e is PaceDriftEvent) {
      // Pace-drift nudge — also dropped in minimal mode.
      if (widget.preferences.audioCues && _workoutCuesEnabled && _voiceVerbose) {
        _ttsCue(
            'announceWorkoutPaceDrift',
            () => widget.audioCues
                .announceWorkoutPaceDrift(e, widget.preferences.unit));
      }
    } else if (e is WorkoutCompleteEvent) {
      _publishWorkoutBand();
      if (widget.preferences.audioCues && _workoutCuesEnabled) {
        _ttsCue('announceWorkoutComplete',
            () => widget.audioCues.announceWorkoutComplete());
      }
    } else if (e is WorkoutAbandonedEvent) {
      _publishWorkoutBand();
    }
  }

  /// Fire-and-forget vibration cue, gated on the per-device setting.
  /// [RunHapticsBridge.play] swallows its own failures.
  void _runHaptic(RunHapticPattern? pattern) {
    if (pattern == null || !widget.preferences.hapticFeedback) return;
    unawaited(_runHaptics.play(pattern));
  }

  /// Fire-and-forget TTS announcement. Wraps both synchronous and
  /// asynchronous failures so a TTS-engine fault never escapes as an
  /// unhandled error.
  /// A scheduled GO's countdown, spoken at 10, 5, 3, 2, 1 seconds while the
  /// run screen is open (#1306 m4). Voice cues off means silence.
  void _speakRaceCountdown(int secondsLeft) {
    if (!widget.preferences.audioCues) return;
    _ttsCue('raceCountdown',
        () => widget.audioCues.announceGuidedCue('$secondsLeft'));
  }

  void _ttsCue(String label, Future<void> Function() invoke) {
    try {
      unawaited(invoke().catchError((Object e) {
        debugPrint('$label failed (async): $e');
      }));
    } catch (e) {
      debugPrint('$label failed (sync): $e');
    }
  }

  /// The pace dot for the current workout step: where a runner on the
  /// step's target pace would be, setting off from the place on the route
  /// the step began. Null (and the map draws no dot) with no workout, no
  /// followed route, an unpaced step, or a step the runner has not been on
  /// the route for.
  cm.Waypoint? _computeGhostPosition() {
    final runner = _workoutRunner;
    final line = _routeVoice?.line;
    if (runner == null || line == null) return null;
    final step = runner.currentStep;
    if (step == null) return null;
    return workoutGhostPosition(
      line: line,
      step: step,
      anchor: _ghostAnchor,
      stepElapsed: runner.stepElapsed,
    );
  }

  void _publishWorkoutBand() {
    final runner = _workoutRunner;
    if (runner == null) {
      _workoutBand.value = WorkoutBandState.empty;
      return;
    }
    final step = runner.currentStep;
    _workoutBand.value = WorkoutBandState(
      step: step,
      totalSteps: runner.steps.length,
      currentIndex: runner.currentStepIndex,
      progress: runner.progressFraction,
      remainingMetres: runner.stepRemainingMetres,
      remainingDuration: runner.stepRemainingDuration,
      actualPaceSecPerKm: runner.stepLivePaceSecPerKm,
      adherence: runner.paceAdherence,
      complete: runner.isComplete && step == null,
      abandoned: false,
    );
  }

  /// Set once the server's plan read answers, so the saved copy drawn on
  /// mount never overwrites a fresher answer that landed first.
  bool _planFromServer = false;

  Future<void> _showSavedPlanOverview() async {
    try {
      final saved = await widget.training.savedActiveOverview();
      if (!mounted || _planFromServer || saved == null) return;
      setState(() => _planOverview = saved);
    } catch (e) {
      debugPrint('run: saved plan read failed: $e');
    }
  }

  Future<void> _refreshPlanOverview() async {
    try {
      final p = await widget.training.fetchActiveOverview();
      _planFromServer = true;
      if (mounted) setState(() => _planOverview = p);
    } catch (e) {
      // Non-critical — leave the chip on its default if the fetch fails, and
      // log so an upstream API rename doesn't surface only as a missing plan
      // name. See docs/architecture/conventions.md § Layered resilience.
      debugPrint('refresh plan-overview card failed: $e');
    }
  }

  // The training service notifies several times in a row for one action
  // (a plan switch rewrites the plan, its weeks and its workouts). Debounce
  // so we don't fire 3 fetches for one logical change.
  Timer? _trainingDebounce;
  static const _listenerDebounce = Duration(milliseconds: 500);

  void _onTrainingChange() {
    _trainingDebounce?.cancel();
    _trainingDebounce = Timer(_listenerDebounce, () {
      if (mounted) _refreshPlanOverview();
    });
  }

  void _onShownChange() {
    if (widget.shown?.value == true) _onTrainingChange();
    if (widget.shown?.value == false) _disarmIndoor();
  }

  /// An armed indoor run with no belt uses no GPS, so its Start asks nothing
  /// about location. With a belt paired the recorder keeps GPS as the belt's
  /// fallback, and Start makes the checks any belt run gets.
  bool get _indoorSkipsGps => _indoorArmed && !_treadmillPaired;

  /// Nothing but a plain run carries the indoor choice.
  bool get _plainRun =>
      _selectedRoute == null &&
      _workoutRunner == null &&
      widget.raceController?.active == null;

  /// The indoor choice applies only to a Start pressed while its line is on
  /// screen: it is dropped when the page or the app leaves the screen and
  /// when the next run is given a route, course, workout or race. Once a
  /// Start has been pressed the choice is that run's.
  void _disarmIndoor() {
    if (!_indoorArmed || _state != _ScreenState.idle || _startRequested) {
      return;
    }
    if (mounted) {
      setState(() => _indoorArmed = false);
    } else {
      _indoorArmed = false;
    }
  }

  @override
  void didUpdateWidget(covariant RunScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.shown, oldWidget.shown)) {
      oldWidget.shown?.removeListener(_onShownChange);
      widget.shown?.addListener(_onShownChange);
    }
  }

  /// Fires on both `Preferences` changes and `LocalRunStore` updates (e.g.
  /// the 10-second incremental save during a run). Only trigger a rebuild
  /// when the user can actually see the result — during active recording
  /// the screen reads its stats from snapshots, not from the prefs or the
  /// run store, so a full rebuild every 10s would be pure waste.
  void _onPrefsChange() {
    if (!mounted) return;
    if (_state == _ScreenState.recording ||
        _state == _ScreenState.countdown ||
        _state == _ScreenState.paused) {
      return;
    }
    setState(() {});
  }

  /// A failed check does not block: the recorder's own error path still
  /// reports it.
  Future<_GpsStartBlock?> _gpsStartBlock() async {
    if (_treadmillMode || _indoorSkipsGps) return null;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return _GpsStartBlock.servicesOff;
      }
      final p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied) {
        return _GpsStartBlock.permissionNeeded;
      }
      if (p == LocationPermission.deniedForever) {
        return _GpsStartBlock.permissionDenied;
      }
    } catch (e) {
      debugPrint('GPS start check failed: $e');
    }
    return null;
  }

  /// Whether Android would explain a location request, which it does only
  /// between a first refusal and a second. Null when that cannot be read.
  Future<bool?> _locationRationale() async {
    if (defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      return await Permission.location.shouldShowRequestRationale;
    } catch (e) {
      debugPrint('Location rationale check failed: $e');
      return null;
    }
  }

  /// The one question a Start may ask. Location not yet answered gets the
  /// system prompt, once per app session (the shell keeps this page alive);
  /// any answer but a grant holds the start, and the next Start reaches the
  /// dialog. Location off or blocked gets this dialog, and only its "Record
  /// time only" starts a run that can get no fix. Everything else that costs
  /// a run something is said on the idle page's warning line, never here.
  Future<bool> _confirmStartWithoutGps() async {
    // An indoor run was chosen before Start: no fix is expected or asked for.
    _timeOnlyChosen = _indoorSkipsGps;
    final block = await _gpsStartBlock();
    if (block == null) return true;
    if (block == _GpsStartBlock.permissionNeeded && !_locationAsked) {
      _locationAsked = true;
      try {
        final explainedBefore = await _locationRationale();
        final answer = await Geolocator.requestPermission();
        if (answer == LocationPermission.whileInUse ||
            answer == LocationPermission.always) {
          return true;
        }
        // The answer cannot say whether a prompt was shown: a second refusal
        // and a request Android no longer prompts for both come back
        // "denied forever". Android's rationale flag is false on both sides
        // of the request only when no refusal moved it, and only that press,
        // which asked nothing, goes on to the dialog.
        final prompted =
            explainedBefore != false || await _locationRationale() != false;
        if (prompted) return false;
      } catch (e) {
        debugPrint('Location request at Start failed: $e');
      }
    }
    if (!mounted) return false;
    // single-flight: a start check; _beginCountdown's _startRequested drops a second Start.
    final choice = await showDialog<_NoGpsStartChoice>(
      context: context,
      builder: (ctx) {
        final l10n = AppLocalizations.of(ctx);
        return AlertDialog(
          scrollable: true,
          title: Text(l10n.runNoGpsStartTitle),
          content: Text(block == _GpsStartBlock.servicesOff
              ? l10n.runNoGpsStartServicesOffBody
              : l10n.runNoGpsStartPermissionBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l10n.commonCancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, _NoGpsStartChoice.timeOnly),
              child: Text(l10n.runNoGpsStartTimeOnly),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(ctx, _NoGpsStartChoice.openSettings),
              child: Text(l10n.runOpenSettings),
            ),
          ],
        );
      },
    );
    switch (choice) {
      case _NoGpsStartChoice.timeOnly:
        _timeOnlyChosen = true;
        await requestActivityForStepDistance(widget.preRunProbe);
        return true;
      case _NoGpsStartChoice.openSettings:
        try {
          if (block == _GpsStartBlock.servicesOff) {
            await Geolocator.openLocationSettings();
          } else {
            await Geolocator.openAppSettings();
          }
        } catch (e) {
          debugPrint('Opening location settings failed: $e');
        }
        return false;
      case null:
        return false;
    }
  }

  /// The dialog is the discard's one guard (conventions.md § Destructive
  /// actions). Dismissing it keeps the run, as does an unmounted screen,
  /// where nobody can be asked.
  Future<bool> _keepRunWithoutDistance() async {
    if (!mounted) return true;
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final l10n = AppLocalizations.of(ctx);
        return DestructiveAlertDialog(
          scrollable: true,
          title: Text(l10n.runNoDistanceTitle),
          content: Text(l10n.runNoDistanceBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: AppButtonStyles.danger(ctx),
              child: Text(l10n.runDiscard),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n.runNoDistanceSaveTimeOnly),
            ),
          ],
        );
      },
    );
    return discard != true;
  }

  /// L4: an unreadable preference reminds the runner of everything.
  Set<PreRunExtra> _dismissedPreRunLimits() {
    try {
      return {
        for (final extra in PreRunExtra.values)
          if (widget.preferences.preRunLimitDismissed(extra.name)) extra,
      };
    } catch (e) {
      debugPrint('pre-run reminder preferences failed: $e');
      return const {};
    }
  }

  Future<void> _setPreRunLimitDismissed(
      PreRunExtra extra, bool dismissed) async {
    await widget.preferences.setPreRunLimitDismissed(extra.name, dismissed);
    if (mounted) setState(() {});
  }

  /// Where a runner with no route finds one. An extra over Start: a failure to
  /// open leaves the page as it was.
  void _openExploreRoutes() {
    if (!mounted) return;
    unawaited(openFitnessSurface(
      context,
      FitnessTab.routes,
      routesShow: RoutesShow.routes,
      fallbackName: ScreenName.explore,
      fallback: () => ExploreScreen(
        apiClient: widget.apiClient,
        preferences: widget.preferences,
        runStore: widget.runStore,
      ),
    ).catchError((Object e) => debugPrint('open Explore routes failed: $e')));
  }

  Future<void> _selectRoute() async {
    final routes = widget.routeStore.routes;
    // Signed in, the picker can still offer bookmarks and routes added on the
    // web since the last sync.
    if (routes.isEmpty && widget.apiClient?.userId == null) {
      showTopBanner(
        context,
        _l10n.routePickerEmptyNoRoutes,
        actionLabel: _l10n.exploreMapViewRoutes,
        onAction: _openExploreRoutes,
        duration: kTopBannerMaxDuration,
      );
      return;
    }
    final unit = widget.preferences.unit;
    final picked = await pickRoute(context,
        routes: routes,
        unit: unit,
        selected: _selectedRoute,
        store: widget.routeStore,
        api: widget.apiClient,
        turnCues: widget.preferences.audioCues
            ? widget.preferences.turnByTurnCues
            : null,
        onTurnCues: (on) =>
            unawaited(widget.preferences.setTurnByTurnCues(on)));
    if (picked == null || !mounted) return;
    _setFollowedRoute(switch (picked) {
      RoutePicked(:final route) => route,
      NoRoutePicked() => null,
    });
  }

  /// Follow [route], or none with null: the selection, the voice, the recorder
  /// and the cut-offs move together, before a run, in its countdown or while it
  /// records.
  void _setFollowedRoute(cm.Route? route) {
    final changed = !_sameLine(route, _selectedRoute);
    // Picking the route already being followed is no change: starting it again
    // would lose the laps, a departure in progress and an alert still owed.
    // "No route" on a resumed run whose line was lost still drops its link.
    final dropsLostLink = _selectedRoute == null && _resumedRouteId != null;
    if (!changed && _state == _ScreenState.recording && !dropsLostLink) return;
    if (route != null) _disarmIndoor();
    setState(() => _selectedRoute = route);
    _resumedRouteId = null;
    _rebuildRouteVoice();
    _ghostAnchor.reset();
    // The old route's limits must not stand beside the new line while the new
    // markers load.
    if (changed) _dropCutoffLegs();
    _loadCutoffLegs();
    unawaited(_lookUpFollowedCourse());
    if (_state != _ScreenState.idle) _recorder?.followRoute(route);
    if (_state == _ScreenState.recording) _onRouteChangedMidRun(route);
  }

  /// The same route, the same way round, along the same points: an edited one
  /// keeps its id.
  static bool _sameLine(cm.Route? a, cm.Route? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null) return false;
    if (a.id != b.id || a.reversed != b.reversed) return false;
    final p = a.waypoints;
    final q = b.waypoints;
    if (p.length != q.length) return false;
    for (var i = 0; i < p.length; i++) {
      if (p[i].lat != q[i].lat || p[i].lng != q[i].lng) return false;
    }
    return true;
  }

  /// The run carries on, measured as before; everything that reads the route
  /// starts on the new one. Each effect is its own step, so none can keep the
  /// others from the change.
  void _onRouteChangedMidRun(cm.Route? route) {
    _followedThisRun = true;
    _routeProgress = null;
    _routeAlong = null;
    final stats = _statsNotifier.value;
    _statsNotifier.value = _LiveStats(
      elapsed: stats.elapsed,
      distanceMetres: stats.distanceMetres,
      pace: stats.pace,
      track: stats.track,
      currentPosition: stats.currentPosition,
      routeAlong: null,
      routeProgress: null,
    );
    _lastAlongM = null;
    _announcedTargetMarkers.clear();
    _lastCutoffCueAt = null;
    _lastCutoffCueStatus = null;
    _clearLiveCourse();
    // Ground already run is fed to the new course in silence, as a resumed
    // run's is: its checkpoints are not news.
    _resumedLine = List.of(_track);
    unawaited(_loadLiveCourse());
    _armOffRouteEscalation();
    // The checkpoint names the route, and the line is stored beside it.
    _routeStoredForRun = null;
    unawaited(_saveInProgress());
    _tellLiveShareOfRoute();
    final message =
        route == null ? _l10n.runRouteStopped : _l10n.runFollowingRoute(route.name);
    _showRunNotice(message);
    _announceA11yState(message);
  }

  /// The options of the followed route while recording, or the picker when
  /// none is followed any more.
  Future<void> _openRouteOptions() async {
    final route = _selectedRoute;
    if (route == null) return _selectRoute();
    final prefs = widget.preferences;
    final action = await showFollowedRouteSheet(
      context,
      routeName: route.name,
      turnCues: prefs.audioCues ? prefs.turnByTurnCues : null,
      onTurnCues: (on) => unawaited(prefs.setTurnByTurnCues(on)),
    );
    if (!mounted || _state != _ScreenState.recording) return;
    switch (action) {
      case FollowedRouteAction.change:
        await _selectRoute();
      case FollowedRouteAction.stop:
        _setFollowedRoute(null);
      case null:
        break;
    }
  }

  /// The "to go" chip, which opens the route's options, or a small button in
  /// its place once this run's route is finished or dropped, so another can
  /// still be followed. A run that never followed a route shows neither.
  Widget _routeChip(cm.RouteProgress? progress) {
    final chip = _topChip(progress);
    if (chip != null) {
      return RunTopChip(
        label: chip.label,
        hint: chip.hint,
        name: chip.name,
        onTap: _selectedRoute == null ? null : _openRouteOptions,
      );
    }
    if (!_followedThisRun) return const SizedBox.shrink();
    return Material(
      color: Theme.of(context).colorScheme.surface,
      shape: const CircleBorder(),
      elevation: 2,
      child: IconButton(
        key: const ValueKey('run-route-options'),
        icon: const Icon(Icons.route),
        tooltip: _l10n.runRouteOptions,
        onPressed: _openRouteOptions,
      ),
    );
  }

  Future<void> _beginCountdown() async {
    if (_startRequested || _state != _ScreenState.idle) return;
    _startRequested = true;
    runStartPending.value = true;
    try {
      await _runStartChecks();
    } finally {
      runStartPending.value = false;
    }
  }

  /// What stands between a Start and its countdown, then the countdown. Each
  /// exit clears [_startRequested]; [_beginCountdown] owns [runStartPending].
  Future<void> _runStartChecks() async {
    final load = _workoutLoad;
    if (load != null) {
      final proceed = await load;
      if (!mounted || !proceed) {
        _startRequested = false;
        return;
      }
    }
    // A Start from another page, or one with a route, workout or race on
    // it, was not pressed over the indoor line.
    if (widget.shown?.value == false || !_plainRun) _indoorArmed = false;
    final proceedWithoutGps = await _confirmStartWithoutGps();
    if (!mounted || !proceedWithoutGps) {
      _startRequested = false;
      return;
    }
    // Before anything of this recording can write over or clear it: a run
    // whose save failed, or one left at the Resume question.
    await widget.runStore.setInProgressAside();
    if (!mounted) {
      _startRequested = false;
      return;
    }
    unawaited(keepSetAsideRecordings(widget.runStore));
    setState(() {
      _setScreenState(_ScreenState.countdown);
      _countdownValue = 3;
    });
    // The big digits are drawn, not read: say once that the run is about to
    // start and how to stop it (#1374 A11Y-11).
    final following = _selectedRoute;
    _announceA11yState([
      _l10n.runA11yStartingIn(_countdownValue),
      if (following != null) _l10n.runFollowingRoute(following.name),
    ].join(' '));

    // Warm up everything that would otherwise delay the start of the run —
    // GPS stream, pedometer sensor, wakelock — while the countdown ticks.
    _preload();

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_countdownValue <= 1) {
        t.cancel();
        _begin();
      } else {
        setState(() => _countdownValue--);
      }
    });
  }

  /// Kick off all asynchronous setup that's needed before the run can start
  /// cleanly. Runs during the countdown so the user doesn't see a delay when
  /// it ends.
  /// #14: wire the lock-screen notification's Pause / Resume / Stop buttons to
  /// the recorder. The actions route through the native RunNotificationBridge →
  /// MainActivity → method channel; here we map them onto the same handlers the
  /// on-screen controls use, so a11y announcements + UI state stay consistent.
  /// Android-only — on iOS the notification has no action buttons so these
  /// never fire. Shared by the fresh-start [_preload] and the [_resumeInProgress]
  /// paths.
  void _wireLockScreenControls() {
    _lockScreen.onPause = () {
      if (!mounted || _recorder == null || _manualPaused) return;
      _toggleManualPause();
    };
    _lockScreen.onResume = () {
      if (!mounted || _recorder == null || !_manualPaused) return;
      _toggleManualPause();
    };
  }

  /// geolocator keeps one position stream per process and hands every later
  /// caller the stream the first one opened, with the first caller's
  /// settings. The idle page's GPS preview must therefore let go of its
  /// stream before the recorder asks for one, or the recorder would record on
  /// the preview's settings without its foreground service. The notifier's
  /// listeners run synchronously, so the preview has cancelled by the time
  /// this returns.
  RunRecorder _newRecorder() {
    _preRunFixesAllowed.value = false;
    _longCourseRate.reset();
    return widget.recorderFactory?.call() ??
        RunRecorder(
          gnssPositions: gnssPositionsForPlatform(),
          gnssStatus: gnssStatusForPlatform(),
          batteryReader: readBattery,
        );
  }

  void _preload() {
    _recorder = _newRecorder();
    _snapshotSub = _recorder!.snapshots.listen(_onSnapshot);

    _wireLockScreenControls();

    // Pedometer sensor stream. We subscribe now, but don't count steps
    // toward the run until _begin sets a baseline.
    _subscribeToPedometer();
    _subscribeToBarometer();

    // Keep the screen awake from the start of the countdown onward,
    // unless the user has turned the wakelock off in Settings.
    if (widget.preferences.keepScreenOn) {
      WakelockPlus.enable();
    }

    // Open the GPS stream now so the first fix is already in hand when the
    // run starts. Positions received during this phase drive the blue dot
    // but don't accumulate into the track or distance. A failure is HELD in
    // _prepareError, not swallowed: _begin surfaces it via
    // _notifyGpsUnavailable (non-blocking snackbar) and proceeds in
    // time-only indoor mode — the recorder's retry loop self-heals once
    // services come back. The handler is attached here rather than at
    // _begin's await three seconds later because Dart reports an error that
    // completes on a listener-less future to the zone as uncaught, so the
    // documented indoor-fallback path was emitting a spurious error report
    // on every occurrence.
    final adv = widget.preferences.advancedGps;
    _prepareError = null;
    _prepareFuture = _recorder!
        .prepare(
      route: _selectedRoute,
      distanceFilterMetres: adv ? 2 : _activityType.gpsDistanceFilter,
      minMovementMetres: adv ? 1 : _activityType.minMovementMetres,
      maxSpeedMps: _activityType.maxSpeedMps,
      initialStrideM: _persistedStrideM(),
      // A paired belt keeps today's treadmill mode, GPS fallback included.
      indoor: _indoorArmed && !_treadmillPaired,
    )
        .catchError((Object e) {
      _prepareError = e;
    });
  }

  /// Feed the phone barometer to the recorder from the countdown on, so the
  /// anchor has levelled against GPS altitude by the time the run starts. A
  /// phone without one errors once and the climb falls back to GPS altitude
  /// (`run_altitude.dart`); nothing retries, because a missing sensor does not
  /// come back mid-run.
  void _subscribeToBarometer() {
    _baroSub?.cancel();
    _baroSub = barometricAltitudes().listen(
      (m) => _recorder?.setBarometricAltitude(m),
      onError: (Object e) {
        debugPrint('Barometer unavailable: $e');
        _baroSub?.cancel();
        _baroSub = null;
      },
    );
  }

  /// The stride this runner's earlier runs of this activity taught the
  /// estimator on this phone, or null.
  double? _persistedStrideM() {
    final userId = widget.apiClient?.userId;
    if (userId == null) return null;
    try {
      return widget.preferences.learnedStrideM(userId, _activityType.name);
    } catch (e) {
      debugPrint('stride seed unavailable: $e');
      return null;
    }
  }

  /// Keeps the stride this run ended with for the next run of the activity.
  /// An auxiliary write: a failure costs only the next run's seed.
  Future<void> _persistStride(RunRecorder recorder) async {
    final userId = _recordingApi?.userId;
    final stride = recorder.strideMetres;
    if (userId == null || stride == null) return;
    try {
      await widget.preferences
          .setLearnedStrideM(userId, _activityType.name, stride);
    } catch (e) {
      debugPrint('stride not persisted: $e');
    }
  }

  /// Subscribe to the pedometer stream. On error, wait a bit and retry —
  /// a transient sensor glitch shouldn't kill the cadence widget for the
  /// rest of the run.
  void _subscribeToPedometer() {
    _stepSub?.cancel();
    _stepSub = Pedometer.stepCountStream.listen((event) {
      _pedometerRetries = 0; // reset back-off on successful event
      if (_state != _ScreenState.recording) return;
      // A manual pause keeps [_state] at `recording`, so this listener has to
      // honour [_manualPaused] itself — every other distance source freezes on
      // pause (the recorder drops positions, the treadmill path rebases), but
      // the pedometer is a CUMULATIVE device counter that keeps ticking. Left
      // running it would credit a walk to the water fountain as distance on an
      // indoor run, against a clock that is stopped. Dropping the baseline
      // makes the first post-resume event re-anchor on the frozen count, so
      // the paused steps can never re-enter one tick later.
      if (_manualPaused) {
        _stepsCarriedIn = _steps;
        _stepBaselineSet = false;
        return;
      }
      if (!_stepBaselineSet) {
        _startSteps = event.steps - _stepsCarriedIn;
        _stepBaselineSet = true;
      }
      final newSteps = event.steps - _startSteps;
      _stepSamples.add(_StepSample(DateTime.now(), newSteps));
      final cutoff = DateTime.now().subtract(const Duration(seconds: 10));
      _stepSamples.removeWhere((s) => s.time.isBefore(cutoff));
      if (_stepSamples.length >= 2) {
        final first = _stepSamples.first;
        final last = _stepSamples.last;
        final dt = last.time.difference(first.time).inMilliseconds / 1000.0;
        if (dt > 1) {
          _cadence = ((last.steps - first.steps) / dt * 60).round();
        }
      }
      _recorder?.setStepCount(newSteps);
      if (mounted) setState(() => _steps = newSteps);
    }, onError: (e) {
      debugPrint('Pedometer stream error: $e');
      if (_pedometerRetries >= _pedometerMaxRetries) return;
      _pedometerRetries++;
      // Exponential-ish backoff capped at 16s.
      final delay = Duration(seconds: (1 << _pedometerRetries).clamp(1, 16));
      Future.delayed(delay, () {
        if (!mounted) return;
        if (_state == _ScreenState.idle ||
            _state == _ScreenState.finished) return;
        _subscribeToPedometer();
      });
    });
  }

  /// Flip the run on. All expensive setup was already done in [_preload];
  /// this is synchronous aside from a last-resort await on the prepare
  /// future in case it hasn't completed yet.
  /// Pre-mint the run id (so the live URL is stable across the
  /// "share now → tap GO later" gap) and hand it to the system share
  /// sheet. The web spectator page at `/live/{run_id}` is empty until
  /// the runner starts pushing pings — that's a documented behaviour
  /// of `apps/web/src/routes/live/[run_id]`.
  Future<void> _shareLiveLink() async {
    if (_state == _ScreenState.idle) _dropShareOfAnotherAccount();
    final api = _recordingApi;
    if (api == null || api.userId == null) {
      // A /live link only ever goes live for a signed-in broadcaster; sharing
      // one while signed out hands the recipient a permanently dead link.
      if (mounted) _showTopBanner(_l10n.runLiveShareNeedsSignIn);
      return;
    }
    _nameRecording();
    final base = _liveLinkBase();
    final url = '$base/live/${_runId!}';

    // Record the intent before the (best-effort) begin so a transient failure
    // here is recovered when the run starts, even if auto-live-share is off.
    // A rebuild, because the idle setup row shows the armed share.
    setState(() => _liveShareRequested = true);
    final started = await _startLiveBroadcast();
    if (!mounted) return;

    try {
      await shareTextFrom(context, text: url, subject: _l10n.runShareSubject);
    } catch (e) {
      // The user-facing banner is the primary signal, but also log
      // so a share regression is observable in dev/release logs without
      // us reproducing the user's exact moment.
      debugPrint('share live link failed: $e');
      if (mounted) _showTopBanner(_l10n.runCouldNotShareLink(friendlyError(_l10n, e)));
      return;
    }

    if (!started && mounted) {
      // Don't let a failed begin masquerade as a working live link. When idle,
      // the intent flag makes the run retry the broadcast on GO; mid-run the
      // runner can re-tap Share. Either way, disclose that it isn't live yet.
      _showTopBanner(_l10n.runLiveShareNotStarted);
    }
  }

  /// Tapped the persistent live-share indicator (issue #613). Offers the
  /// two mid-run actions the runner previously had no way to reach: re-open
  /// the OS share sheet to (re)send the link, or stop the live share.
  Future<void> _onLiveShareIndicatorTap() async {
    final action = await showLiveShareSheet(context,
        showStreamerOverlay: _liveOverlayEnabled);
    if (action == null || !mounted) return;
    switch (action) {
      case LiveShareAction.reshare:
        await _shareLiveLink();
      case LiveShareAction.streamerOverlay:
        await _openStreamerOverlay();
      case LiveShareAction.expectedReturn:
        await _setExpectedReturn();
      case LiveShareAction.stop:
        await _stopLiveShare();
    }
  }

  Future<void> _openStreamerOverlay() async {
    final api = widget.apiClient;
    if (api == null || api.userId == null) return;
    await showStreamerOverlaySheet(
      context,
      controller: ApiStreamerOverlayController(api),
      webBase: _liveLinkBase(),
      unit: _unit,
    );
  }

  /// The per-run "not back by X" deadline (docs/features/safety.md,
  /// decisions §240). Arming it is the one safety control that keeps working
  /// after this phone stops: the deadline is written to the run row and the
  /// server-side overdue scan reads it, so an app the OS killed, a dead
  /// battery or a destroyed handset all leave the alert standing — which is
  /// exactly the "never came home" case the net exists for.
  ///
  /// Because the alarm lives server-side, so does the truth about it. The
  /// current value is READ before the picker opens rather than remembered:
  /// a run recovered after a crash has no memory of what it armed, and a
  /// picker that defaulted to "nothing set" would quietly invite the runner
  /// to believe that. A failed read refuses outright — an alarm that cannot
  /// be read cannot be written either, and offering the choice would end in
  /// a control that claims a deadline the server never took.
  Future<void> _setExpectedReturn() async {
    final api = _recordingApi;
    final id = _runId;
    if (api == null || api.userId == null || id == null) return;

    DateTime? armed;
    try {
      armed = await api.fetchRunExpectedReturn(id).timeout(kBackendLoadTimeout);
    } catch (e) {
      debugPrint('fetchRunExpectedReturn failed: $e');
      if (mounted) _showTopBanner(_l10n.runExpectedReturnUnavailable);
      return;
    }
    if (!mounted) return;

    final choice = await showExpectedReturnDialog(context, armed: armed);
    if (choice == null || !mounted) return;

    try {
      final ok = await api
          .setRunExpectedReturn(id, choice.at)
          .timeout(kBackendLoadTimeout);
      if (!mounted) return;
      if (!ok) {
        // The RPC refused (not my run, or no longer in progress). Reporting
        // success here would leave a runner trusting an alert nobody armed.
        _showTopBanner(_l10n.runExpectedReturnFailed);
        return;
      }
      _showTopBanner(choice.isClear
          ? _l10n.runExpectedReturnClearedToast
          : _l10n.runExpectedReturnSetToast);
    } catch (e) {
      debugPrint('setRunExpectedReturn failed: $e');
      if (mounted) _showTopBanner(_l10n.runExpectedReturnFailed);
    }
  }

  /// Stop the live share mid-run without ending the run. Concludes the
  /// broadcast (stamps runs.concluded_at so spectators see a real
  /// conclusion, not a frozen-then-stale feed) and detaches the pump; the
  /// run keeps recording. Clears [_liveShareRequested] so a later GO / auto
  /// path doesn't silently re-broadcast against the runner's choice.
  Future<void> _stopLiveShare() async {
    if (mounted) {
      setState(() => _liveShareRequested = false);
    } else {
      _liveShareRequested = false;
    }
    final lb = _liveBroadcaster;
    final api = _recordingApi;
    final id = _runId;
    if (api != null && api.userId != null && id != null &&
        lb != null && lb.isActive) {
      try {
        await api.concludeLiveBroadcast(id).timeout(kBackendLoadTimeout);
        _liveConcludeOwed = false;
      } catch (e) {
        debugPrint('concludeLiveBroadcast (stop-share) failed: $e');
      }
    }
    lb?.detach();
    _liveShareActive.value = false;
    if (mounted) _showTopBanner(_l10n.runLiveShareStopped);
  }

  /// [_stopLiveShare] for a sign-out ([liveShareEnders]): nothing more of the
  /// run can be sent, so its page says the share ended. The recording goes on.
  /// Throws when the server did not take it, with the share left as it was: the
  /// finish concludes it if the owner is back by then.
  Future<void> _endShareAtSignOut() async {
    final api = _recordingApi;
    final id = _runId;
    if (!_liveConcludeOwed || id == null) return;
    if (api == null || api.userId == null) return;
    await api.concludeLiveBroadcast(id);
    if (!mounted || _runId != id) return;
    _liveConcludeOwed = false;
    _liveBroadcaster?.detach();
    _liveShareActive.value = false;
    setState(() => _liveShareRequested = false);
    // A link shared ahead of a start says it ended, so no run may use it.
    if (_state == _ScreenState.idle && !_startRequested) {
      _runId = null;
      _startedBy = null;
      _liveBroadcastBegun = false;
      _liveBroadcastPublic = false;
    }
    _showTopBanner(_l10n.runLiveShareStopped);
  }

  /// Pre-create the parent runs row + flip the broadcaster on so the
  /// first ping after _begin() lands successfully. The runs row is
  /// marked is_public=true (the opt-in to the LIVE window — either the
  /// user's "Share live link" tap or the auto_live_share device pref);
  /// that opt-in ends with the run: _stop resolves the saved run's
  /// visibility via _resolvePostLiveVisibility, so it follows the
  /// runner's default unless they explicitly keep it public (issue
  /// #664). Skipped on anonymous sessions — only signed-in users
  /// can broadcast. Returns whether the broadcaster is attached.
  Future<bool> _startLiveBroadcast({
    LiveShareAudience audience = LiveShareAudience.public,
  }) async {
    final api = _recordingApi;
    if (api == null || api.userId == null) return false;
    final wantPublic = audience == LiveShareAudience.public;
    _nameRecording();
    // LiveHubClient stays nil-effect when `LIVE_HUB_URL` is unset
    // — the broadcaster falls back to the legacy
    // `live_run_pings` Supabase path. Once the Go hub is deployed
    // and the env var lands in the build, the broadcaster swaps to
    // the hub without any further client change.
    final hubUrl = dotenv.env['LIVE_HUB_URL'] ?? '';
    _liveBroadcaster ??= LiveBroadcaster(
      api,
      now: widget.liveClock ?? DateTime.now,
      hubClient: hubUrl.isNotEmpty
          ? LiveHubClient(baseUrl: hubUrl)
          : null,
      // Re-evaluated on every pushPing so a mid-run "add privacy
      // zone" save in Settings takes effect immediately. Without
      // this wire, the Go-hub transport leaks in-zone pings to
      // anonymous spectators — the Supabase trigger
      // `live_run_pings_drop_in_zone` only protects the legacy
      // path. See decisions §33.
      privacyZonesProvider: () => _currentPrivacyZones(),
    );
    try {
      await api
          .beginLiveBroadcast(
            runId: _runId!,
            startedAt: _runStartedAtWall ?? DateTime.now(),
            activityType: _activityType.name,
            safetyAudience: !wantPublic,
            routeId: _selectedRoute?.id,
          )
          .timeout(kBackendLoadTimeout);
      // The begin ignores duplicates, so a manual share over a stub the
      // automatic share created for the safety audience must widen it here,
      // or the link the runner just handed out would open nothing.
      if (wantPublic && _liveBroadcastBegun && !_liveBroadcastPublic) {
        await api.makeRunPublic(_runId!).timeout(kBackendLoadTimeout);
      }
      // The run's row on the server is now this account's.
      _startedBy ??= _signedInAccount();
      _liveBroadcaster!.attach(_runId!);
      if (wantPublic || !_liveBroadcastBegun) _liveBroadcastPublic = wantPublic;
      _liveBroadcastBegun = true;
      _liveConcludeOwed = true;
      _refreshLiveShareChip();
      return true;
    } catch (e) {
      debugPrint('beginLiveBroadcast failed: $e');
      return false;
    }
  }

  /// Give a live share already running the run's true start and the route it
  /// follows now, which its viewers measure cut-offs from.
  void _tellLiveShareOfRoute() {
    final api = _recordingApi;
    final started = _runStartedAtWall;
    final runId = _runId;
    if (!(_liveBroadcaster?.isActive ?? false) ||
        api == null ||
        started == null ||
        runId == null) {
      return;
    }
    unawaited(api
        .updateLiveBroadcastStart(
          runId: runId,
          startedAt: started,
          routeId: _selectedRoute?.id,
        )
        .timeout(kBackendLoadTimeout)
        .catchError((Object e) {
      debugPrint('updateLiveBroadcastStart failed: $e');
    }));
  }

  /// The effective auto_live_share (docs/features/safety.md, decisions
  /// § 1964): the device pref when the runner set it, else ON only for the
  /// safety-contacts audience with an armed escalation
  /// ([effectiveAutoLiveShare]). False when settings aren't available
  /// (signed out, sync not wired) — fail-closed: no silent broadcast.
  bool get _autoLiveShareEnabled {
    final service = widget.settingsSync?.service;
    if (service == null) return false;
    try {
      return effectiveAutoLiveShare(
        explicitPref: service.effective<bool>(SettingsKeys.autoLiveShare),
        safetyAudienceEnabled: _safetyAudienceEnabled,
        safetyNetArmed: safetyNetArmed(
          overdueMinutes:
              service.effective<num>(SettingsKeys.safetyOverdueMinutes),
          offRouteAlerts:
              service.effective<bool>(SettingsKeys.safetyOffRouteAlerts),
        ),
      );
    } catch (e) {
      debugPrint('auto_live_share read failed: $e');
      return false;
    }
  }

  /// Ask the server once whether the safety-contacts audience is live. L4:
  /// a failure leaves the gate read as closed, which only means the automatic
  /// share keeps the explicit-opt-in public behaviour it had before.
  Future<void> _probeSafetyAudience() async {
    final api = widget.apiClient;
    if (api == null || api.userId == null) return;
    try {
      final enabled =
          await api.safetyAudienceEnabled().timeout(kBackendLoadTimeout);
      if (mounted) _safetyAudienceEnabled = enabled;
    } catch (e) {
      debugPrint('safety_audience probe failed: $e');
    }
  }

  /// L4 like the safety-audience probe: [ApiClient.liveOverlayEnabled]
  /// already fails closed, so a failure only leaves the overlay row hidden.
  Future<void> _probeLiveOverlay() async {
    final api = widget.apiClient;
    if (api == null || api.userId == null) return;
    try {
      final enabled =
          await api.liveOverlayEnabled().timeout(kBackendLoadTimeout);
      if (mounted) _liveOverlayEnabled = enabled;
    } catch (e) {
      debugPrint('live_overlay probe failed: $e');
    }
  }

  /// The OFF_ROUTE_ESCALATION_ENABLED deploy flag (docs/features/safety.md).
  /// Fail-closed: unset/false → the whole off-route auto-notify path is inert
  /// (the CISO/counsel deploy gate).
  bool get _offRouteEscalationEnabled => offRouteEscalationGate;

  /// The runner's `safety_off_route_alerts` opt-in (default false). False when
  /// settings aren't available — fail-closed.
  bool get _offRouteAlertsPrefEnabled {
    final service = widget.settingsSync?.service;
    if (service == null) return false;
    try {
      return service.effective<bool>(
            SettingsKeys.safetyOffRouteAlerts,
            fallback: false,
          ) ==
          true;
    } catch (e) {
      debugPrint('safety_off_route_alerts read failed: $e');
      return false;
    }
  }

  /// A detector for the route as it now stands: one for another route starts
  /// with nothing joined. The server sends at most one alert a run whatever
  /// this asks.
  void _armOffRouteEscalation() {
    if (_offRouteEscalationEnabled &&
        _offRouteAlertsPrefEnabled &&
        _selectedRoute != null &&
        widget.apiClient?.userId != null) {
      _offRouteEscalation = OffRouteEscalation();
    } else {
      _offRouteEscalation = null;
    }
  }

  /// Whether an off-route escalation could actually reach the contact right
  /// now: a backend to call, a run to name, and an active live broadcast so
  /// the `/live` link the contact receives works. Checked BEFORE the
  /// detector's sustain clock is advanced — see the call site in
  /// [_onSnapshot].
  bool get _offRouteEscalationDeliverable =>
      _recordingApi != null &&
      _runId != null &&
      (_liveBroadcaster?.isActive ?? false);

  /// What the escalation reads at [snapshot]: the route model's answer to
  /// whether the route has been joined and how far off it the runner is, with
  /// the age of the fix behind that and whether the recording is paused. Null
  /// with no route, and once the route is complete, after which the way home
  /// is not a departure.
  OffRouteReading? _offRouteReading(RunSnapshot snapshot) {
    final progress = snapshot.routeProgress;
    if (progress == null || progress.state == cm.RouteState.complete) {
      return null;
    }
    return OffRouteReading(
      joined: progress.joined,
      offRouteM: progress.offRouteM,
      fixAtMs: snapshot.positionFixedAt?.millisecondsSinceEpoch,
      paused: _manualPaused || _state != _ScreenState.recording,
    );
  }

  /// Send the off-route trusted-contact escalation (docs/features/safety.md).
  /// The RPC re-checks every server-side gate (owner, opt-in, confirmed
  /// contact, once-per-run) and stamps the run in the same statement that
  /// queues the messages, so a repeat after a lost answer cannot send twice.
  /// Any answer ends it for the run; no answer leaves the alert owed and
  /// [escalation] asks again. L4 — best-effort, its own catch path; a failure
  /// must never touch the recording.
  void _escalateOffRoute(OffRouteEscalation escalation) {
    final api = _recordingApi;
    final runId = _runId;
    if (api == null || runId == null) {
      escalation.sendFailed(DateTime.now().millisecondsSinceEpoch);
      return;
    }
    unawaited(api
        .escalateRunOffRoute(runId)
        .timeout(kBackendLoadTimeout)
        .then((escalated) {
      escalation.sendAnswered();
      if (escalated && mounted) {
        _showTopBanner(
          _l10n.runOffRouteAlertSent,
          duration: const Duration(seconds: 6),
        );
      }
    }).catchError((Object e) {
      debugPrint('escalateRunOffRoute failed: $e');
      escalation.sendFailed(DateTime.now().millisecondsSinceEpoch);
    }));
  }

  /// Throttled, dismissible prompt to share a live link when a solo run
  /// starts after dark with no live share attached — the safety-net gap
  /// for runners who never turned on auto-live-share (docs/features/safety.md,
  /// persona-woman). The decision is the pure `shouldSurfaceSoloSafetyNudge`
  /// twin; this method only gathers inputs and flips the persistent-banner
  /// flag. The banner stays until the runner acts (`_onSafetyNudgeShare` /
  /// `_dismissSafetyNudge`), and only an action stamps the throttle — a
  /// missed nudge is never suppressed. Entirely L4: wrapped so any failure
  /// here can never disturb the recording.
  void _maybeShowSafetyNudge() {
    try {
      final service = widget.settingsSync?.service;
      // No settings service → we can't throttle, so nudging would nag on
      // every run (friction). Fail-closed: skip.
      if (service == null) return;

      final now = DateTime.now();
      final dismissedIso =
          service.effective<String>(SettingsKeys.safetyNudgeDismissedAt);
      final lastActedAtMs =
          DateTime.tryParse(dismissedIso ?? '')?.millisecondsSinceEpoch;

      final should = shouldSurfaceSoloSafetyNudge(SoloSafetyNudgeSurfaceInput(
        nowLocalMinutes: now.hour * 60 + now.minute,
        latitude: _currentPosition?.lat,
        dayOfYear: now.difference(DateTime(now.year)).inDays + 1,
        autoLiveShareOn: _autoLiveShareEnabled,
        isBroadcast: _liveBroadcaster?.isActive ?? false,
        lastActedAtMs: lastActedAtMs,
        nowMs: now.millisecondsSinceEpoch,
      ));
      if (!should || !mounted) return;

      setState(() => _safetyNudgeVisible = true);
    } catch (e) {
      debugPrint('safety nudge failed: $e');
    }
  }

  /// "Share" action on the persistent safety banner: stamp the throttle,
  /// hide the banner, and share the live link.
  void _onSafetyNudgeShare() {
    _dismissSafetyNudge();
    unawaited(_shareLiveLink());
  }

  /// "Not now" action (or any acted-on dismissal) on the persistent safety
  /// banner: hide it and stamp the throttle so it stays suppressed for the
  /// window. Stamping ONLY on an action (not on show) is the fix — a nudge
  /// the runner never engaged with must resurface next dark solo run.
  void _dismissSafetyNudge() {
    if (mounted) setState(() => _safetyNudgeVisible = false);
    try {
      final service = widget.settingsSync?.service;
      if (service == null) return;
      // Fire-and-forget; a failed write just risks re-surfacing next run,
      // which is the safe direction.
      service.updateDevice({
        SettingsKeys.safetyNudgeDismissedAt:
            DateTime.now().toUtc().toIso8601String(),
      }).catchError((Object e) {
        debugPrint('safety nudge stamp failed: $e');
      });
    } catch (e) {
      debugPrint('safety nudge stamp failed: $e');
    }
  }

  /// Base URL of the spectator web app.
  String _liveLinkBase() => resolveWebBaseUrl();

  Future<void> _loadHealthConsent() async {
    final consented = await healthDataConsented(widget.apiClient);
    if (mounted) _healthConsent = consented;
  }

  /// Read again as a run starts: this screen outlives a sign-in, and a change
  /// made on the profile page. A failed read counts as unset, as on the run
  /// page, so the two show one figure.
  Future<void> _readViewerGender() async {
    final owner = widget.apiClient?.userId;
    final read = await fetchViewerGender(widget.apiClient);
    if (!mounted) return;
    setState(() {
      _viewerGender = read.gender;
      _viewerGenderOwner = owner;
    });
  }

  Future<void> _begin() async {
    unawaited(_loadHealthConsent());
    unawaited(_readViewerGender());
    // In the common case prepare has already completed during the 3-second
    // countdown, so this await is a no-op. On a slow device it waits for
    // the GPS stream to come up before starting the clock. If prepare
    // failed (location services off, permission denied), the recorder is
    // still marked prepared and we proceed into a time-only run — the
    // stopwatch ticks, distance stays 0, and the live map shows its
    // "Waiting for GPS…" placeholder until a fix arrives (if ever). The
    // runner chose that at START (_confirmStartWithoutGps), so it is only
    // reported here when it was not foreseen there.
    await _prepareFuture;
    final prepareError = _prepareError;
    if (prepareError != null) {
      if (!_timeOnlyChosen) _notifyGpsUnavailable(prepareError);
    } else if (_recorder?.preciseLocationOff == true) {
      _notifyPreciseLocationOff();
    }
    _preciseLocationOff = _recorder?.preciseLocationOff == true;
    _leftForegroundAt = null;
    _backgroundLimitDisclosed = false;

    if (!mounted || _recorder == null) return;

    // Announced-turn state is per-recording. The announcer is only rebuilt when
    // the SELECTED ROUTE changes, so a second run on the same route reused the
    // fully-latched fired set and spoke no turn cues at all. Every recording
    // funnels through here, so this is the one place that can't be bypassed.
    _routeVoice?.reset();
    _offRouteWatch.reset();
    _ghostAnchor.reset();

    _recorder!.begin();
    // The belt is this indoor run's distance from its first second; the
    // toggle guards itself (L4) and stays on screen to turn it off.
    if (_indoorArmed && _treadmillPaired) unawaited(_toggleTreadmillMode(true));

    // Stable run id + wall-clock start time for incremental persistence.
    // If the user pre-minted the id (e.g. by tapping "Share live link"
    // before pressing GO) reuse it so the spectator URL they already
    // copied stays valid.
    _dropShareOfAnotherAccount();
    _nameRecording();
    _runStartedAtWall = DateTime.now();
    // Rebind the cutoff clocks to the real start — the legs were built while
    // staging, off an approximate one. From the markers already held first,
    // since the start line is often out of signal.
    _rebindCutoffLegs();
    _loadCutoffLegs();

    // Reset the pedometer baseline so steps taken during the countdown
    // don't count toward the run.
    _stepsCarriedIn = 0;
    _stepBaselineSet = false;
    _startSteps = 0;
    _steps = 0;
    _cadence = 0;
    _stepSamples.clear();

    _attachRecordingSideEffects();
    unawaited(_loadLiveCourse());

    // Build the race-strategy phase plan for this recording and
    // reset the per-recording cue trackers.
    final strategyDist = _resolvedStrategyDistanceM;
    _phasePlan = _strategyPreset != null && strategyDist != null
        ? buildPhasePlan(strategyDist, _strategyPreset!)
        : const [];
    _phaseIndex = -1;
    _lastAlongM = null;
    _announcedTargetMarkers.clear();
    _lastCutoffCueAt = null;
    _lastCutoffCueStatus = null;

    if (widget.preferences.audioCues &&
        widget.preferences.voiceCueEnabled(VoiceCue.startFinish)) {
      _ttsCue('announceStart', () => widget.audioCues.announceStart());
    }

    setState(() => _setScreenState(_ScreenState.recording));
    _announceA11yState(_l10n.runA11yStarted);
  }

  /// Shared post-begin wiring for both a fresh [_begin] and a
  /// [_resumeInProgress]: auto-live-share, the BLE HR + treadmill status
  /// streams, the crash-save / GPS-health / permission watchdog timers, and the
  /// live-race attach. The recorder is already recording and [_runId] /
  /// [_runStartedAtWall] are set before this runs. Step-baseline handling stays
  /// in each caller (a fresh run zeroes it; a resume continues from the
  /// persisted total).
  void _attachRecordingSideEffects() {
    _followedThisRun = _selectedRoute != null;
    // A previous run's split row survives in the shade across sessions
    // (it outlives the foreground service); drop it so this run starts
    // with a clean shade (#303). Bridge swallows its own failures (L4).
    _lockScreen.clearSplit();

    // L4 — the iOS lock screen / Dynamic Island live run, which has no
    // ongoing-notification equivalent to override. A refusal (Live Activities
    // turned off, iOS older than 16.2) leaves the lock screen empty and the
    // recording entirely untouched; the bridge no-ops on Android.
    //
    // The bridge swallows its own platform failures, but _lockScreenFrame()
    // runs HERE, synchronously, on the run-start path: it reads the unit
    // preference and formats a pace that is still zero this early. An
    // exception out of a formatter would take the GPS stream, the crash-save
    // timer and the live-share attach below it with it, so the frame build
    // gets the same own-catch every other auxiliary effect on this path has.
    try {
      _liveActivity.start(_lockScreenFrame());
    } catch (e) {
      debugPrint('live activity start failed: $e');
    }

    // Auto-live-share (docs/features/safety.md): the device pref starts
    // the broadcast on every run start, so the overdue escalation has a
    // telemetry stream to watch and a partner has a link to follow. L4 —
    // fire-and-forget in its own catch path; a failed share must never
    // touch the recording. Also (re)attach when the runner manually asked to
    // share this run's link (_liveShareRequested): a successful pre-GO begin
    // already left the broadcaster active so the `!isActive` guard skips it,
    // but a transient pre-GO failure is recovered here instead of leaving the
    // shared link dead.
    if (shouldStartBroadcastOnRunStart(
      autoLiveShareEnabled: _autoLiveShareEnabled,
      liveShareRequested: _liveShareRequested,
      broadcasterActive: _liveBroadcaster?.isActive ?? false,
    )) {
      final audience = _liveShareRequested
          ? LiveShareAudience.public
          : autoLiveShareAudience(
              safetyAudienceEnabled: _safetyAudienceEnabled);
      unawaited(_startLiveBroadcast(audience: audience).then((attached) {
        if (attached && mounted) {
          _showTopBanner(audience == LiveShareAudience.safetyContacts
              ? _l10n.runSafetyLiveShareStarted
              : _l10n.runAutoLiveShareStarted);
        }
      }).catchError((Object e) {
        debugPrint('auto live share failed: $e');
      }));
    } else {
      _tellLiveShareOfRoute();
    }

    // Solo-run safety nudge (docs/features/safety.md): the complement of
    // the auto-share path — when the run is unprotected (no auto-share,
    // no manual broadcast) AND started after dark, prompt the runner to
    // share a live link. L4 — its own catch path; a failure computing
    // daylight or reading prefs must never touch the recording.
    _maybeShowSafetyNudge();

    // Off-route → auto-notify safety contact (docs/features/safety.md,
    // persona-woman). Arm the sustained-off-route detector only when the
    // deploy flag + the runner's opt-in pref are on, a route is selected (so
    // an off-route distance is computed), and we can reach the backend. The
    // escalation itself also requires an active live broadcast at fire time
    // (checked where it is fed, in _onSnapshot). Fail-closed: any gate off →
    // null (inert).
    _armOffRouteEscalation();

    // Subscribe to the BLE chest strap's BPM stream if a strap has been
    // paired. `connectCached` runs at app start in main.dart; the stream
    // is already producing if the strap is in range. Samples are
    // averaged on stop into `metadata.avg_bpm`.
    _bpmSamples.clear();
    _currentBpm = null;
    _hrSub = widget.heartRate.stream.listen(
      (bpm) {
        // Drop obviously bogus BLE readings before they reach the averaged
        // samples that feed metadata.avg_bpm (→ TRIMP → CTL/ATL/TSB) — the
        // same 30–230 bounds run_recorder + hr_zones apply, so one malformed
        // packet can't skew weeks of training load or the live readout.
        if (bpm < 30 || bpm > 230) return;
        _bpmSamples.add(bpm);
        // Stamp each new sample onto the recorder so the saved track
        // carries per-point BPM (and run_detail_screen's HR-zone
        // breakdown lights up for phone-recorded runs). The recorder
        // drops out-of-range values defensively.
        _recorder?.setHeartRate(bpm);
        if (mounted) setState(() => _currentBpm = bpm);
      },
      // The strap stream doesn't error today, but a future plugin
      // bump or a mid-run BT toggle could surface one — without an
      // onError, that becomes an unhandled async error and tears
      // down the whole zone.
      onError: (Object e) {
        debugPrint('heartRate.stream error: $e');
      },
    );

    // Disclose strap drops / reconnects while recording. The strap's
    // BPM stream just goes silent on a drop, so without this the live
    // BPM readout freezes on its last value with no explanation.
    _hrStatus = widget.heartRate.status;
    _hrStatusSub = widget.heartRate.statusStream.listen((s) {
      final prev = _hrStatus;
      _hrStatus = s;
      if (!mounted) return;
      switch (s) {
        case BleHrStatus.reconnecting:
          if (prev == BleHrStatus.connected) {
            _showTopBanner(_l10n.runHrStrapLostReconnecting);
          }
          setState(() => _currentBpm = null);
        case BleHrStatus.connected:
          if (prev == BleHrStatus.reconnecting) {
            _showTopBanner(_l10n.runHrStrapReconnected,
                duration: const Duration(seconds: 2));
          }
        case BleHrStatus.disconnected:
          if (prev == BleHrStatus.reconnecting) {
            _showTopBanner(_l10n.runHrStrapLostNoHr);
          }
          setState(() => _currentBpm = null);
        case BleHrStatus.connectFailed:
          // Strap was off / out of range at launch, OR the adapter refused
          // the connect outright. Auto-reconnect doesn't retry either, so
          // disclose which it was and offer the remedy that matches.
          setState(() => _currentBpm = null);
          _discloseHrConnectFailure();
        case BleHrStatus.connecting:
          break;
      }
    });

    // Disclose treadmill belt drops / reconnects while recording. The sample
    // pump is NOT started here — treadmill mode is an explicit opt-in via the
    // toggle (so a belt that happens to be in range can't hijack an outdoor
    // GPS run). This only mirrors the belt's connection state into the UI and
    // surfaces a banner on a mid-run drop; when the belt is lost the recorder
    // already degrades to the L0 clock + the pedometer-distance fallback.
    _treadmillStatus = widget.treadmill.status;
    _treadmillStatusSub = widget.treadmill.statusStream.listen((s) {
      final prev = _treadmillStatus;
      _treadmillStatus = s;
      if (!mounted) return;
      // Only disclose when the user actually engaged treadmill mode — a
      // background belt's connection churn shouldn't banner an outdoor run.
      if (!_treadmillMode) {
        setState(() {});
        return;
      }
      switch (s) {
        case BleTreadmillStatus.reconnecting:
          if (prev == BleTreadmillStatus.connected) {
            _showTopBanner(_l10n.runTreadmillLostReconnecting);
          }
          setState(() => _treadmillSpeedKmh = null);
        case BleTreadmillStatus.connected:
          if (prev == BleTreadmillStatus.reconnecting) {
            _showTopBanner(_l10n.runTreadmillReconnected,
                duration: const Duration(seconds: 2));
          }
          // The subtitle switches on the status, so coming BACK also has to
          // rebuild. Indoors the belt is the distance source and the position
          // stream is silent, so nothing else repaints this card until the
          // first FTMS notification lands — leaving an engaged toggle saying
          // the belt is lost while it is connected, under a "reconnected"
          // banner that has already expired.
          setState(() {});
        case BleTreadmillStatus.disconnected:
          if (prev == BleTreadmillStatus.reconnecting) {
            _showTopBanner(_l10n.runTreadmillLostFallback);
          }
          setState(() => _treadmillSpeedKmh = null);
        case BleTreadmillStatus.connectFailed:
          setState(() => _treadmillSpeedKmh = null);
          _showTopBanner(
            _l10n.runTreadmillNotFound,
            duration: const Duration(seconds: 6),
            actionLabel: _l10n.runReconnect,
            onAction: _reconnectTreadmill,
          );
        case BleTreadmillStatus.connecting:
          // No banner — a link being established is not news. It still has
          // to clear the reading and rebuild: connecting means the belt is
          // NOT feeding, and leaving the last speed on screen presents a
          // figure the belt is no longer sending as current.
          setState(() => _treadmillSpeedKmh = null);
      }
    });

    // Crash-safe incremental persistence — every 10s, write the current
    // track + stats to a separate file so a force-kill mid-run is recoverable.
    _incrementalSaveTimer =
        Timer.periodic(_incrementalSaveInterval, (_) => _saveInProgress());

    // GPS-lost banner watchdog — flag stale signal in the UI.
    _gpsLostCheckTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _checkGpsHealth();
      _checkLivePublishHealth();
    });

    // Location permission watchdog — catch cases where the runner toggles
    // permission off in Android settings while the run is in flight.
    _permissionWatchdogTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _checkPermission(),
    );

    // If a live race is running, attach this recorder so pings flow and
    // the finished run auto-submits to the leaderboard. A race still armed
    // is joined at GO, by [_onRaceChange].
    _raceEndedShown = false;
    _raceLateShown = false;
    final startedAt = _runStartedAtWall;
    if (startedAt != null) {
      widget.raceController?.beginRecording(startedAt: startedAt);
    }
    _attachToRunningRace();
  }

  void _attachToRunningRace() {
    final started = _runStartedAtWall;
    if (started == null) return;
    widget.raceController?.attachIfRaceRunning(recordingStartedAt: started);
  }

  /// Prompt the user to Resume / Finish / Discard a process-killed partial
  /// recovered at cold start. Resume is the primary (highlighted) action —
  /// re-hydrating the recorder so a multi-day effort continues as ONE run
  /// instead of being split into two disjoint records. The prompt is modal
  /// (no barrier-dismiss) so the partial isn't silently left in limbo.
  Future<void> _promptResume(cm.Run partial) async {
    try {
      await _askResume(partial);
    } finally {
      runResumePending.value = false;
    }
  }

  Future<void> _askResume(cm.Run partial) async {
    if (!mounted || _state != _ScreenState.idle) return;
    final owner = recordingOwner(partial);
    if (widget.runStore.isErased(owner)) return _dropForErasedOwner();
    if (_replaced(owner)) return _keepForItsOwner(partial);
    final stats = inProgressStats(partial, _unit);
    final choice = await showDialog<_ResumeChoice>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(_l10n.runResumeDialogTitle),
        content:
            Text(_l10n.runResumeDialogBody(stats.distance, stats.duration)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, _ResumeChoice.discard),
            child: Text(_l10n.runDiscard),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, _ResumeChoice.finish),
            child: Text(_l10n.runResumeFinishAction),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, _ResumeChoice.resume),
            child: Text(_l10n.runResumeAction),
          ),
        ],
      ),
    );
    if (!mounted) return;
    // The account can change, or be deleted, while the question is up.
    if (widget.runStore.isErased(owner)) return _dropForErasedOwner();
    if (_replaced(owner)) return _keepForItsOwner(partial);
    switch (choice) {
      case _ResumeChoice.resume:
        await _resumeInProgress(partial);
      case _ResumeChoice.finish:
        await _finalizeResumedPartial(partial);
      case _ResumeChoice.discard:
        await widget.runStore.clearInProgress();
        if (!mounted) return;
        // A sign-out behind the question has saved it for its account, so
        // there was no checkpoint left to discard.
        if (widget.runStore.hasRun(partial.id)) {
          final shown =
              widget.runStore.runs.any((r) => r.id == partial.id);
          _showTopBanner(
              shown ? _l10n.runResumeSavedBanner : _l10n.runSavedForItsAccount,
              duration: const Duration(seconds: 8));
          return;
        }
        _showTopBanner(_l10n.runResumeDiscardedBanner,
            duration: const Duration(seconds: 3));
      case null:
        break;
    }
  }

  /// Re-hydrate the recorder from a persisted partial and CONTINUE the same
  /// run — the append-only in-progress file keeps accumulating onto the same
  /// run id, and the finished run carries the whole effort (track, laps,
  /// elapsed) as one record.
  Future<void> _resumeInProgress(cm.Run partial) async {
    if (_startRequested || _state != _ScreenState.idle) return;
    _startRequested = true;

    _runId = partial.id;
    _startedBy = recordingOwner(partial) ?? _signedInAccount();
    _runStartedAtWall = partial.startedAt;
    _rebindCutoffLegs();
    // Same rebind as a fresh start: a run resumed hours later must measure its
    // cutoff clocks from when it actually began, not from now.
    _loadCutoffLegs();
    _activityType = ActivityType.fromName(
        partial.metadata?[cm.MetadataKeys.activityType] as String? ??
            _activityType.name);

    final strategy = partial.metadata?[cm.MetadataKeys.pacingStrategy];
    if (strategy is Map) {
      RacePhasePreset? preset;
      for (final p in RacePhasePreset.values) {
        if (p.wire == strategy['preset']) preset = p;
      }
      final dist = (strategy['distance_m'] as num?)?.toDouble();
      final goal = (strategy['goal_time_s'] as num?)?.toInt();
      if (preset != null && dist != null && dist > 0) {
        _strategyPreset = preset;
        _strategyDistanceM = dist;
        _strategyGoalText = goal == null ? '' : formatGoalTimeS(goal);
        _phasePlan = buildPhasePlan(dist, preset);
        _phaseIndex = -1;
      }
    }

    final restoredLaps = lapsFromCanonicalJson(
      (partial.metadata?[cm.MetadataKeys.laps] as List<dynamic>?) ??
          const <dynamic>[],
      startedAt: partial.startedAt,
    );
    final restoredSteps =
        (partial.metadata?[cm.MetadataKeys.steps] as num?)?.toInt() ?? 0;

    // Restore the followed route so the route model, the cues and the chip
    // survive a crash-recovered resume. The line stored beside the run in
    // progress first: it is the one being run, where the library's copy may
    // have been edited since or run the other way round, and it is the only
    // copy of a shared route or a park course. Then the library. With
    // neither, the run keeps its link to the
    // route and the runner is told the line is gone, never left to find out
    // from a chip that is not there.
    final namedRouteId = partial.routeId;
    final restoredRouteId = namedRouteId == null
        ? null
        : widget.routeStore.currentRouteId(namedRouteId);
    var routeLost = false;
    if (restoredRouteId != null && restoredRouteId.isNotEmpty) {
      cm.Route? match;
      try {
        final stored = await widget.runStore.loadInProgressRoute(partial.id);
        if (stored != null &&
            (stored.id == restoredRouteId || stored.id == namedRouteId)) {
          match = stored;
        }
      } catch (e) {
        debugPrint('in-progress route read failed: $e');
      }
      if (!mounted) return;
      match ??= widget.routeStore.routes
          .where((r) => r.id == restoredRouteId)
          .firstOrNull;
      routeLost = match == null;
      _resumedRouteId = restoredRouteId;
      _selectedRoute = match;
      _rebuildRouteVoice();
      unawaited(_loadCutoffLegs());
      unawaited(_lookUpFollowedCourse());
    }

    // Seed the mirror fields up front so an early crash-save (before the first
    // post-resume snapshot lands) still writes the full accumulated
    // track / stats, and the finish summary is continuous from the moment of
    // resume.
    // An indoor partial's `distanceMetres` is the PEDOMETER estimate, not a GPS
    // total (_saveInProgress writes _displayDistanceMetres for it). Seeding the
    // GPS accumulator with it would make liveDistanceMetres' `gpsDistanceMetres
    // > 0` short-circuit fire forever, freezing distance at the resume value and
    // never consulting steps again — and the frozen non-zero accumulator also
    // fails the `_distanceMetres == 0` indoorEstimate guard, so every later
    // checkpoint drops `indoor_estimated` and a second process-kill discards the
    // whole run as an unqualifying trackless partial. Restoring the step count
    // (below) is what carries an indoor run's distance across a resume.
    final indoorEstimateResumed =
        partial.metadata?[cm.MetadataKeys.indoorEstimated] == true;
    _storedTrack = List<cm.Waypoint>.from(partial.track);
    _track = List<cm.Waypoint>.from(cm.trackLine(partial.track));
    _resumedLine = List<cm.Waypoint>.unmodifiable(_track);
    _distanceMetres = indoorEstimateResumed ? 0 : partial.distanceMetres;
    _elapsed = partial.duration;
    _lapCount = restoredLaps.length;
    _steps = restoredSteps;
    _everHadGpsFix = partial.track.isNotEmpty;
    // Splits already announced before the process was killed must not
    // re-announce on the first post-resume snapshot: a fresh State starts at
    // tick 0, so 42 km of restored distance reads as a just-crossed split.
    final resumeTickInterval = widget.preferences.splitIntervalMetres > 0
        ? widget.preferences.splitIntervalMetres.toDouble()
        : _activityType.splitIntervalMetresFor(widget.preferences.unit);
    _lastTickNotified = UnitFormat.activityTicks(
        _displayDistanceMetres, resumeTickInterval);

    _recorder = _newRecorder();
    _snapshotSub = _recorder!.snapshots.listen(_onSnapshot);
    _wireLockScreenControls();
    _subscribeToPedometer();
    _subscribeToBarometer();
    if (widget.preferences.keepScreenOn) {
      WakelockPlus.enable();
    }

    final indoorChosen =
        partial.metadata?[cm.MetadataKeys.indoorSource] == 'chosen';
    _indoorArmed = indoorChosen;
    _timeOnlyChosen = indoorChosen;
    final adv = widget.preferences.advancedGps;
    try {
      await _recorder!.resumeSession(
        track: partial.track,
        distanceMetres: indoorEstimateResumed ? 0 : partial.distanceMetres,
        elapsed: partial.duration,
        startedAt: partial.startedAt,
        laps: restoredLaps,
        route: _selectedRoute,
        distanceFilterMetres: adv ? 2 : _activityType.gpsDistanceFilter,
        minMovementMetres: adv ? 1 : _activityType.minMovementMetres,
        maxSpeedMps: _activityType.maxSpeedMps,
        initialStrideM: _persistedStrideM(),
        trackComplete:
            partial.metadata?[cm.MetadataKeys.trackComplete] == true,
        // With a belt too: until its first sample lands, and if it never
        // reconnects, a fix must not add to the distance it restored.
        indoor: indoorChosen,
      );
    } catch (e) {
      _notifyGpsUnavailable(e);
    }
    _leftForegroundAt = null;
    _backgroundLimitDisclosed = false;

    if (!mounted || _recorder == null) {
      _startRequested = false;
      return;
    }

    // Continue the pedometer from the restored total: the baseline is biased
    // by restoredSteps so the handler's (event.steps - _startSteps) resumes
    // there rather than restarting at 0. Deferred to the first event when the
    // sensor hasn't reported yet — the counter only ticks on an actual step,
    // so a runner reading the Resume dialog usually hasn't produced one.
    _stepsCarriedIn = restoredSteps;
    _stepBaselineSet = false;
    _startSteps = 0;

    _attachRecordingSideEffects();
    unawaited(_loadLiveCourse());

    setState(() => _setScreenState(_ScreenState.recording));
    if (indoorChosen) unawaited(_resumeIndoorBelt());
    _announceA11yState(_l10n.runA11yStarted);
    if (routeLost) {
      _announceA11yState(_l10n.runResumedRouteLost);
      _showTopBanner(_l10n.runResumedRouteLost,
          duration: const Duration(seconds: 8));
    } else {
      _showTopBanner(_l10n.runResumedBanner,
          duration: const Duration(seconds: 3));
    }
    _startRequested = false;
  }

  /// A chosen indoor run that had a belt gets treadmill mode back. Reads the
  /// pairing itself: at a cold start the page's own read may not have landed.
  /// L4: the toggle guards itself, and the run is indoor without it.
  Future<void> _resumeIndoorBelt() async {
    try {
      if (!_treadmillPaired && await widget.treadmill.pairedName() == null) {
        return;
      }
    } catch (e) {
      debugPrint('treadmill pairing read on resume failed: $e');
      return;
    }
    if (!mounted || _state != _ScreenState.recording) return;
    await _toggleTreadmillMode(true);
  }

  /// Finalize a resumed partial into a completed run without continuing to
  /// record (the "Finish" choice). Mirrors the pre-existing crash-recovery
  /// finalize: stamp `recovered_from_crash`, save locally, and clear the
  /// in-progress file — the SyncService pushes it to the cloud on its next
  /// trigger. Stays on the idle surface with a confirmation banner. Save is
  /// guarded: if it throws, the in-progress file is left in place so the next
  /// launch can retry.
  Future<void> _finalizeResumedPartial(cm.Run partial) async {
    final run = finishedFromPartial(partial);
    bool saved = false;
    try {
      final kept = await widget.runStore
          .saveRecording(run,
              owner: recordingOwner(partial), unlessHeld: true);
      if (kept == null) return await _dropForErasedOwner();
      saved = true;
    } catch (e) {
      debugPrint('Finalize resumed partial save failed: $e');
    }
    if (saved) await widget.runStore.clearInProgress();
    if (!mounted) return;
    _showTopBanner(
      saved ? _l10n.runResumeSavedBanner : _l10n.runSaveFailedRelaunch,
      duration: const Duration(seconds: 4),
    );
  }

  /// Say why live HR isn't coming, and offer the remedy that can actually
  /// fix it — the choice itself is pure, in [bleConnectFailureDisclosure].
  /// L4 auxiliary: banner only, the run is untouched either way.
  void _discloseHrConnectFailure() {
    final disclosure = bleConnectFailureDisclosure(
      _l10n,
      widget.heartRate.lastUnavailable,
    );
    _showTopBanner(
      disclosure.message,
      duration: const Duration(seconds: 6),
      actionLabel: disclosure.actionLabel,
      onAction: disclosure.actionLabel == null
          ? null
          : disclosure.opensAppSettings
              ? _openBleAppSettings
              : _reconnectHeartRate,
    );
  }

  /// Deep-link to the app's OS settings page so a denied Bluetooth grant can
  /// be restored. Never throws — this runs mid-recording.
  Future<void> _openBleAppSettings() async {
    try {
      await openAppSettings();
    } catch (e) {
      debugPrint('openAppSettings (BLE grant) failed: $e');
    }
  }

  /// Manual heart-rate reconnect, driven by the "Reconnect" affordance on
  /// the strap-not-found banner. Best-effort L4 aux effect — wrapped so a
  /// BLE failure can never disturb the live recording. The status stream the
  /// banner reads from updates on its own as the connect progresses.
  Future<void> _reconnectHeartRate() async {
    try {
      final ok = await widget.heartRate.reconnect();
      if (!mounted) return;
      if (!ok) {
        _showTopBanner(
          _l10n.runHrStrapStillNotFound,
          duration: const Duration(seconds: 4),
        );
      }
    } catch (e) {
      debugPrint('Manual HR reconnect failed: $e');
    }
  }

  /// Turn treadmill (FTMS belt) live mode on/off mid-run. An L4 auxiliary
  /// effect layered on top of the live recording: on a failure it shows a
  /// banner and reverts the toggle, never tearing down the recorder. The
  /// recorder's [RunRecorder.setTreadmillSample] self-guards (own try/catch,
  /// drops bad samples), so this is the second layer of the contract — the
  /// L0 clock + L1 distance path survive any belt failure. Each effect
  /// (stream listen, recorder call) gets its own guard + debugPrint; the
  /// catch here is the toggle-level fallback, not a widened single catch.
  Future<void> _toggleTreadmillMode(bool on) async {
    if (on) {
      try {
        await _treadmillSub?.cancel();
        _treadmillSub = widget.treadmill.stream.listen(
          (sample) {
            try {
              _recorder?.setTreadmillSample(
                sample.speedMps,
                totalDistanceMetres: sample.totalDistanceMetres,
              );
            } catch (e) {
              debugPrint('treadmill setTreadmillSample failed: $e');
            }
            if (mounted) {
              setState(() => _treadmillSpeedKmh = sample.instantaneousSpeedKmh);
            }
          },
          onError: (Object e) {
            debugPrint('treadmill sample stream error: $e');
          },
        );
        if (!mounted) {
          // The listen above outlives dispose() — the subscription it stored
          // was never in _treadmillSub when dispose() cancelled.
          await _treadmillSub?.cancel();
          _treadmillSub = null;
          return;
        }
        setState(() {
          _treadmillMode = true;
          _treadmillUsed = true;
          _treadmillSpeedKmh = null;
        });
        // A belt that was off / out of range at launch reports connectFailed
        // and never auto-retries — offer a one-tap reconnect, mirroring HR.
        if (_treadmillStatus == BleTreadmillStatus.connectFailed) {
          _showTopBanner(
            _l10n.runTreadmillNotFound,
            duration: const Duration(seconds: 6),
            actionLabel: _l10n.runReconnect,
            onAction: _reconnectTreadmill,
          );
        }
      } catch (e) {
        debugPrint('Enabling treadmill mode failed: $e');
        await _treadmillSub?.cancel();
        _treadmillSub = null;
        if (mounted) {
          setState(() => _treadmillMode = false);
          _showTopBanner(_l10n.runTreadmillNotFound);
        }
      }
    } else {
      await _treadmillSub?.cancel();
      _treadmillSub = null;
      try {
        _recorder?.clearTreadmillMode();
      } catch (e) {
        debugPrint('clearTreadmillMode failed: $e');
      }
      if (mounted) {
        setState(() {
          _treadmillMode = false;
          _treadmillSpeedKmh = null;
        });
      }
    }
  }

  /// Manual treadmill reconnect from the belt-not-found banner. Best-effort
  /// L4 aux effect — a BLE failure can never disturb the live recording.
  Future<void> _reconnectTreadmill() async {
    try {
      final ok = await widget.treadmill.reconnect();
      if (!mounted) return;
      if (!ok) {
        _showTopBanner(
          _l10n.runTreadmillNotFound,
          duration: const Duration(seconds: 4),
        );
      }
    } catch (e) {
      debugPrint('Manual treadmill reconnect failed: $e');
    }
  }

  void _onSnapshot(RunSnapshot snapshot) {
      final unit = widget.preferences.unit;

      // Sensor liveness comes from the fix's own acceptance time, never
      // from `currentPosition != null`: the recorder re-emits the LAST fix
      // on every 1 s tick, so a non-null position outlives the sensor and
      // a total GPS blackout would otherwise look permanently healthy.
      // Also latch _everHadGpsFix so we know whether to fall back to the
      // pedometer for distance.
      // GPS-lost is about distance, so it reads the later of the blue dot's
      // fix and the estimator's: under canopy the estimator keeps 20-50 m
      // fixes that never move the dot.
      final fixedAt = snapshot.positionFixedAt;
      if (fixedAt != null) {
        _lastSnapshotAt = fixedAt;
        if (!_everHadGpsFix) _everHadGpsFix = true;
      }
      final distanceAt = snapshot.distanceFixedAt;
      final lastAt = _lastSnapshotAt;
      if (distanceAt != null && (lastAt == null || distanceAt.isAfter(lastAt))) {
        _lastSnapshotAt = distanceAt;
      }
      final positionFresh = fixedAt != null &&
          DateTime.now().difference(fixedAt) <= _gpsLostThreshold;

      // Extend the elevation-gain accumulator with any new waypoints. The
      // recorder only appends to the track (no reordering / truncation
      // during a run), so processing just the tail is correct.
      final track = snapshot.track;
      if (track.length < _elevationProcessedCount) {
        // Defensive reset — shouldn't happen unless the recorder was
        // swapped out from under us (discard → new run inside the same
        // lifecycle, which does go through _discard anyway).
        _elevationGain.reset();
        _elevationProcessedCount = 0;
      }
      for (int i = _elevationProcessedCount; i < track.length; i++) {
        _elevationGain.add(track[i]);
      }
      _elevationProcessedCount = track.length;
      // The stored track, not the line: off-line canopy fixes still carry
      // the distance they credited.
      _moving.extend(snapshot.storedTrack);
      if (!_manualPaused) {
        final activeSince = _activeSince ??= DateTime.now();
        final fixAt = snapshot.currentPosition?.timestamp;
        _latestFixAt = fixAt;
        if (_stillSince == null &&
            fixAt != null &&
            fixedAt != null &&
            !fixedAt.isBefore(activeSince)) {
          _stillSince = fixAt;
        }
      }

      // Update the mirror fields so internal consumers (_saveInProgress,
      // _refreshLockScreenNotification, the _formattedX getters) see the
      // latest values immediately. No setState — the UI rebuilds are
      // driven by _statsNotifier below so only the stats-consuming
      // subtrees rebuild, not the whole screen.
      _elapsed = snapshot.elapsed;
      _distanceMetres = snapshot.distanceMetres;
      _pace = snapshot.currentPaceSecondsPerKm;
      _track = track;
      _storedTrack = snapshot.storedTrack;
      _currentPosition = snapshot.currentPosition;
      _routeProgress = snapshot.routeProgress;
      _routeAlong = snapshot.routeAlongMetres;
      final routeFix = snapshot.currentPosition;
      if (routeFix != null && snapshot.positionTrusted) {
        _routeFix = (lat: routeFix.lat, lng: routeFix.lng);
      }
      // Mirror only — the visible banner flips through _checkGpsHealth's
      // setState (2 s cadence) so the GPS-rate snapshot stream never drives
      // a full-screen rebuild.
      _weakGpsLatest = snapshot.weakGps;
      _statsNotifier.value = _LiveStats(
        elapsed: _elapsed,
        distanceMetres: _distanceMetres,
        pace: _pace,
        track: _track,
        currentPosition: _currentPosition,
        routeAlong: _routeAlong,
        routeProgress: _routeProgress,
      );
      // Debug-only sanity check that the mirror fields and the notifier
      // carry the same values. If a future edit updates one without the
      // other (the classic regression path when someone "cleans up" the
      // dual write), this trips immediately in dev builds. Stripped in
      // release by the Dart compiler.
      assert(() {
        final v = _statsNotifier.value;
        return v.elapsed == _elapsed &&
            v.distanceMetres == _distanceMetres &&
            identical(v.track, _track);
      }(), 'Mirror fields and _statsNotifier desynced — update them together.');

      // Every auxiliary effect below runs behind its own try/catch — if any
      // one fails (TTS init error, network race-ping error, flaky route
      // math on a corrupt route) the rest still fire, and the core stats
      // update above stays intact. The layering rule is: L0 (clock) and
      // L1 (GPS distance / pace in the setState above) must not be broken
      // by any failure in L4 auxiliaries.

      // L4 — Structured-workout runner. Pure snapshot consumer; emits
      // events (transitions, halfway / last-50m / pace-drift cues) onto
      // an async stream that _onWorkoutEvent drains, so ordering vs the
      // L0/L1 update above doesn't matter for cue synchrony. Wrapped so
      // a future runner change (e.g. corrupted step list, out-of-bounds
      // index) can't freeze the visible counters.
      try {
        final wr = _workoutRunner;
        if (wr != null && !wr.isComplete) {
          wr.onSnapshot(snapshot);
          _publishWorkoutBand();
        }
      } catch (e) {
        debugPrint('workout runner snapshot failed: $e');
      }

      // L4 — Guided-run coach cues. The clock is the recorder's own monotonic
      // elapsed, which STOPS on a manual pause, so a runner who stops to
      // retie a lace still hears "five minutes in" at five minutes of
      // RUNNING and skips nothing. The cursor advances even when the cues are
      // muted: a mark is a moment, not a queue, so un-muting at 12 minutes
      // must not then dump the 5- and 10-minute cues at once.
      try {
        final guided = _guidedRun;
        final nowSec = snapshot.elapsed.inSeconds;
        if (guided != null && nowSec > _guidedCueSec) {
          final due = cuesDue(guided, _guidedCueSec, nowSec);
          _guidedCueSec = nowSec;
          if (widget.preferences.audioCues && _guidedCuesEnabled) {
            for (final cue in due) {
              _ttsCue('announceGuidedCue',
                  () => widget.audioCues.announceGuidedCue(cue.text));
            }
          }
        }
      } catch (e) {
        debugPrint('guided-run cue dispatch failed: $e');
      }

      // L4 — Live race spectator ping. Requires a real, FRESH GPS fix that
      // the recorder accepted onto its line (race_pings has no weak flag, so
      // a weak fix is not offered); cadence throttled inside RaceController.
      // Network / Supabase realtime can throw; swallow and keep going.
      try {
        final pos = livePublishPoint(
          snapshot,
          now: DateTime.now(),
          freshWithin: _gpsLostThreshold,
          allowWeak: false,
        )?.point;
        // The controller names whoever is signed in on the ping.
        if (pos != null && !_ownerErased && !_replaced(_startedBy)) {
          widget.raceController?.pushPing(
            lat: pos.lat,
            lng: pos.lng,
            distanceM: snapshot.distanceMetres,
            elapsedS: snapshot.elapsed.inSeconds,
            bpm: _currentBpm,
          );
        }
      } catch (e) {
        debugPrint('raceController.pushPing failed: $e');
      }

      // L4 — Live-race finish detection. A paused runner is not racing, so
      // a paused pass through the zone is not a finish. Each fix is offered
      // once, timed at the device-clock instant it was received (the clock
      // the server offset is measured against). A fix the movement filter
      // rejected (a teleport) is not offered: it could land inside the
      // finish zone.
      try {
        final rc = widget.raceController;
        final pos = snapshot.currentPosition;
        if (rc != null &&
            rc.followsRecording &&
            !_ownerErased &&
            pos != null &&
            fixedAt != null &&
            fixedAt != _raceFixOfferedAt &&
            positionFresh &&
            snapshot.positionTrusted &&
            !_manualPaused &&
            !_stopRequested) {
          _raceFixOfferedAt = fixedAt;
          final finish = rc.offerFix(
            lat: pos.lat,
            lng: pos.lng,
            coveredM: snapshot.distanceMetres,
            at: fixedAt,
          );
          if (finish != null) unawaited(_onRaceAutoFinish(finish));
        }
      } catch (e) {
        debugPrint('raceController.offerFix failed: $e');
      }

      // L4 — Live park course timing (#1446). The tracker reads the line the
      // recorder saves; a paused recording adds no fixes to it.
      try {
        if (!_stopRequested) _offerLiveCourse(track, snapshot.distanceMetres);
      } catch (e) {
        debugPrint('live course timing failed: $e');
      }
      // L4 — Long-course mode (#1446). Any failure puts the receiver back
      // to full rate; the recording itself is never touched.
      try {
        _updateLongCourseRate(track);
      } catch (e) {
        debugPrint('long-course rate failed: $e');
        _restoreFullFixRate();
      }
      // The off-course banner reads the tracker after every fix, so it
      // clears with the attempt (finished, or back in the start box) and
      // follows the next checkpoint while it shows.
      try {
        final course = _liveCourse;
        _offCourseCue.value = course == null || _stopRequested
            ? null
            : _offCourseMessage(course);
      } catch (e) {
        debugPrint('off-course banner failed: $e');
      }

      // Debug builds only: the line-calibration capture (#1304 § 6) takes the
      // fixes by the same rule as the race detector above, race or not.
      try {
        if (kDebugMode) {
          LineCalibrationCapture.instance.offer(snapshot,
              fresh: positionFresh, paused: _manualPaused || _stopRequested);
        }
      } catch (e) {
        debugPrint('line calibration capture failed: $e');
      }

      // L4 — Live spectator broadcast (separate from race-mode pings).
      // Active only when the user has tapped "Share live link"; throttled
      // inside the broadcaster. Same swallow-on-fail rule as race pings.
      // Gated on freshness so the spectator's live_freshness reads an
      // honest "updated N min ago" during a signal blackout instead of a
      // fresh, stationary runner re-pinged off a frozen coordinate. The
      // point is the end of the recorder's line, never a rejected fix, and
      // a weak-GPS fix is published flagged while nothing clears the gate
      // (livePublishPoint).
      try {
        final lb = _liveBroadcaster;
        final publish = lb == null || !lb.isActive || _recordingApi == null
            ? null
            : livePublishPoint(
                snapshot,
                now: DateTime.now(),
                freshWithin: _gpsLostThreshold,
              );
        if (lb != null && publish != null) {
          final pos = publish.point;
          lb.pushPing(
            lat: pos.lat,
            lng: pos.lng,
            distanceM: snapshot.distanceMetres,
            elapsedS: snapshot.elapsed.inSeconds,
            bpm: _currentBpm,
            ele: pos.elevationMetres,
            weakGps: publish.weakGps,
          );
        }
      } catch (e) {
        debugPrint('liveBroadcaster.pushPing failed: $e');
      }

      // L4 — Off the route or the timed course: the one handler, with its
      // reminders and its "back on route".
      try {
        _watchOffRoute(snapshot);
      } catch (e) {
        debugPrint('off-route handler failed: $e');
      }

      // L4 — Off-route → auto-notify trusted contact (docs/features/safety.md).
      // A departure sustained on fresh fixes after the route was joined makes
      // an alert due; it is sent, and sent again until the server answers.
      // Pure decision + best-effort RPC; a failure here can't disturb the
      // core stats above.
      try {
        final escalation = _offRouteEscalation;
        if (escalation != null) {
          // Deliverability gates the clock, not only the send: while no live
          // share is running the contact would be sent a dead link, so the
          // departure is not counted until one is.
          if (!_offRouteEscalationDeliverable) {
            escalation.interrupt();
          } else if (escalation.update(
            _offRouteReading(snapshot),
            DateTime.now().millisecondsSinceEpoch,
          )) {
            _escalateOffRoute(escalation);
          }
        }
      } catch (e) {
        debugPrint('off-route escalation check failed: $e');
      }

      // L4 — The followed route's turns, laps and end, from the one route
      // model and the one turn state.
      try {
        _followRouteCues(snapshot);
      } catch (e) {
        debugPrint('route cues failed: $e');
      }

      // L4 — Where the workout's pace dot starts from: the place on the
      // route the current step began.
      try {
        final runner = _workoutRunner;
        if (runner != null) {
          final progress = snapshot.routeProgress;
          _ghostAnchor.note(
            step: runner.currentStepIndex,
            alongM: progress?.alongM,
            reverse: progress?.direction == cm.RouteDirection.reverse,
            stepElapsed: runner.stepElapsed,
          );
        }
      } catch (e) {
        debugPrint('workout dot anchor failed: $e');
      }

      // L4 — Pace alert (skip for cycling — pace target doesn't apply).
      // With an active race-strategy phase the phase's derived target pace
      // takes over from the static preference, and the cue speaks
      // the correction amount instead of a bare "speed up". While a
      // structured workout is live its runner owns the pace cues — each
      // step's own target and tolerance, or none on a walk-run — so this
      // alert stands down until the workout completes or is abandoned
      // (decisions § 2075).
      try {
        final phaseTarget = _phasePlan.isNotEmpty && _phaseIndex >= 0
            ? phaseTargetPaceSecPerKm(
                _phasePlan[_phaseIndex], _strategyGoalPaceSecPerKm)
            : null;
        final target =
            phaseTarget ?? widget.preferences.targetPaceSecPerKm.toDouble();
        if (!_activityType.usesSpeed &&
            target > 0 &&
            _pace != null &&
            widget.preferences.audioCues &&
            widget.preferences.voiceCueEnabled(VoiceCue.paceAlerts) &&
            !_paceCuesMuted &&
            !(_workoutRunner?.ownsPaceCues ?? false)) {
          final diff = _pace! - target;
          final lastAlert = _lastPaceAlertAt;
          final canAlert = lastAlert == null ||
              DateTime.now().difference(lastAlert).inSeconds >
                  kPaceAlertRateLimitSeconds;
          if (canAlert && diff.abs() > kPaceAlertDriftSecPerKm) {
            _lastPaceAlertAt = DateTime.now();
            // Round the spoken correction to 5 s so the cue stays terse;
            // sub-5 s residue isn't actionable mid-run.
            final unitFactor = unit == DistanceUnit.mi ? 1.609344 : 1.0;
            final delta = ((diff.abs() * unitFactor) / 5).round() * 5;
            _ttsCue(
                'announcePaceAlert',
                () => widget.audioCues.announcePaceAlert(
                      tooSlow: diff > 0,
                      deltaSecPerUnit: delta > 0 ? delta : null,
                      unit: unit,
                    ));
            // Haptic companion to the TTS so the runner notices even
            // with headphones paused or ambient noise masking the cue.
            // Two sharp pulses for "speed up", one for "slow down" — the
            // direction is distinguishable by feel alone. Over the native
            // channel, not HapticFeedback, so it lands with the screen off.
            _runHaptic(paceAlertHaptic(tooSlow: diff > 0));
          }
        }
      } catch (e) {
        debugPrint('pace-alert cue failed: $e');
      }

      // L4 — Race-strategy phase transition. Phase membership is by
      // recorded distance, not distance-along-route, so it works with or
      // without a followed route. The first announcement waits for 50 m of
      // movement so it doesn't cancel the start cue (a new speak() call
      // interrupts the previous utterance).
      try {
        final phaseDistance = _displayDistanceMetres;
        if (_phasePlan.isNotEmpty && phaseDistance > 50) {
          final idx = phaseAt(_phasePlan, phaseDistance);
          if (idx >= 0 && idx != _phaseIndex) {
            _phaseIndex = idx;
            if (widget.preferences.audioCues &&
                widget.preferences.voiceCueEnabled(VoiceCue.phaseTransitions)) {
              final phase = _phasePlan[idx];
              _ttsCue(
                  'announcePhaseTransition',
                  () => widget.audioCues.announcePhaseTransition(
                        index: idx + 1,
                        total: _phasePlan.length,
                        intent: phase.intent,
                        targetPaceSecPerKm: phaseTargetPaceSecPerKm(
                            phase, _strategyGoalPaceSecPerKm),
                        unit: unit,
                      ));
            }
          }
        }
      } catch (e) {
        debugPrint('phase transition cue failed: $e');
      }

      // L4 — Cutoff catch-up voice cue. When the live projection
      // says the next cutoff is tight or slipping away, speak the distance
      // and the flat pace still sufficient to make it. Only a WORSENING
      // status bypasses the two-minute throttle — margin noise flapping
      // tight↔behind must not re-announce on every flip — and nothing
      // fires while manually paused (the frozen snapshot would repeat the
      // identical warning at an aid-station stop forever). A cutoff whose
      // limit has truly passed (eta.limitPassed, never inferred from a
      // null pace — that also means merely "too close to project") is
      // announced once as unreachable rather than given an impossible
      // pace.
      try {
        if (_cutoffLegs.isNotEmpty &&
            !_manualPaused &&
            widget.preferences.audioCues &&
            widget.preferences.voiceCueEnabled(VoiceCue.cutoffCatchUp)) {
          final stale = _gpsLost || _weakGpsLatest;
          final eta = _cutoffEta(_statsNotifier.value, stale);
          final status = eta?.status;
          if (eta != null &&
              (status == LiveCutoffStatus.tight ||
                  status == LiveCutoffStatus.behind)) {
            int rank(LiveCutoffStatus? s) => switch (s) {
                  LiveCutoffStatus.behind => 2,
                  LiveCutoffStatus.tight => 1,
                  _ => 0,
                };
            final escalated = rank(status) > rank(_lastCutoffCueStatus);
            final lastCue = _lastCutoffCueAt;
            final canCue = lastCue == null ||
                DateTime.now().difference(lastCue).inSeconds > 120;
            if (escalated || canCue) {
              final rp = eta.requiredPaceSecPerKm;
              if (rp != null) {
                _lastCutoffCueAt = DateTime.now();
                _lastCutoffCueStatus = status;
                _ttsCue(
                    'announceCutoffCatchUp',
                    () => widget.audioCues.announceCutoffCatchUp(
                          distanceToM: eta.distanceToM,
                          requiredPaceSecPerKm: rp,
                          unit: unit,
                        ));
              } else if (escalated && eta.limitPassed) {
                _lastCutoffCueAt = DateTime.now();
                _lastCutoffCueStatus = status;
                _ttsCue('announceCutoffUnreachable',
                    () => widget.audioCues.announceCutoffUnreachable());
              }
            }
          } else {
            _lastCutoffCueStatus = status;
          }
        }
      } catch (e) {
        debugPrint('cutoff catch-up cue failed: $e');
      }

      // L4 — Course-marker target cue. Crossing a marker that
      // carries a target time announces ahead/behind-plan. A crossing is
      // the along-route distance moving past position_m between
      // consecutive fixes; announced indices are remembered because GPS
      // jitter can walk the along-value backwards over a marker and would
      // otherwise re-announce it. The baseline advances OUTSIDE the cue
      // toggles: only the announcement is preference-gated, so flipping
      // the cue on mid-run (locally or via a settings-sync pull) can't
      // burst-announce every marker passed while it was off.
      try {
        final along = _routeAlong;
        if (_targetMarkers.isNotEmpty && along != null) {
          final last = _lastAlongM;
          _lastAlongM = along;
          if (last != null &&
              along > last &&
              widget.preferences.audioCues &&
              widget.preferences.voiceCueEnabled(VoiceCue.markerTargets)) {
            for (var i = 0; i < _targetMarkers.length; i++) {
              final m = _targetMarkers[i];
              if (m.positionM > last &&
                  m.positionM <= along &&
                  _announcedTargetMarkers.add(i)) {
                final deltaS = m.targetS - _elapsed.inSeconds;
                final label =
                    m.label.isNotEmpty ? m.label : _markerKindLabel(m.kind);
                _ttsCue(
                    'announceMarkerTarget',
                    () => widget.audioCues.announceMarkerTarget(
                          label: label,
                          deltaS: deltaS,
                        ));
              }
            }
          }
        }
      } catch (e) {
        debugPrint('marker target cue failed: $e');
      }

      // L4 — Distance tick snackbar + audio cue. Custom interval from
      // preferences overrides the activity-type default.
      try {
        final customInterval = widget.preferences.splitIntervalMetres;
        final tickInterval = customInterval > 0
            ? customInterval.toDouble()
            : _activityType.splitIntervalMetresFor(unit);
        final tickDistance = _displayDistanceMetres;
        final currentTick =
            UnitFormat.activityTicks(tickDistance, tickInterval);
        if (currentTick > _lastTickNotified && currentTick > 0) {
          _lastTickNotified = currentTick;
          final totalDistanceMetres = (currentTick * tickInterval).toDouble();
          final tail = _activityType.usesSpeed
              ? '${UnitFormat.speed(_pace, unit)} ${UnitFormat.speedLabel(unit)}'
              : '${UnitFormat.pace(_pace, unit)} ${UnitFormat.paceLabel(unit)}';
          final splitText = _l10n.runSplitTick(
            UnitFormat.distance(totalDistanceMetres, unit),
            tail,
          );
          _showRunNotice(splitText, duration: const Duration(seconds: 3));
          // Shade twin of the banner (#303): one fixed native id, so
          // each split replaces the previous row instead of stacking,
          // and the row auto-dismisses instead of demanding a swipe.
          _lockScreen.updateSplit(
            title: activityTypeLabel(_l10n, _activityType),
            text: splitText,
          );
          if (widget.preferences.audioCues &&
              widget.preferences.voiceCueEnabled(VoiceCue.splits)) {
            final avgPace = averagePaceSecPerKm(tickDistance,
                _averagingTime(_moving.movingTime).inSeconds);
            _ttsCue('announceSplit', () => widget.audioCues.announceSplit(
                  distanceTicks: currentTick,
                  paceSecondsPerKm: _pace,
                  unit: unit,
                  useSpeed: _activityType.usesSpeed,
                  tickIntervalMetres: tickInterval,
                  averagePaceSecondsPerKm: avgPace,
                  paceMode: widget.preferences.splitPaceMode,
                ));
          }
        }
      } catch (e) {
        debugPrint('split tick failed: $e');
      }

      // L4 — Lock-screen notification (Dart client already has its own
      // try/catch, but isolate here too for belt-and-suspenders).
      try {
        _refreshLockScreenNotification();
      } catch (e) {
        debugPrint('lock-screen notification update failed: $e');
      }
  }

  /// Local shim that adapts to the shared `showTopBanner` helper so
  /// internal call sites stay terse. Mounted check is here once so
  /// the call sites don't repeat it.
  void _showTopBanner(
    String message, {
    Duration duration = const Duration(seconds: 3),
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    if (!mounted) return;
    showTopBanner(
      context,
      message,
      duration: duration,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  /// The current stats as both lock screens render them: Android's ongoing
  /// notification and iOS's Live Activity. One builder because the two must
  /// never disagree — the labels used to be English literals on the notification
  /// while the title beside them was localized, so the one surface a runner
  /// reads mid-run through a pocket read half in their language. Reuses the run
  /// screen's own stat labels rather than minting more keys in seven catalogues.
  LiveActivityFrame _lockScreenFrame() {
    final unit = widget.preferences.unit;
    // Mirror the on-screen distance (GPS or pedometer-estimated with a
    // tilde prefix) so the lock-screen matches what the user sees.
    final rawDistance = UnitFormat.distance(_displayDistanceMetres, unit);
    return LiveActivityFrame(
      title: _manualPaused
          ? _l10n.runNotificationPausedTitle(activityTypeLabel(_l10n, _activityType))
          : activityTypeLabel(_l10n, _activityType),
      paused: _manualPaused,
      elapsed: _elapsed,
      elapsedText: _formatDuration(_elapsed),
      timeLabel: _l10n.runStatTime,
      distanceLabel: _l10n.runStatDistance,
      distanceText: _distanceIsEstimated ? '~$rawDistance' : rawDistance,
      paceLabel: _activityType.usesSpeed ? _l10n.runStatSpeed : _l10n.runStatPace,
      paceText: _activityType.usesSpeed
          ? '${UnitFormat.speed(_pace, unit)} ${UnitFormat.speedLabel(unit)}'
          : '${UnitFormat.pace(_pace, unit)} ${UnitFormat.paceLabel(unit)}',
      step: _lockScreenWorkoutStep(unit),
      route: _lockScreenRoute(unit),
    );
  }

  /// Its own catch for the same reason as [_lockScreenWorkoutStep].
  LockScreenRoute? _lockScreenRoute(DistanceUnit unit) {
    try {
      return lockScreenRoute(
        l10n: _l10n,
        unit: unit,
        progress: _routeProgress,
        chip: _topChip(_routeProgress)?.label,
        turn: _routeVoice?.guide.next,
      );
    } catch (e) {
      debugPrint('lock-screen route failed: $e');
      return null;
    }
  }

  /// Its own catch so a workout-runner fault costs the step line, not the
  /// time / distance / pace beside it.
  LockScreenStep? _lockScreenWorkoutStep(DistanceUnit unit) {
    try {
      return lockScreenStep(_workoutRunner, l10n: _l10n, unit: unit);
    } catch (e) {
      debugPrint('lock-screen workout step failed: $e');
      return null;
    }
  }

  /// Push the current stats to the native lock-screen notification,
  /// throttled to ~1 Hz so a burst of GPS fixes doesn't spam the
  /// NotificationManager. The native side reposts on geolocator's
  /// channel + id, so this replaces (rather than duplicates) the
  /// "Run in progress" row.
  void _refreshLockScreenNotification() {
    if (_state != _ScreenState.recording) return;
    final now = DateTime.now();
    final last = _lastNotificationAt;
    if (last != null && now.difference(last).inMilliseconds < 900) return;
    _lastNotificationAt = now;

    final frame = _lockScreenFrame();
    final content =
        runNotificationContent(frame, labelValue: _l10n.commonLabelValue);
    _lockScreen.update(
      title: content.title,
      text: content.text,
      bigText: content.bigText,
      paused: _manualPaused,
      elapsed: frame.elapsed,
      elapsedText: frame.elapsedText,
    );
    // iOS's half of the same surface. Offered at this 1 Hz rate and dropped
    // by the bridge's own cadence gate down to ~0.1 Hz, because ActivityKit
    // throttles frequent updates and each one costs battery over a run that
    // can last a day. The bridge swallows its own failures (L4).
    _liveActivity.update(frame);
  }

  /// Serialise the in-progress run to disk. Runs every 10s via
  /// [_incrementalSaveTimer] so a crash mid-run is recoverable.
  Future<void> _saveInProgress() async {
    final run = _inProgressCheckpoint();
    if (run == null) return;
    try {
      await widget.runStore.saveInProgress(run);
    } catch (e) {
      debugPrint('Incremental save failed: $e');
    }
    if (_ownerErased) return;
    // After the checkpoint, never ahead of it: the followed line is written
    // once a run and must not hold up the save that makes the run
    // recoverable.
    final route = _selectedRoute;
    if (route != null && _routeStoredForRun != run.id) {
      try {
        await widget.runStore.saveInProgressRoute(run.id, route);
        _routeStoredForRun = run.id;
      } catch (e) {
        debugPrint('In-progress route save failed: $e');
      }
    }
  }

  /// The run so far, in the shape the in-progress file holds, or null when
  /// nothing is recording. Built synchronously so `dispose` can take it before
  /// the recorder and workout runner it reads are released.
  cm.Run? _inProgressCheckpoint() {
    final id = _runId;
    final startedAt = _runStartedAtWall;
    if (id == null || startedAt == null) return null;
    if (_state != _ScreenState.recording) return null;

    // Mirror the indoor-estimate path in _stop() so a crash-recovered
    // treadmill run keeps its pedometer-based distance instead of being
    // promoted as 0 km.
    final indoorEstimate = !_everHadGpsFix &&
        _distanceMetres == 0 &&
        _displayDistanceMetres > 0;
    final metadata = <String, dynamic>{
      cm.MetadataKeys.activityType: _activityType.name,
      cm.MetadataKeys.inProgressSavedAt: DateTime.now().toIso8601String(),
      cm.MetadataKeys.createdByUserId: ?_startedBy,
      if (indoorEstimate || _indoorArmed) cm.MetadataKeys.indoor: true,
      if (indoorEstimate) cm.MetadataKeys.indoorEstimated: true,
      if (indoorEstimate) cm.MetadataKeys.distanceSource: 'pedometer',
      // So a resume of this checkpoint is still the indoor run that was
      // chosen, and a fix after it cannot replace the step distance.
      if (_indoorArmed) cm.MetadataKeys.indoorSource: 'chosen',
      // No estimator tag: this distance is the live forward filter's, not
      // the smoother's RunRecorder.stop() saves, so a crash-finalized run
      // stays on offer for the server recompute, which smooths the track.
      if (!indoorEstimate &&
          !(_recorder?.treadmillMode ?? false) &&
          (_recorder?.stepFilledDistanceMetres.round() ?? 0) > 0)
        cm.MetadataKeys.distanceStepFilledM:
            _recorder!.stepFilledDistanceMetres.round(),
      if (_steps > 0) cm.MetadataKeys.steps: _steps,
      if (_everHadGpsFix && _recorder?.locationProvider != null)
        cm.MetadataKeys.locationProvider: _recorder!.locationProvider,
      if (_recorder?.gnssSignalMetadata != null)
        cm.MetadataKeys.gnssSignal: _recorder!.gnssSignalMetadata,
      // Carried so a resume of this checkpoint can claim it again on save.
      if (!indoorEstimate &&
          !(_recorder?.treadmillMode ?? false) &&
          _storedTrack.isNotEmpty &&
          (_recorder?.storedTrackComplete ?? false))
        cm.MetadataKeys.trackComplete: true,
      // The active race strategy, so a crash-recovered run resumes its
      // phases (and the final save keeps the metadata the runner actually
      // executed against).
      if (_strategyPreset != null && _phasePlan.isNotEmpty)
        cm.MetadataKeys.pacingStrategy: <String, dynamic>{
          'preset': _strategyPreset!.wire,
          'distance_m': _resolvedStrategyDistanceM,
          if (_strategyGoalTimeS != null) 'goal_time_s': _strategyGoalTimeS,
        },
    };
    // The guided run this session is being recorded under, mirrored here so a
    // process-kill mid-script keeps the attribution on the recovered run.
    if (_guidedRun != null) {
      metadata[cm.MetadataKeys.guidedRunId] = _guidedRun!.id;
    }
    // Persist lap / aid-station marks so a process-kill mid-run can restore
    // them on resume (numbering + cumulative totals continue unbroken). The
    // recorder owns the canonical lap state; mirror it in the same shape
    // `stop()` writes so the loader reads one format.
    final recorderLaps = _recorder?.laps ?? const <LapSplit>[];
    if (recorderLaps.isNotEmpty) {
      metadata[cm.MetadataKeys.laps] = lapsToCanonicalJson(recorderLaps);
    }
    // Workout review trail — written here so a crash mid-workout
    // surfaces the planned-vs-actual table on the recovered run.
    // Empty map when no runner is active or no plan_workout_id is
    // linked. Mirrors the same call in _finishRun. See docs/followups
    // for the 7d "Crash-checkpoint resume for workouts" item.
    metadata.addAll(_workoutMetadata());
    return cm.Run(
      id: id,
      startedAt: startedAt,
      duration: _elapsed,
      distanceMetres:
          indoorEstimate ? _displayDistanceMetres : _distanceMetres,
      track: List.unmodifiable(_storedTrack),
      routeId: _selectedRoute?.id ?? _resumedRouteId,
      source: cm.RunSource.app,
      metadata: metadata,
    );
  }

  /// Update [_gpsLost] based on GPS-backed snapshot freshness. Drives the
  /// warning banner rendered in [_buildRecording]. Only fires once at
  /// least one real GPS fix has arrived — a run that starts without GPS
  /// (indoor / treadmill) shouldn't nag the user about signal loss.
  void _checkGpsHealth() {
    if (_state != _ScreenState.recording) return;
    final last = _lastSnapshotAt;
    // The recorder drops every fix while paused, so the fix age says
    // nothing about the sensor — a paused runner at an aid station has not
    // lost signal.
    final lost = last != null &&
        !_manualPaused &&
        DateTime.now().difference(last) > _gpsLostThreshold;
    // Weak-GPS only matters while the signal is still live; a full GPS-lost
    // state supersedes it (and carries its own, louder banner).
    final weak = _weakGpsLatest && !lost;
    final preciseOff = _recorder?.preciseLocationOff == true;
    if ((lost != _gpsLost ||
            weak != _weakGps ||
            preciseOff != _preciseLocationOff) &&
        mounted) {
      setState(() {
        _gpsLost = lost;
        _weakGps = weak;
        _preciseLocationOff = preciseOff;
      });
    }
  }

  /// L4 — tells the runner, once per share, when their live link has not
  /// delivered a single position (issue #1300 BUG-007). Every publish
  /// failure is swallowed so the recording is never touched, which also
  /// meant nobody ever learned a spectator was watching "Connecting".
  /// Non-blocking: a top banner, and the run carries on either way.
  void _checkLivePublishHealth() {
    try {
      // Paused, the recorder takes no fixes, so there is nothing to send.
      if (_manualPaused || _recordingApi == null) return;
      final lb = _liveBroadcaster;
      if (lb == null || !lb.takeNoPingWarning()) return;
      _showTopBanner(
        _l10n.runLiveShareNoPingYet,
        duration: const Duration(seconds: 6),
      );
    } catch (e) {
      debugPrint('live publish health check failed: $e');
    }
  }

  /// Poll location permission so we can surface a banner if the runner
  /// toggles it off in Android settings mid-run. The recorder's position
  /// stream will silently stall otherwise. Skipped for indoor runs that
  /// never had a GPS fix — those users have intentionally denied
  /// permission and don't need a banner reminding them.
  Future<void> _checkPermission() async {
    if (_state != _ScreenState.recording) return;
    try {
      final p = await Geolocator.checkPermission();
      final denied = p == LocationPermission.denied ||
          p == LocationPermission.deniedForever;
      // Only treat denial as "revoked mid-run" if we previously had a fix.
      // A run started in indoor mode stays indoor silently.
      final lost = denied && _lastSnapshotAt != null;
      if (lost != _permissionLost && mounted) {
        setState(() => _permissionLost = lost);
      }
    } catch (e) {
      debugPrint('Permission check failed: $e');
    }
  }

  /// Non-blocking notification that GPS isn't available for this run. The
  /// run still starts — the stopwatch ticks and the map shows its
  /// "Waiting for GPS…" placeholder — so a treadmill / indoor session
  /// still gets recorded. The snackbar carries a Settings shortcut so the
  /// user can enable the missing piece mid-run if they change their mind.
  void _notifyGpsUnavailable(Object? error) {
    debugPrint('RunRecorder.prepare failed: $error');
    if (!mounted) return;

    String message;
    String? actionLabel;
    VoidCallback? onAction;
    if (error is LocationServiceDisabledError) {
      message = _l10n.runGpsNoServiceSettings;
      actionLabel = _l10n.runSettings;
      onAction = () => Geolocator.openLocationSettings();
    } else if (error is LocationPermissionDeniedError) {
      message = error.forever
          ? _l10n.runGpsBlockedSettings
          : _l10n.runGpsPermissionPending;
      actionLabel = _l10n.runSettings;
      onAction = () => Geolocator.openAppSettings();
    } else {
      message = _l10n.runGpsSensorFailed;
    }

    // Top-anchored banner instead of a SnackBar so we don't cover the
    // Pause / Stop / Lap buttons in the bottom stats panel.
    _showTopBanner(
      message,
      duration: const Duration(seconds: 6),
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  /// The grant is approximate (iOS Precise Location off, Android
  /// approximate only), so the map and GPS distance will be missing or far
  /// off while the clock still records. The in-app remedy has already been
  /// offered by the time this shows — the recorder asked iOS for temporary
  /// full accuracy, and the idle page's precise-location row raises Android
  /// 12+'s upgrade-to-precise prompt — so Settings is what is left.
  void _notifyPreciseLocationOff() {
    if (!mounted) return;
    _showTopBanner(
      _l10n.runPreciseLocationOff,
      duration: const Duration(seconds: 8),
      actionLabel: _l10n.runSettings,
      onAction: () => Geolocator.openAppSettings(),
    );
  }

  /// Android has no temporary precise grant and iOS's one-shot prompt was
  /// already declined in [RunRecorder.prepare], so the app's location
  /// settings page is the only remaining way to turn precision back on.
  Future<void> _openPreciseLocationSettings() async {
    try {
      await Geolocator.openAppSettings();
    } catch (e) {
      debugPrint('openAppSettings (precise location) failed: $e');
    }
  }

  /// Explain what the runner just lost: under a foreground-only location
  /// grant ("While using the app") Android stopped feeding fixes while the
  /// app was off screen, so the clock kept running and the ground they
  /// covered while away was not counted. The copy says that and which option
  /// to pick, and no more: the banner is up for six seconds. It is only ever
  /// shown once the gap is evidenced by a stale fix (see
  /// [shouldDiscloseBackgroundLocationLimit]), never at run start.
  void _notifyBackgroundLocationLimited() {
    if (!mounted) return;
    _showTopBanner(
      _l10n.runBackgroundLocationPaused,
      duration: const Duration(seconds: 6),
      actionLabel: _l10n.runSettings,
      onAction: () => Geolocator.openAppSettings(),
    );
  }

  /// Read the user's privacy zones from the synced settings bag. Used
  /// by [LiveBroadcaster] to drop in-zone pings before they leave the
  /// device — without this gate the Go-hub transport leaks the
  /// runner's home/work coordinates to anonymous spectators (the
  /// `live_run_pings_drop_in_zone` trigger only protects the legacy
  /// Supabase path). Returns an empty list when settings aren't
  /// available (signed out, sync not yet wired) — equivalent to "no
  /// zones configured", which is the safe default behaviour.
  List<PrivacyZone> _currentPrivacyZones() {
    final service = widget.settingsSync?.service;
    if (service == null) return const [];
    try {
      final raw = service.effective<List<dynamic>>(
        privacyZonesKey,
        fallback: const <dynamic>[],
      );
      if (raw == null || raw.isEmpty) return const [];
      return raw
          .whereType<Map<String, dynamic>>()
          .map(PrivacyZone.fromJson)
          .toList(growable: false);
    } catch (e) {
      debugPrint('Privacy zones read failed: $e');
      return const [];
    }
  }

  /// audit/accessibility (2026-05-25) High — WCAG 4.1.3 (Status
  /// Messages). State transitions that a sighted user reads off the
  /// screen (pause / lap / start / finish) are inaudible to a
  /// TalkBack user because the recording surface uses a
  /// `ValueListenable` rather than `setState`, so the screen-reader
  /// announcer never fires automatically. `SemanticsService.announce`
  /// pushes a one-shot live-region message so the cue is screen-
  /// reader compatible (the TTS path in audio_cues.dart is gated on
  /// the user's `audioCues` preference and so cannot satisfy the
  /// status-message contract). Best-effort: a TTS-engine throw must
  /// not break the recording state machine — wrap in try / catch.
  void _announceA11yState(String message) {
    try {
      SemanticsService.announce(message, TextDirection.ltr);
    } catch (e) {
      debugPrint('SemanticsService.announce failed: $e');
    }
  }

  void _toggleManualPause() {
    if (_recorder == null) return;
    // Resuming a run held open after a line finish IS "Not finished?
    // Resume", from whichever control: a plain resume would leave the
    // finish filed and the window's timer about to stop the run.
    if (_manualPaused && _raceUndoOpen) {
      unawaited(_onRaceUndo());
      return;
    }
    if (_manualPaused) {
      _recorder!.resume();
      setState(() {
        _manualPaused = false;
        _activeSince = DateTime.now();
        _stillSince = null;
      });
      _announceA11yState(_l10n.runA11yResumed);
    } else {
      _recorder!.pause();
      setState(() {
        _manualPaused = true;
        _activeSince = null;
      });
      _announceA11yState(_l10n.runA11yPaused);
    }
  }

  void _markLap() {
    if (_recorder == null) return;
    final n = _recorder!.lap();
    if (n > 0) {
      setState(() => _lapCount = n);
      _showTopBanner(_l10n.runLapMarked(n),
          duration: const Duration(seconds: 2));
      _announceA11yState(_l10n.runLapMarked(n));
    }
  }

  Future<void> _stop() async {
    final recorder = _recorder;
    if (_stopRequested || recorder == null) return;
    _stopRequested = true;
    _routeCueEpoch++;
    _raceUndoTimer?.cancel();
    _raceUndoTimer = null;
    if (_raceUndoOpen && mounted) setState(() => _raceUndoOpen = false);
    final raw = await recorder.stop();
    unawaited(_persistStride(recorder));
    // L4: the stop is never held for this, and a failure only drops the note.
    try {
      final course = _liveCourse;
      _courseSettledSeconds = course?.settle(raw.track)?.timeSeconds;
      _courseStoppedShort = course?.stopsShort(raw.track) ?? false;
      _courseCueTimer?.cancel();
      _courseCue.value = null;
      _offCourseCue.value = null;
    } catch (e) {
      debugPrint('course stopped-short check failed: $e');
    }
    try {
      _coveredCourses = const [];
      final detector = _courseDetector;
      detector?.settle(raw.track);
      // The server counts a run that followed a course's route as having
      // chosen it, whether or not the phone could read the course.
      final followedRouteId =
          _selectedRoute?.id ?? _resumedRouteId ?? raw.routeId;
      _coveredCourses = _liveCourse != null || detector == null
          ? const []
          : _coveredBy(detector, followedRouteId);
      if (_liveCourse == null &&
          detector == null &&
          (_courseLookFailed || _courseLookInFlight) &&
          raw.track.length >= 2) {
        unawaited(_lookForCoursesAtStop(raw.track, followedRouteId));
      }
    } catch (e) {
      debugPrint('silent course settle failed: $e');
    }
    _snapshotSub?.cancel();
    _stepSub?.cancel();
    _baroSub?.cancel();
    _incrementalSaveTimer?.cancel();
    _gpsLostCheckTimer?.cancel();
    _permissionWatchdogTimer?.cancel();
    _lastNotificationAt = null;
    // geolocator's stopForeground(STOP_FOREGROUND_REMOVE) removes the
    // ongoing notification on stream cancel, but clear explicitly so a
    // slow service teardown doesn't leave a stale row on the lock screen.
    _lockScreen.clear();
    _liveActivity.stop();
    WakelockPlus.disable();

    // Tag the run with the chosen activity type + step count so the web
    // and future mobile views can display a consistent summary.
    final metadata = Map<String, dynamic>.from(raw.metadata ?? {});
    metadata[cm.MetadataKeys.activityType] = _activityType.name;
    if (_steps > 0) metadata[cm.MetadataKeys.steps] = _steps;
    // L4: run detail's course time line reads this; a failure only drops it.
    try {
      final course = _liveCourse;
      final timing = liveCourseTimingValue(
        loaded: course != null,
        started: _courseEverStarted ||
            (course != null && course.phase != LiveCoursePhase.waiting),
        finished: _courseEverFinished ||
            _courseSettledSeconds != null ||
            course?.phase == LiveCoursePhase.finished,
      );
      if (timing != null) metadata[cm.MetadataKeys.courseTiming] = timing;
    } catch (e) {
      debugPrint('course timing note failed: $e');
    }

    // The race-strategy plan this run was executed against, so the
    // detail views can grade the phases later. Registered in
    // docs/backend/metadata.md.
    if (_strategyPreset != null && _phasePlan.isNotEmpty) {
      metadata[cm.MetadataKeys.pacingStrategy] = <String, dynamic>{
        'preset': _strategyPreset!.wire,
        'distance_m': _resolvedStrategyDistanceM,
        if (_strategyGoalTimeS != null) 'goal_time_s': _strategyGoalTimeS,
      };
    }

    // The guided run this session was recorded under, so the detail views can
    // name the script that was playing. Registered in docs/backend/metadata.md.
    if (_guidedRun != null) {
      metadata[cm.MetadataKeys.guidedRunId] = _guidedRun!.id;
    }

    // Indoor fallback: if no GPS fix ever arrived but the pedometer ran,
    // save the estimated distance so the run history shows something
    // useful. Flagged in metadata so downstream views can mark it as
    // estimated rather than measured.
    final indoorEstimate = !_everHadGpsFix &&
        raw.distanceMetres == 0 &&
        _displayDistanceMetres > 0;
    if (indoorEstimate) {
      // `indoor` is the flag every consumer tests (qualifyingRuns excludes it
      // from the VDOT ceiling); `indoor_estimated` is audit-only. A pedometer
      // estimate is further from measured than the treadmill belt that already
      // sets `indoor`, so without this a stride constant that over-reads raises
      // the runner's VDOT — and with it every training pace and race
      // prediction — permanently, since the ceiling is a max over runs.
      metadata[cm.MetadataKeys.indoor] = true;
      metadata[cm.MetadataKeys.indoorEstimated] = true;
      metadata[cm.MetadataKeys.distanceSource] = 'pedometer';
      // The saved distance is the pedometer's, not the GPS estimator's.
      metadata.remove(cm.MetadataKeys.distanceEstimator);
      metadata.remove(cm.MetadataKeys.distanceStepFilledM);
    }

    // Average heart rate across the run (BLE chest-strap samples).
    if (_bpmSamples.isNotEmpty) {
      metadata[cm.MetadataKeys.avgBpm] = _bpmSamples.reduce((a, b) => a + b) / _bpmSamples.length;
    }
    await _hrSub?.cancel();
    _hrSub = null;
    await _hrStatusSub?.cancel();
    _hrStatusSub = null;
    await _treadmillSub?.cancel();
    _treadmillSub = null;
    await _treadmillStatusSub?.cancel();
    _treadmillStatusSub = null;

    // A belt run was chosen as indoor, and a hosted race keeps its run: its
    // result is already decided at this Stop.
    final noDistance = !_everHadGpsFix &&
        raw.distanceMetres == 0 &&
        _displayDistanceMetres == 0;
    var timeOnly = _timeOnlyChosen && !_everHadGpsFix;
    // An armed belt run whose belt never fed is not a belt run.
    final beltRun = _treadmillMode &&
        (!_indoorArmed ||
            raw.metadata?[cm.MetadataKeys.indoorSource] == 'treadmill');
    if (noDistance &&
        !_ownerErased &&
        !_timeOnlyChosen &&
        !beltRun &&
        widget.raceController?.isHosting != true) {
      if (!await _keepRunWithoutDistance()) {
        if (_liveBroadcaster?.isActive ?? false) await _stopLiveShare();
        _discard();
        return;
      }
      timeOnly = true;
    }
    // No GPS ever measured this run, so it stays out of the VDOT ceiling the
    // same way the pedometer and belt sources do.
    if (timeOnly) metadata[cm.MetadataKeys.indoor] = true;
    if (_indoorArmed) {
      metadata[cm.MetadataKeys.indoor] = true;
      metadata.putIfAbsent(cm.MetadataKeys.indoorSource, () => 'chosen');
    }

    // The line finish the runner undid, so a re-time from this track does
    // not find it again (decisions § 2450).
    final undoneAt = widget.raceController?.undoneFinishAt;
    if (undoneAt != null) {
      metadata[cm.MetadataKeys.raceUndoneFinishAt] = undoneAt.toIso8601String();
    }

    // Structured-workout review trail. Three keys are registered in
    // [docs/backend/metadata.md]: plan_workout_id, workout_step_results,
    // workout_adherence. The web run-detail "Workout" section reads
    // them to render a planned-vs-actual table. _activeWorkoutId
    // covers both the in-app "tap card → load runner" entry and the
    // pass-as-prop entry; metadata is written whenever a runner ran.
    // The same helper runs in _saveInProgress so a crashed mid-workout
    // run keeps its review trail on recovery (decisions §7d / followups).
    metadata.addAll(_workoutMetadata());

    // Prefer the stable id generated at _begin() over the recorder's
    // stop-time uuid so the saved run matches any incremental in-progress
    // file that may have been written while recording.
    final runId = _runId ?? raw.id;
    final resolvedRouteId =
        _selectedRoute?.id ?? _resumedRouteId ?? raw.routeId;
    final distanceMetres =
        indoorEstimate ? _displayDistanceMetres : raw.distanceMetres;

    // Persona-hunt Round 2 #4: compute embedded best efforts (per
    // canonical distance) over the GPS track and merge into metadata;
    // the api_client save path lifts them onto the promoted fastest_*_s
    // columns (20270325_001) so the SQL `personal_records` trigger can
    // pick up a sub-20 5k inside an 18 km long run. Helper is null-safe
    // + idempotent + a no-op for tracks under 3 points. The whole stored
    // track, off-track fixes included: the bests replay it through the
    // distance estimator, and those fixes are the estimator's input.
    final enrichedMetadata = enrichMetadataWithEmbeddedBests(
      track: raw.track,
      metadata: metadata,
    );

    var run = cm.Run(
      id: runId,
      startedAt: _runStartedAtWall ?? raw.startedAt,
      duration: raw.duration,
      distanceMetres: distanceMetres,
      track: raw.track,
      routeId: resolvedRouteId,
      source: raw.source,
      externalId: raw.externalId,
      metadata: enrichedMetadata,
      createdAt: raw.createdAt,
    );

    // Persist the run BEFORE clearing the in-progress recovery file, and
    // never gate the save on `mounted` — the recorder is already stopped
    // and the data lives in memory, so a navigation or process kill after
    // this point must not lose it. The two ordering invariants together
    // (save-then-clear, save-not-gated-on-mounted) close the data-loss
    // window that bit a real user in May 2026: clearInProgress() ran
    // first, then setState + an awaited audio cue, then save() — if the
    // OS killed the app during the audio cue, both in_progress.json AND
    // the saved run file were gone, the run was lost forever. If save
    // throws (disk full, isolate crash, plugin failure) we deliberately
    // skip clearInProgress so the next launch promotes the partial via
    // the recovery path in main.dart. Pinned by
    // architecture_guards_test.dart#_stop saves before clearInProgress.
    // Without health-data consent the heart rate stays on screen during the
    // run and is not saved (decisions § 2514). Consent unknown (offline at
    // the start) keeps it on this device; the upload strips it then.
    final heartRateNotSaved =
        _healthConsent == false && cm.runHasHeartRate(run);
    if (heartRateNotSaved) run = cm.runWithoutHeartRate(run);

    final owner = _startedBy;
    bool localSaved = false;
    bool ownerErased = false;
    try {
      ownerErased =
          await widget.runStore.saveRecording(run, owner: owner) == null;
      localSaved = !ownerErased;
    } catch (e) {
      debugPrint('Run save failed: $e');
    }
    if (ownerErased) {
      await widget.runStore.clearInProgress();
      if (mounted) {
        _closeRecording(
            keepCheckpoint: false, message: _l10n.runNotKeptAccountDeleted);
      }
      return;
    }
    if (localSaved) {
      await widget.runStore.clearInProgress();
      // Best-effort write-back to Health Connect (persona #36) when the
      // user opted in. Android-only + fire-and-forget — a HC failure must
      // never touch the save flow or the finish UI.
      if (Platform.isAndroid &&
          widget.preferences.writeToHealthConnect &&
          !_replaced(owner)) {
        unawaited(HealthConnectExporter.writeRun(run).catchError((Object e) {
          debugPrint('Health Connect write-back failed: $e');
          return false;
        }));
      }
    }

    if (!mounted) return;
    if (_replaced(owner)) {
      await _closeForItsOwner(run, saved: localSaved);
      return;
    }
    final guidedWasArmed = _guidedRun != null;
    setState(() {
      _finishedRun = run;
      _finishedRunSaved = localSaved;
      _heartRateNotSaved = heartRateNotSaved;
      _setScreenState(_ScreenState.finished);
      // A guided run is armed for ONE recording — the metadata above has the
      // attribution, and leaving it armed would silently script the next run.
      _guidedRun = null;
      _guidedCueSec = -1;
      if (!localSaved) {
        _syncError = _l10n.runSaveFailedRelaunch;
      }
    });
    if (guidedWasArmed) _pushGuidedRunToWatch('');
    _announceA11yState(_l10n.runA11yFinished);

    if (widget.preferences.audioCues &&
        widget.preferences.voiceCueEnabled(VoiceCue.startFinish)) {
      try {
        await widget.audioCues.announceFinish(
          distanceMetres: run.distanceMetres,
          elapsed: run.duration,
          unit: widget.preferences.unit,
        );
      } catch (e) {
        debugPrint('announceFinish failed: $e');
      }
    }

    // If the local save failed, skip the cloud push — local is the
    // source of truth and pushing a row whose authoritative copy isn't
    // on disk would diverge web from mobile until the next reconciliation.
    if (!localSaved) return;

    // L4 — Auto-link unmatched runs to a saved route. Runs AFTER the finish
    // screen is up: the RPC ships the whole track over the network with a
    // 15 s timeout, and awaiting it before the flip left the recording UI on
    // screen for seconds after the hold completed. It still runs before the
    // cloud push so the first upload carries the route id.
    final api = _apiFor(owner);
    if (resolvedRouteId == null &&
        api != null &&
        api.userId != null &&
        run.track.length >= 2) {
      try {
        final line = cm.trackLine(run.track);
        final candidates = await api
            .fetchRouteLinkCandidates(line)
            .timeout(kBackendLoadTimeout);
        // The one saved route the run covers is linked here. When two fit,
        // nothing is filed: run detail asks which (decisions § 3011).
        final fits = cm.routesTheRunFits(
          candidates,
          line,
          distanceMetres,
          waypointsOf: (c) => c.waypoints,
        );
        final match = fits.length == 1 ? fits.single : null;
        if (match != null) {
          final linked = cm.Run(
            id: run.id,
            startedAt: run.startedAt,
            duration: run.duration,
            distanceMetres: run.distanceMetres,
            track: run.track,
            routeId: match.id,
            source: run.source,
            externalId: run.externalId,
            metadata: run.metadata,
            createdAt: run.createdAt,
          );
          await widget.runStore
              .saveRecording(linked, owner: owner);
          run = linked;
          if (mounted && _finishedRun?.id == linked.id) {
            setState(() {
              _finishedRun = linked;
              _coveredCourses = [
                for (final c in _coveredCourses)
                  if (c.routeId != match.id) c,
              ];
            });
          }
        }
      } catch (e) {
        debugPrint('Auto-link route_link_candidates failed: $e');
      }
    }

    // The summary can be closed while the rest is under way.
    bool showing() => _finishedRun?.id == run.id;
    final pushApi = _apiFor(owner);
    if (pushApi != null && pushApi.userId != null) {
      try {
        // Honour the user's privacy_default setting. `public` →
        // is_public=true at insert time so the user doesn't have to
        // tap "share" on every run. `followers` → followers_only, the
        // followers level (stored private until audience sharing is on,
        // decisions § 1875). `private` / unknown → leave is_public
        // null (reads as "not public" everywhere). A live broadcast does NOT
        // override this: the live window's public opt-in ends with
        // the run, and keeping the saved run public is an explicit
        // post-stop choice (_resolvePostLiveVisibility, issue #664).
        //
        // `.timeout` so a hung backend (Supabase down, edge function
        // misconfigured) doesn\'t leave the user stuck on the finish
        // summary forever. The run is already saved locally above
        // (line `runStore.save(run)`) and WorkManager will retry the
        // cloud sync on the next periodic schedule.
        await _pushFinishedRun(pushApi, run);
        if (mounted && showing()) setState(() => _synced = true);
      } catch (e) {
        debugPrint('Auto-sync failed: $e');
        if (mounted && showing()) {
          setState(() => _syncError = _l10n.runSyncFailedSaveOffline);
        }
      }
    } else {
      if (mounted && showing()) {
        setState(() => _syncError = owner == null
            ? _l10n.runSavedOffline
            : widget.runStore.isErased(owner)
                ? _l10n.runNotKeptAccountDeleted
                : _l10n.runSavedForItsAccount);
      }
    }

    // Live broadcast wind-down. Two things to do, both best-effort:
    //   1. Stamp runs.concluded_at so the spectator page shows a real
    //      conclusion instead of inferring "finished" from ping absence.
    //      Stamped while the stub is still readable so an open
    //      spectator's ~15s poll can flip to the conclusion card. Driven by
    //      [_liveConcludeOwed], so a mid-run stop-share whose stamp failed
    //      gets its retry here.
    //   2. Detach the broadcaster so a stray late-arriving snapshot
    //      doesn't try to ping a concluded run id.
    // This is the ONLY teardown of the broadcast — navigating away or
    // minimizing keeps it live (the run screen is a keep-alive tab), so a
    // shared link stays valid until the run actually finishes here.
    // The saved run's visibility is resolved separately below
    // (_resolvePostLiveVisibility) — the live window's public opt-in
    // must not silently outlive the run (issue #664).
    final lb = _liveBroadcaster;
    final broadcasterActiveAtStop = lb != null && lb.isActive;
    if (_liveConcludeOwed) {
      final api2 = _apiFor(owner);
      if (api2 != null && api2.userId != null) {
        try {
          await api2.concludeLiveBroadcast(run.id).timeout(kBackendLoadTimeout);
          _liveConcludeOwed = false;
        } catch (e) {
          debugPrint('concludeLiveBroadcast failed: $e');
        }
      }
    }
    if (broadcasterActiveAtStop) {
      lb.detach();
      _liveShareActive.value = false;
    }

    // If this run was hosting a live race, submit the finisher time so
    // the leaderboard updates without the user having to remember to.
    if (mounted) {
      await widget.raceController?.submitResult(
        runId: run.id,
        durationS: run.duration.inSeconds,
        distanceM: run.distanceMetres,
      );
    }

    await _resolvePostLiveVisibility(
      run.id,
      owner: owner,
      broadcasterActiveAtStop: broadcasterActiveAtStop,
    );
  }

  /// End a run whose owner is not the one signed in: it is saved as theirs,
  /// and the screen goes back to its start rather than showing their summary.
  /// The live share's row is theirs too, so its conclusion waits with the run.
  Future<void> _closeForItsOwner(cm.Run run, {required bool saved}) async {
    try {
      await widget.raceController?.submitResult(
        runId: run.id,
        durationS: run.duration.inSeconds,
        distanceM: run.distanceMetres,
      );
    } catch (e) {
      debugPrint('race result not filed: $e');
    }
    if (!mounted) return;
    _closeRecording(
      keepCheckpoint: !saved,
      message:
          saved ? _l10n.runSavedForItsAccount : _l10n.runSaveFailedRelaunch,
    );
  }

  /// Back to the start screen from a stopped recording, with [message] in
  /// place of its summary.
  void _closeRecording(
      {required bool keepCheckpoint, required String message}) {
    _liveBroadcaster?.detach();
    _unloadWorkout();
    if (_selectedRoute != null) _setFollowedRoute(null);
    if (_guidedRun != null) {
      _guidedRun = null;
      _pushGuidedRunToWatch('');
    }
    _discard(keepCheckpoint: keepCheckpoint);
    _announceA11yState(_l10n.runA11yFinished);
    _showTopBanner(message, duration: const Duration(seconds: 8));
  }

  /// Post-stop visibility resolution for a run that had a live broadcast
  /// (issue #664). beginLiveBroadcast's stub is is_public=true — the
  /// opt-in to the LIVE window only. Left alone, that flip silently
  /// outlives the run (saveRun's upsert clears it on success, but a
  /// failed cloud save leaves the public stub, and the old stop path
  /// re-asserted it unconditionally), bypassing the deliberate consent
  /// flow run_detail's _confirmMakePublic implements. So: the saved run
  /// follows the runner's default visibility, and keeping it public is
  /// an explicit choice —
  ///   - default already public → nothing to resolve;
  ///   - broadcast still active at stop → AlertDialog: keep public
  ///     (makeRunPublic) or keep private (makeRunPrivate, also the
  ///     dismiss/fail-closed direction);
  ///   - broadcast stopped mid-run → no dialog (the runner already ended
  ///     the share); quietly assert makeRunPrivate so a failed cloud
  ///     save can't leave the stub public.
  /// Auxiliary to the save (L4): the run is already persisted locally,
  /// and a failed flip is disclosed via banner, never rethrown.
  Future<void> _resolvePostLiveVisibility(
    String runId, {
    required String? owner,
    required bool broadcasterActiveAtStop,
  }) async {
    final api = _apiFor(owner);
    final action = postLiveVisibilityActionOnStop(
      broadcastBegun: _liveBroadcastBegun,
      broadcasterActiveAtStop: broadcasterActiveAtStop,
      defaultPublic: widget.preferences.newRunsArePublic,
      signedIn: api != null && api.userId != null,
      broadcastWasPublic: _liveBroadcastPublic,
    );
    _liveBroadcastBegun = false;
    _liveBroadcastPublic = false;
    if (action == PostLiveVisibilityAction.none) return;

    var keepPublic = false;
    if (action == PostLiveVisibilityAction.prompt && mounted) {
      keepPublic = await showDialog<bool>(
            context: context,
            builder: (ctx) {
              _keepPublicQuestion = ModalRoute.of(ctx);
              return AlertDialog(
                key: const ValueKey('live-share-keep-public-dialog'),
                scrollable: true,
                title: Text(_l10n.runLiveShareEndedTitle),
                content: Text(_l10n.runLiveShareEndedBody),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: Text(_l10n.runLiveShareKeepPrivate),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: Text(_l10n.runLiveShareKeepPublic),
                  ),
                ],
              );
            },
          ) ??
          false;
      _keepPublicQuestion = null;
    }

    try {
      // Asked again: the account can change while the question is up.
      final sender = _apiFor(owner);
      if (sender == null) {
        throw StateError('the account that shared the run is not signed in');
      }
      if (keepPublic) {
        await sender.makeRunPublic(runId).timeout(kBackendLoadTimeout);
      } else {
        await sender.makeRunPrivate(runId).timeout(kBackendLoadTimeout);
      }
    } catch (e) {
      debugPrint('post-live visibility update failed: $e');
      if (mounted && !_replaced(owner)) {
        _showTopBanner(keepPublic
            ? _l10n.runDetailMakePublicFailed(friendlyError(_l10n, e))
            : _l10n.runDetailMakePrivateFailed(friendlyError(_l10n, e)));
      }
    }
  }

  Future<void> _confirmDiscardMidRun() async {
    final ok = await confirmDestructive(
      context,
      title: _l10n.runDiscardDialogTitle,
      body: _l10n.runDiscardDialogBody,
      confirmLabel: _l10n.runDiscard,
      cancelLabel: _l10n.runKeepRunning,
    );
    if (ok) _discard();
  }

  void _discard({bool keepCheckpoint = false}) {
    // The summary of a run that could not be saved says it is still to be
    // recovered, and the checkpoint is the only copy left to recover.
    if (_state == _ScreenState.finished && !_finishedRunSaved) {
      keepCheckpoint = true;
    }
    // A finished run has spent its workout; keeping the runner would write
    // its plan_workout_id and step results into the next run's metadata. A
    // false start (countdown cancel, mid-run discard) keeps the choice the
    // runner made and only rewinds it, as the guided run below does.
    if (_state == _ScreenState.finished) {
      _unloadWorkout();
      // The same goes for its route: left selected, the next run, anywhere
      // else, was told it was off it and was saved as an attempt on it.
      if (_selectedRoute != null) _setFollowedRoute(null);
    } else {
      _rewindLoadedWorkout();
    }
    _snapshotSub?.cancel();
    _stepSub?.cancel();
    _baroSub?.cancel();
    _treadmillSub?.cancel();
    _treadmillSub = null;
    _treadmillStatusSub?.cancel();
    _treadmillStatusSub = null;
    _treadmillMode = false;
    _treadmillSpeedKmh = null;
    _countdownTimer?.cancel();
    _incrementalSaveTimer?.cancel();
    _gpsLostCheckTimer?.cancel();
    _permissionWatchdogTimer?.cancel();
    _recorder?.dispose();
    _recorder = null;
    _preRunFixesAllowed.value = true;
    _prepareFuture = null;
    _prepareError = null;
    _stepSamples.clear();
    _lastSnapshotAt = null;
    _startRequested = false;
    _stopRequested = false;
    _routeCueEpoch++;
    _runId = null;
    _startedBy = null;
    _runStartedAtWall = null;
    _raceUndoTimer?.cancel();
    _raceUndoTimer = null;
    _raceUndoOpen = false;
    _clearLiveCourse();
    // A discarded recording files no race result and times nothing more.
    widget.raceController?.detachRecorder();
    // Clear the share intent + indicator so the next run starts private —
    // a sticky flag would silently re-broadcast a fresh run the runner
    // never chose to share.
    _liveShareRequested = false;
    _liveBroadcastBegun = false;
    _liveBroadcastPublic = false;
    _liveConcludeOwed = false;
    _liveShareActive.value = false;
    _pedometerRetries = 0;
    _gpsLost = false;
    _weakGps = false;
    _weakGpsLatest = false;
    _preciseLocationOff = false;
    _leftForegroundAt = null;
    _backgroundLimitDisclosed = false;
    // Strategy choice survives into the next run; the built plan and the
    // per-recording cue trackers do not. The armed guided run follows the same
    // rule — a discarded false start should not cost the runner the choice
    // they made, only the cues it already spoke.
    _guidedCueSec = -1;
    _phasePlan = const [];
    _phaseIndex = -1;
    _lastAlongM = null;
    _announcedTargetMarkers.clear();
    _lastCutoffCueAt = null;
    _lastCutoffCueStatus = null;
    _permissionLost = false;
    _everHadGpsFix = false;
    _timeOnlyChosen = false;
    _indoorArmed = false;
    _elevationGain.reset();
    _elevationProcessedCount = 0;
    _raceFixOfferedAt = null;
    _moving.reset();
    _treadmillUsed = false;
    _activeSince = null;
    _stillSince = null;
    _latestFixAt = null;
    _statsNotifier.value = _LiveStats.empty;
    // Fire-and-forget — if we discarded mid-run, drop the in-progress file.
    if (!keepCheckpoint) widget.runStore.clearInProgress();
    _lockScreen.clear();
    _liveActivity.stop();
    _lastNotificationAt = null;
    WakelockPlus.disable();
    setState(() {
      _setScreenState(_ScreenState.idle);
      _elapsed = Duration.zero;
      _distanceMetres = 0;
      _pace = null;
      _track = [];
      _storedTrack = [];
      _currentPosition = null;
      _routeAlong = null;
      _lastTickNotified = 0;
      _steps = 0;
      _startSteps = 0;
      _stepBaselineSet = false;
      _stepsCarriedIn = 0;
      _cadence = 0;
      _finishedRun = null;
      _finishedRunSaved = false;
      _synced = false;
      _syncError = null;
      _manualPaused = false;
      _lapCount = 0;
      _routeProgress = null;
      _routeFix = null;
      _resumedRouteId = null;
      _followedThisRun = false;
      _routeStoredForRun = null;
      _offRouteEscalation = null;
      _safetyNudgeVisible = false;
      _lastPaceAlertAt = null;
    });
    // Deleted during the run or the countdown just discarded.
    _dropDeletedRoute();
  }

  @override
  void dispose() {
    orphanedRecording.removeListener(_onOrphanedRecording);
    // The recorder dies with this State, so a dispose mid-run ends the GPS
    // session; it must not also end the run. Checkpoint it while the
    // recorder and workout runner it reads still exist: the next run screen
    // offers to resume it in this process, and the in-progress file carries
    // it to the next cold start (decisions § 2352).
    // Guarded on its own so a failure here can never skip the releases below.
    try {
      final checkpoint = _inProgressCheckpoint();
      if (checkpoint != null) {
        orphanedRecording.value = checkpoint;
        widget.runStore.saveInProgress(checkpoint).catchError((Object e) {
          debugPrint('Tear-down checkpoint save failed: $e');
        });
      }
    } catch (e) {
      debugPrint('Tear-down checkpoint failed: $e');
    }
    // A disposed recording surface is no longer recording, so release the
    // nav-shell swipe lock (issue #490) — leaving it latched would trap the
    // shell in non-swipeable state.
    _releaseShellSignals();
    WidgetsBinding.instance.removeObserver(this);
    liveShareEnders.remove(_endShareAtSignOut);
    pendingStartWorkout.removeListener(_onPendingStartWorkout);
    pendingArmGuidedRun.removeListener(_onPendingArmGuidedRun);
    runStopRequests.removeListener(_onDockedStopRequest);
    runRouteRequests.removeListener(_onRouteRequest);
    widget.routeStore.removeListener(_dropDeletedRoute);
    runStartRequests.removeListener(_onDockedStartRequest);
    runSummaryDismissRequests.removeListener(_onSummaryDismissRequest);
    widget.raceController?.removeListener(_onRaceChange);
    if (widget.raceController?.onStartLineCrossed == _onRaceStartCrossed) {
      widget.raceController?.onStartLineCrossed = null;
    }
    _raceUndoTimer?.cancel();
    widget.preferences.removeListener(_onPrefsChange);
    widget.runStore.removeListener(_onPrefsChange);
    widget.runStore.removeListener(_onOwnerMayBeErased);
    widget.training.removeListener(_onTrainingChange);
    widget.shown?.removeListener(_onShownChange);
    _trainingDebounce?.cancel();
    _snapshotSub?.cancel();
    _stepSub?.cancel();
    _baroSub?.cancel();
    _countdownTimer?.cancel();
    _incrementalSaveTimer?.cancel();
    _gpsLostCheckTimer?.cancel();
    _permissionWatchdogTimer?.cancel();
    // The strap stream is app-owned, but our subscriptions are not —
    // drop them so a mid-run screen tear-down doesn't leak listeners.
    _hrSub?.cancel();
    _hrStatusSub?.cancel();
    // The belt reader is app-owned (the singleton outlives the screen); only
    // our subscriptions are local — drop them, never disconnect the belt.
    _treadmillSub?.cancel();
    _treadmillStatusSub?.cancel();
    // Active top banner is global (Overlay-backed); dismiss any
    // entry we own so the screen tear-down doesn't leave one stuck.
    hideTopBanner();
    _workoutEventsSub?.cancel();
    _workoutRunner?.dispose();
    _workoutBand.dispose();
    _recorder?.dispose();
    _preRunFixesAllowed.dispose();
    _statsNotifier.dispose();
    _liveShareActive.dispose();
    _courseCueTimer?.cancel();
    _courseCue.dispose();
    _offCourseCue.dispose();
    _runNoticeTimer?.cancel();
    _runNotice.dispose();
    super.dispose();
  }

  String _strategyLabel(AppLocalizations l10n, RacePhasePreset p) =>
      switch (p) {
        RacePhasePreset.tenTenTen => l10n.runStrategyTenTenTen,
        RacePhasePreset.negativeSplit => l10n.runStrategyNegativeSplit,
        RacePhasePreset.even => l10n.runStrategyEven,
      };

  /// Pick (or clear) the guided run this recording will be scripted by.
  /// Mirrors the race-strategy sheet next door: the choice is armed on the
  /// idle screen and consumed by the L4 cue block once recording starts.
  Future<void> _pickGuidedRun() async {
    final l10n = _l10n;
    final library = guidedRunLibrary(l10n);
    final chosen = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => SheetScaffold(
        padding: EdgeInsets.zero,
        title: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(l10n.runGuidedRun),
        ),
        scrollBody: false,
        body: ListView(
          shrinkWrap: true,
          children: [
            RadioListTile<String>(
              value: '',
              groupValue: _guidedRun?.id ?? '',
              title: Text(l10n.runGuidedRunNone),
              onChanged: (v) => Navigator.pop(ctx, v),
            ),
            for (final g in library)
              RadioListTile<String>(
                value: g.id,
                groupValue: _guidedRun?.id ?? '',
                title: Text(g.title),
                subtitle: Text(l10n.runGuidedRunOption(
                    (g.durationSec / 60).round(), g.subtitle)),
                onChanged: (v) => Navigator.pop(ctx, v),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    _armGuidedRun(chosen.isEmpty ? null : findGuidedRun(l10n, chosen));
  }

  void _armGuidedRun(GuidedRun? guided) {
    setState(() {
      _guidedRun = guided;
      _guidedCueSec = -1;
    });
    _pushGuidedRunToWatch(guided?.id ?? '');
  }

  /// Arm (or, with an empty [id], clear) the same guided run on the custom
  /// watch, so a runner wearing it gets the script on the wrist rather than
  /// only in the phone's headphones.
  ///
  /// L4 and fire-and-forget: the radio may be absent, asleep, or refuse the
  /// frame, and none of that may touch the recording. Gated on a loopback
  /// backend like every other custom-watch push — the device is research-tier
  /// with no unit in anyone's hands (decisions § 71).
  void _pushGuidedRunToWatch(String id) {
    if (!isLocalSupabaseUrl(widget.devBackendUrl ?? maybeDevBackendUrl())) {
      return;
    }
    try {
      final client = WatchSyncClient(
        transport:
            (widget.watchTransportFactory ?? ReactiveBleWatchTransport.new)(),
        onRun: (_) async {},
      );
      unawaited(client.pushSettings(WatchSettings(guidedRunId: id)).catchError(
        (Object e) => debugPrint('guided-run watch arm failed: $e'),
      ));
    } catch (e) {
      debugPrint('guided-run watch arm failed (sync): $e');
    }
  }

  /// Pre-run race-strategy sheet: pick a phase preset, confirm the
  /// race distance (prefilled from the selected route), optionally set a
  /// goal time so the phases carry target paces.
  Future<void> _editRaceStrategy() async {
    final l10n = _l10n;
    final unit = widget.preferences.unit;
    final isMi = unit == DistanceUnit.mi;
    final resolved = _resolvedStrategyDistanceM;
    final distPrefill = resolved == null
        ? ''
        : (resolved / (isMi ? 1609.344 : 1000)).toStringAsFixed(2);
    final result = await showRaceStrategySheet(
      context,
      preset: _strategyPreset,
      distance: distPrefill,
      goal: _strategyGoalText,
      miles: isMi,
    );
    if (result != null && mounted) {
      final preset = result.preset;
      final distVal = parseTypedDecimal(result.distance);
      final manualM = distVal != null && distVal > 0
          ? distVal * (isMi ? 1609.344 : 1000.0)
          : null;
      setState(() {
        _strategyPreset = preset;
        // An untouched prefill is NOT a manual override — the plan must
        // keep following the selected route, or switching routes after
        // setting the strategy would build phases from the old route's
        // length.
        _strategyDistanceM =
            result.distance.trim() == distPrefill ? null : manualM;
        _strategyGoalText = result.goal.trim();
      });
      if (preset != null && _resolvedStrategyDistanceM == null) {
        _showTopBanner(l10n.runStrategyNeedsDistance);
      } else if (_strategyGoalText.isNotEmpty && _strategyGoalTimeS == null) {
        // A non-empty but unparseable goal time was silently dropped —
        // the phase target pace just went missing with no feedback.
        _showTopBanner(l10n.runStrategyInvalidGoal);
      }
    }
  }

  /// Load a planned workout into the current run-screen state — builds
  /// the [WorkoutRunner], hooks the band, and leaves the user in the
  /// idle screen ready to tap GO. Reused by today's-workout card; safe
  /// to call when no workout is currently set, idempotent if the same
  /// workout is selected twice.
  String? _workoutEffortTarget() {
    final wo = _activeWorkoutRow;
    if (wo == null) return null;
    final parts = [
      rpeTargetLabel(_l10n, wo.targetRpeMin, wo.targetRpeMax),
      if (hrPrescriptionGate)
        hrTargetLabel(_l10n, wo.targetHrMinBpm, wo.targetHrMaxBpm),
      // An open session is its note: there is no step to read instead.
      if (_workoutRunner?.steps.firstOrNull?.open ?? false)
        wo.notes?.trim(),
    ].whereType<String>().where((s) => s.isNotEmpty).toList();
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// [held] as the plan has it now, or null when it is no longer the session
  /// the runner asked for: gone from the plan, or "today's workout" that has
  /// since been moved, done or skipped elsewhere. A workout opened from
  /// another day is the runner's choice and only picks up its new steps.
  /// Offline the held copy stands, and the date saved with the run keeps it
  /// from completing a day it was moved to.
  Future<PlanWorkoutRow?> _workoutAsPlanned(PlanWorkoutRow held) async {
    final PlanWorkoutRow? now;
    try {
      now = await widget.training.fetchWorkout(held.id).timeout(_startCheckWait);
    } catch (e) {
      debugPrint('workout check before start failed: $e');
      return held;
    }
    if (now == null) return null;
    final today = toIsoDate(DateTime.now());
    if (toIsoDate(held.scheduledDate) != today) return now;
    final still = toIsoDate(now.scheduledDate) == today &&
        now.kind != 'rest' &&
        (!isWorkoutCompleted(now) || isWorkoutCompleted(held)) &&
        (now.skippedAt == null || held.skippedAt != null);
    return still ? now : null;
  }

  /// How long a Start waits to hear whether its workout still stands.
  static const _startCheckWait = Duration(seconds: 4);

  /// The part of it kept for the plan saved on the phone.
  static const _savedPlanWait = Duration(seconds: 1);

  /// Resolves false when the plan changed under the runner and nothing should
  /// start.
  Future<bool> _startStructuredWorkout(PlanWorkoutRow held) async {
    if (_state != _ScreenState.idle) return true;
    final planRead = _planPacesFor(held);
    final wo = await _workoutAsPlanned(held);
    if (!mounted) return false;
    if (wo == null) {
      showTopBanner(context, _l10n.runWorkoutPlanChanged);
      widget.training.serverMayHaveChanged();
      return false;
    }
    final paces = await planRead;
    if (!mounted) return false;
    if (_state != _ScreenState.idle) return true;
    final steps = expandPlanWorkoutSteps(wo, paces: paces);
    if (steps.isEmpty) {
      if (mounted) {
        showTopBanner(context, _l10n.runWorkoutNoStructure);
      }
      return true;
    }
    _workoutEventsSub?.cancel();
    _workoutRunner?.dispose();
    final runner = WorkoutRunner(steps: steps);
    _workoutEventsSub = runner.events.listen(_onWorkoutEvent);
    _disarmIndoor();
    setState(() {
      _workoutRunner = runner;
      _activeWorkoutId = wo.id;
      _activeWorkoutRow = wo;
    });
    _publishWorkoutBand();
    if (paces == null && workoutUsesPlanPaces(wo)) {
      showTopBanner(context, _l10n.runWorkoutPacesUnread,
          duration: kTopBannerMaxDuration);
    } else {
      showTopBanner(context, _l10n.runWorkoutLoaded(steps.length));
    }
    return true;
  }

  /// The planned-workout link and review trail a run carries, for the crash
  /// checkpoint and the final save alike. Empty when no workout is loaded.
  Map<String, dynamic> _workoutMetadata() {
    final runner = _workoutRunner;
    final row = _activeWorkoutRow ?? widget.initialWorkout;
    if (runner == null || row == null) return const <String, dynamic>{};
    return <String, dynamic>{
      ...runner.reviewMetadata(planWorkoutId: _activeWorkoutId ?? row.id),
      cm.MetadataKeys.planWorkoutDate: toIsoDate(row.scheduledDate),
    };
  }

  /// Drop the loaded workout: runner, its event subscription, the band and
  /// the ids the save path links the run to. Callers own the rebuild.
  void _unloadWorkout() {
    _workoutEventsSub?.cancel();
    _workoutEventsSub = null;
    _workoutRunner?.dispose();
    _workoutRunner = null;
    _activeWorkoutId = null;
    _activeWorkoutRow = null;
    _publishWorkoutBand();
  }

  /// Keep the loaded workout but start it again from its first step, so a
  /// false start does not carry the steps it already advanced through.
  void _rewindLoadedWorkout() {
    final old = _workoutRunner;
    if (old == null) return;
    _workoutEventsSub?.cancel();
    old.dispose();
    final runner = WorkoutRunner(steps: old.steps);
    _workoutEventsSub = runner.events.listen(_onWorkoutEvent);
    _workoutRunner = runner;
    _publishWorkoutBand();
  }

  // Rewind too: it throws away what the step it goes back to measured.
  final _workoutPressGate = DoubleTapGate();

  void _onSkipWorkoutStep() {
    final r = _workoutRunner;
    if (r == null || !_workoutPressGate.accept()) return;
    r.skipStep();
    _publishWorkoutBand();
  }

  void _onRewindWorkoutStep() {
    final r = _workoutRunner;
    if (r == null || !_workoutPressGate.accept()) return;
    if (r.rewindStep()) _publishWorkoutBand();
  }

  void _onAbandonWorkout() async {
    final r = _workoutRunner;
    if (r == null) return;
    final ok = await confirmDestructive(
      context,
      title: _l10n.runAbandonWorkoutTitle,
      body: _l10n.runAbandonWorkoutBody,
      confirmLabel: _l10n.runAbandon,
    );
    if (ok) {
      r.abandon();
      _workoutBand.value = WorkoutBandState(
        step: null,
        totalSteps: r.steps.length,
        currentIndex: r.currentStepIndex,
        progress: 0,
        remainingMetres: 0,
        actualPaceSecPerKm: null,
        adherence: PaceAdherence.onPace,
        complete: false,
        abandoned: true,
      );
    }
  }

  // ──────────────── Formatting ────────────────

  DistanceUnit get _unit => widget.preferences.unit;

  String get _formattedTime => _formatDuration(_elapsed);

  static String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = d.inSeconds % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  /// Distance the screen displays AND every distance-derived behaviour acts
  /// on — split ticks, split average pace, race-phase transitions. Cycling has
  /// no pedometer so its estimate is zero; there's no meaningful fallback for
  /// that activity.
  double get _displayDistanceMetres => liveDistanceMetres(
        everHadGpsFix: _everHadGpsFix,
        gpsDistanceMetres: _distanceMetres,
        steps: _steps,
        strideMetres: _activityType.strideMetres,
      );

  /// True when [_displayDistanceMetres] is pedometer-estimated rather than
  /// GPS-measured. Drives the tilde prefix and the "estimated" chip so the
  /// user knows the number isn't from GPS.
  bool get _distanceIsEstimated =>
      !_everHadGpsFix && _displayDistanceMetres > 0;

  String get _formattedDistanceValue {
    final base = UnitFormat.distanceValue(_displayDistanceMetres, _unit);
    return _distanceIsEstimated ? '~$base' : base;
  }

  String get _formattedPaceValue => UnitFormat.pace(_pace, _unit);

  Duration _averagingTime(Duration movingTime) => averagingTime(
      gpsMeasured: _everHadGpsFix && !_treadmillUsed,
      movingTime: movingTime,
      elapsed: _elapsed);

  /// Gated by [paceIsReady], the rule the live Pace tile and the workout
  /// band share, so Avg pace cannot show a standing start's 20:49 /mi while
  /// Pace still reads blank (issue #1300). Live and finished pass their
  /// moving time through the one formula.
  String _formattedAvgPaceValue(Duration movingTime) => UnitFormat.pace(
      readyAveragePaceSecPerKm(
          _displayDistanceMetres, _averagingTime(movingTime).inSeconds),
      _unit);

  String _formattedAvgSpeedValue(Duration movingTime) => UnitFormat.speed(
      readyAveragePaceSecPerKm(
          _displayDistanceMetres, _averagingTime(movingTime).inSeconds),
      _unit);

  /// Display only: the clock keeps running (decisions § 4).
  bool get _standingStill {
    if (_state != _ScreenState.recording || _manualPaused) return false;
    final last = _lastSnapshotAt;
    if (last == null || DateTime.now().difference(last) > _gpsLostThreshold) {
      return false;
    }
    return isStandingStill(
      latestFixAt: _latestFixAt,
      lastMovingAt: _moving.lastMovingAt,
      since: _stillSince,
    );
  }

  /// The estimate the saved run will show for the same distance, or null when
  /// the runner hides calories. Uses the display distance so indoor runs show
  /// non-zero calories from the pedometer estimate rather than always 0.
  String? get _formattedCalories {
    final shown = widget.settingsSync?.service
            ?.effective<bool>(SettingsKeys.showCalories) !=
        false;
    if (!shown) return null;
    return '${estimateRunCalories(
      distanceM: _displayDistanceMetres,
      weightKg: widget.preferences.bodyWeightKg,
      activityKcalPerKgPerKm: _activityType.kcalPerKgPerKm,
      gender: _viewerGenderOwner == widget.apiClient?.userId
          ? _viewerGender
          : null,
    )}';
  }

  String get _formattedElevation =>
      UnitFormat.elevationValue(_elevationGain.gainMetres, _unit);

  // ──────────────── Build ────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: switch (_state) {
        _ScreenState.idle => _buildIdle(context),
        _ScreenState.countdown ||
        _ScreenState.recording ||
        _ScreenState.paused =>
          // Whether the run is shared decides where the cards may stand.
          ValueListenableBuilder<bool>(
            valueListenable: _liveShareActive,
            builder: (context, _, _) => _buildLive(context),
          ),
        _ScreenState.finished => _buildFinished(context),
      },
    );
  }

  Widget _buildIdleSetupRow(AppLocalizations l10n) {
    final route = _selectedRoute;
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.45),
            child: IdleSetupChip(
              key: const ValueKey('run-idle-activity'),
              icon: _activityType.icon,
              label: activityTypeLabel(l10n, _activityType),
              trailing: Icons.arrow_drop_down,
              isSet: false,
              onPressed: _pickActivity,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: IdleSetupChip(
              key: const ValueKey('run-idle-route'),
              icon: Icons.route,
              label: route?.name ?? l10n.routePickerNoRoute,
              labelKey: route == null
                  ? null
                  : const ValueKey('run-followed-route-name'),
              expand: true,
              isSet: route != null,
              onPressed: _selectRoute,
              onClear: route == null ? null : () => _setFollowedRoute(null),
              clearKey: const Key('runClearRoute'),
              clearTooltip: l10n.runClearRouteTooltip,
            ),
          ),
          const SizedBox(width: 4),
          // Armed is the runner's intent, not only a live broadcaster: a
          // failed pre-GO begin is retried on GO, so the link is still theirs
          // to stop.
          ValueListenableBuilder<bool>(
            valueListenable: _liveShareActive,
            builder: (context, _, _) {
              final set = _idleOptionsSet(l10n, _liveShareArmed);
              final button = IconButton(
                key: const ValueKey('run-idle-options'),
                icon: Badge(
                  isLabelVisible: set.isNotEmpty,
                  smallSize: 8,
                  child: const Icon(Icons.tune),
                ),
                tooltip: l10n.runIdleOptions,
                onPressed: _openIdleOptions,
              );
              if (set.isEmpty) return button;
              return Semantics(
                container: true,
                button: true,
                label: l10n.runIdleOptionsSet(formatList(l10n, set)),
                onTap: _openIdleOptions,
                excludeSemantics: true,
                child: button,
              );
            },
          ),
        ],
      ),
    );
  }

  /// What the Options sheet holds that is set, by name, for the icon's dot and
  /// its screen-reader label.
  List<String> _idleOptionsSet(AppLocalizations l10n, bool liveArmed) => [
        if (_workoutRunner != null && _activeWorkoutRow != null)
          workoutKindLabel(l10n, workoutKindFromDb(_activeWorkoutRow!.kind)),
        if (_guidedRun case final guided?) guided.title,
        if (_strategyPreset case final preset?
            when _activityType == ActivityType.run)
          _strategyLabel(l10n, preset),
        if (liveArmed) l10n.runLiveShareArmed,
      ];

  Future<void> _pickActivity() async {
    final picked = await pickActivity(context, selected: _activityType);
    if (picked == null || !mounted || _state != _ScreenState.idle) return;
    setState(() => _activityType = picked);
  }

  /// Today's plan workout, while it is still to do and not the one loaded.
  PlanWorkoutRow? get _idleTodaysWorkout {
    final today = _planOverview?.todayWorkout;
    if (today == null || today.kind == 'rest') return null;
    if (today.completedRunId != null) return null;
    if (_workoutRunner != null && _activeWorkoutRow?.id == today.id) {
      return null;
    }
    return today;
  }

  Future<void> _openIdleOptions() async {
    final l10n = _l10n;
    final liveArmed = _liveShareArmed;
    final today = _idleTodaysWorkout;
    final guided = _guidedRun;
    final preset = _strategyPreset;
    final picked = await showModalBottomSheet<_IdleOption>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        Widget row(
          _IdleOption option, {
          required IconData icon,
          required String label,
          required String description,
          Widget? trailing,
        }) =>
            InkWell(
              key: ValueKey('run-idle-option-${option.name}'),
              onTap: () => Navigator.of(ctx).pop(option),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 4, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: AppMenuRow(
                          icon: Icon(icon),
                          label: label,
                          description: description,
                        ),
                      ),
                      trailing ?? const SizedBox(width: 12),
                    ],
                  ),
                ),
              ),
            );
        Widget clear(_IdleOption option, String tooltip) => IconButton(
              icon: const Icon(Icons.close),
              tooltip: tooltip,
              onPressed: () => Navigator.of(ctx).pop(option),
            );
        return SheetScaffold(
          padding: EdgeInsets.zero,
          title: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(l10n.runIdleOptions),
          ),
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (today != null)
                row(
                  _IdleOption.workout,
                  icon: Icons.calendar_month,
                  label: l10n.runIdleTodaysWorkout,
                  description:
                      workoutKindLabel(l10n, workoutKindFromDb(today.kind)),
                  trailing: Padding(
                    padding: const EdgeInsetsDirectional.only(end: 12),
                    child: Text(
                      l10n.planImportLoad,
                      style: Theme.of(ctx).textTheme.labelLarge?.copyWith(
                          color: AppSemanticColors.of(ctx).primaryText),
                    ),
                  ),
                ),
              row(
                _IdleOption.guided,
                icon: Icons.headset_mic_outlined,
                label: l10n.runGuidedRun,
                description: guided?.title ?? l10n.runIdleGuidedRunHint,
                trailing: guided == null
                    ? null
                    : clear(_IdleOption.clearGuided,
                        l10n.runClearGuidedRunTooltip),
              ),
              if (_activityType == ActivityType.run)
                row(
                  _IdleOption.strategy,
                  icon: Icons.flag_outlined,
                  label: l10n.runRaceStrategy,
                  description: preset == null
                      ? l10n.runIdleRaceStrategyHint
                      : _strategyLabel(l10n, preset),
                  trailing: preset == null
                      ? null
                      : clear(_IdleOption.clearStrategy,
                          l10n.runClearRaceStrategyTooltip),
                ),
              row(
                _IdleOption.live,
                icon: Icons.podcasts,
                label: liveArmed
                    ? l10n.runLiveShareArmed
                    : l10n.runShareLiveLink,
                description: l10n.runIdleLiveLinkHint,
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (picked == null || !mounted || _state != _ScreenState.idle) return;
    switch (picked) {
      case _IdleOption.workout:
        if (today != null) await _startStructuredWorkout(today);
      case _IdleOption.guided:
        await _pickGuidedRun();
      case _IdleOption.clearGuided:
        _armGuidedRun(null);
      case _IdleOption.strategy:
        await _editRaceStrategy();
      case _IdleOption.clearStrategy:
        // The same as None in the sheet: the typed distance and goal stay for
        // the next preset.
        setState(() => _strategyPreset = null);
      case _IdleOption.live:
        await (liveArmed ? _onLiveShareIndicatorTap() : _shareLiveLink());
    }
  }

  Widget _buildIdle(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    // On the phone shell the docked centre button is this page's Start, as
    // it is the Stop mid-run ([RunStartRequests]), so the panel draws no
    // second one a thumb's width above it. Where nothing is docked (the rail,
    // the keyboard up, a recorder mounted outside the shell) it keeps its own.
    final docked = RunStopDock.of(context);
    // Start is the L0/L1 entry point, so it floats over the scroll rather
    // than ending it: every card above (race, route, loaded workout) is
    // auxiliary, and when they stacked up Start was pushed under the bottom
    // bar and had to be scrolled to. The cards run on behind it under a
    // fade, so the page reads as continuing rather than cut off, and the
    // scroll is padded so the last card clears Start.
    final dockInset = DockedFabInset.of(context);
    return SafeArea(
      child: LayoutBuilder(builder: (context, constraints) {
        final startSize = idleStartButtonSize(constraints.maxHeight);
        final startArea =
            docked ? dockInset : idleStartAreaHeight(startSize, dockInset);
        final page = theme.scaffoldBackgroundColor;
        return Stack(
          children: [
            Positioned.fill(
              child: CustomScrollView(
                key: const ValueKey('run-idle-scroll'),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(
                        AppInsets.gutter, 16, AppInsets.gutter, 0),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 4),
                          _buildIdleSetupRow(l10n),
                          const SizedBox(height: 12),
                          // Only what this run will carry: the race it is armed
                          // for, the route it follows and the workout it loads.
                          // Today's workout, the next club event and the last run
                          // are Home's (issue #1374); this page used to repeat all
                          // three under its own Start.
                          if (widget.raceController != null)
                            ListenableBuilder(
                              listenable: widget.raceController!,
                              builder: (_, __) {
                                final race = widget.raceController!.active;
                                if (race == null) return const SizedBox.shrink();
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: RaceBanner(
                                    race: race,
                                    controller: widget.raceController!,
                                    onCountdownCue: _speakRaceCountdown,
                                  ),
                                );
                              },
                            ),
                          // A race draws its own lines and says its own
                          // start: the note is a park course's.
                          if (_selectedRoute != null && _raceCourse == null)
                            if (_followedCourseFor(_selectedRoute!.id)
                                case final course?)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: CourseLoadedNote(
                                  course: course,
                                  launch: widget.courseDirectionsLaunch,
                                ),
                              ),
                          if (_workoutRunner != null && _activeWorkoutRow != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: LoadedWorkoutCard(
                                workout: _activeWorkoutRow!,
                                onUnload: () => setState(_unloadWorkout),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  // What the next run's GPS will be, in the area the page has
                  // left: the map once location works, the one fix when it
                  // does not. It ends above the area Start floats in.
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppInsets.gutter),
                    sliver: PreRunStatusSliver(
                      probe: widget.preRunProbe,
                      shown: widget.shown,
                      fixesAllowed: _preRunFixesAllowed,
                      unit: widget.preferences.unit,
                      plannedRoute: _selectedRoute?.waypoints,
                      offlinePackRouteId: _selectedRoute?.id,
                      courseBoxes: _courseBoxes,
                      courseWalkIn: _courseWalkIn,
                      courseWalkLeft: _courseWalkLeftFor(_courseWalkIn),
                      glanceCourses: _glanceCourses,
                      nearbyCourses: _preRunCourseRead,
                      groupRunCourse: _preRunGroupRunRead,
                      onRunCourse: _runNearbyCourse,
                      dismissedLimits: _dismissedPreRunLimits(),
                      onLimitDismissed: _setPreRunLimitDismissed,
                      onFixAction: () => _idleFixActionAt = DateTime.now(),
                      indoorArmed: _indoorArmed && _plainRun,
                      indoorFromBelt: _treadmillPaired,
                      indoorCountsSteps: _activityType.strideMetres > 0,
                      onIndoorChanged: _plainRun
                          ? (on) => setState(() => _indoorArmed = on)
                          : null,
                      bottomPadding: 8 + startArea,
                    ),
                  ),
                ],
              ),
            ),
            if (!docked)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: startArea,
                child: Stack(
                  children: [
                    // Only the circle takes taps; a tap on the fade or
                    // beside Start reaches the card underneath it.
                    Positioned.fill(
                      child: IgnorePointer(
                        key: const ValueKey('run-idle-start-scrim'),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                page.withValues(alpha: 0),
                                page.withValues(alpha: 0.7),
                                page,
                              ],
                              stops: const [0, 0.5, 1],
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 16 + dockInset,
                      child: Center(
                        child: _buildIdleStartButton(theme, l10n, startSize),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      }),
    );
  }

  Widget _buildIdleStartButton(
      ThemeData theme, AppLocalizations l10n, double size) {
    // audit/accessibility (2026-05-25) High — WCAG 1.3.1 +
    // 4.1.2. The pre-fix tree was a bare GestureDetector
    // → Container → Text('START'); TalkBack saw a
    // generic tappable region with no role. Semantics
    // wraps the whole circle so the button is announced
    // as a discrete control with a meaningful label.
    return Semantics(
      excludeSemantics: true,
      onTap: _beginCountdown,
      key: const ValueKey('run-idle-start'),
      button: true,
      label: l10n.runStartA11yLabel,
      // The brand accent, not the success green: starting a
      // run is the app's primary action, and the dock's
      // Start-run button beside it is already the accent.
      // Green stays the in-run "resume" signal (§ 1769).
      child: GestureDetector(
        onTap: _beginCountdown,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: theme.colorScheme.primary.withOpacity(0.3),
              width: 3,
            ),
          ),
          padding: const EdgeInsets.all(8),
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: theme.colorScheme.primary,
              boxShadow: [
                BoxShadow(
                  color: theme.colorScheme.primary.withValues(alpha: 0.25),
                  blurRadius: 24,
                  spreadRadius: 4,
                ),
              ],
            ),
            // The circle is at most 140 px, so its label is
            // bounded by the graphic. "START" already fills
            // 117.5 of the 124 px interior in English at 1.0x —
            // French "DÉMARRER" and German "STARTEN" were being
            // broken mid-word, and 2x cropped every locale.
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    l10n.runStart,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: theme.colorScheme.onPrimary,
                      letterSpacing: 1.5,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLive(BuildContext context) {
    // Unified countdown + recording + paused subtree. Sharing a single
    // LiveRunMap instance across the countdown → recording flip preserves
    // its element identity (and therefore the flutter_map MapController,
    // tile cache attachment, and the interpolated-dot tween state) — the
    // stage transition becomes a chrome swap instead of an unmount-and-
    // remount, which is what produced the brief flash to the map's
    // default backdrop. Mirrors the watch_wear CountdownOverlay
    // (RunWatchApp.kt:264) which solves the same problem by keeping the
    // RouteMiniMap mounted under the digit.
    final isCountdown = _state == _ScreenState.countdown;
    final l10n = AppLocalizations.of(context);
    // The shell's docked centre button is the Stop while a run records on
    // the phone layout; the panel offering a second one beside it would be
    // two controls for one act. Anywhere else the panel keeps its own.
    final dockedStop =
        RunStopDock.of(context) && _state == _ScreenState.recording;
    final hasUtilityColumn = !isCountdown &&
        (_phasePlan.isNotEmpty ||
            _cutoffLegs.isNotEmpty ||
            _treadmillPaired ||
            widget.raceController != null);
    final offCourse =
        isCountdown || _raceUndoOpen ? null : _offCourseCue.value;
    final offRoute = _offRouteWarned && !_raceUndoOpen;
    final warned = !isCountdown && (offRoute || offCourse != null);
    final liveShare = _liveShareActive.value
        ? LiveShareIndicator(onTap: _onLiveShareIndicatorTap)
        : null;
    // The page owns every inset and lift here, so nothing below places itself
    // against the panel, the cards or the bars (§ 3192).
    return MapUnderPanel(
      seatBase: (context, mapWidth) => LiveRunMap.controlStackBase(
          context, mapWidth,
          creditMaxTextScale: _creditMaxTextScale(context)),
      seatRoom: (context, mapWidth, top) => LiveRunMap.controlStackRoom(
          context, mapWidth, top,
          creditMaxTextScale: _creditMaxTextScale(context)),
      bottomClearance: DockedFabInset.of(context),
      // On a phone on its side the stats stand beside the map, not under it.
      panelWidth: runSidePanelWidth,
      panelOverhang: CollapsiblePanel.handleOverhang,
      // Always-mounted map. During countdown stats.currentPosition may
      // be null (no snapshots until the prep stream lands a fix); fall
      // back to _currentPosition so the camera can centre on the most
      // recent fix _preload() captured. The two stay in sync once
      // recording starts (_onSnapshot writes both).
      map: (context, layout) => ValueListenableBuilder<_LiveStats>(
        valueListenable: _statsNotifier,
        builder: (context, stats, _) => ListenableBuilder(
          listenable: widget.preferences,
          builder: (context, _) => LiveRunMap(
            track: stats.track,
            currentPosition: stats.currentPosition ?? _currentPosition,
            plannedRoute:
                _selectedRoute?.waypoints ?? _liveCourse?.segment.points,
            routeAlongM: isCountdown ? null : stats.routeAlong,
            routeReversed: stats.routeProgress?.direction ==
                cm.RouteDirection.reverse,
            showRouteEnds: true,
            courseMarkers: _routeMarkerPins,
            liveCheckpoints:
                isCountdown ? const [] : _liveCheckpointMarks(),
            offlinePackRouteId: _selectedRoute?.id,
            bottomPadding: layout.foot,
            endPadding: layout.end,
            activity: isCountdown ? null : _activityType,
            ghostPosition: _computeGhostPosition(),
            approximateLocation: !isCountdown && _preciseLocationOff,
            indoor: _recorder?.indoor ?? false,
            courseStartGate: _raceCourse?.startGate,
            courseFinishGate: _raceCourse?.finishGate,
            courseBoxes: _courseBoxes,
            courseWalkIn: _courseWalkIn,
            headingUp: widget.preferences.mapHeadingUp,
            onHeadingUpChanged:
                isCountdown ? null : widget.preferences.setMapHeadingUp,
            // Not under the countdown's scrim: a tap there falls to its
            // tap-anywhere cancel, so Re-centre in the 3-2-1 would
            // discard the start.
            controlStack: !isCountdown,
            controlStackLift: layout.lift,
            controlStackTop: layout.top,
            creditMaxTextScale: _creditMaxTextScale(context),
            dimTiles: shouldDimRecordingMap(
              isCountdown: isCountdown,
              keepScreenOn: widget.preferences.keepScreenOn,
              dimWhileRecording: widget.preferences.dimScreenWhileRecording,
            ),
          ),
        ),
      ),
      // Off the route or a timed course the warning, and the live share under
      // it, outrank every card but a finish to undo.
      warningBottom: warned
          ? (context, mapWidth, end) => RunTopOverlay.warningBottomOf(
              context, mapWidth, end,
              offCourse: offCourse, shared: liveShare != null)
          : null,
      // On it the cards keep their room, in the form that leaves the next turn
      // whole where one does, and never cover the live share.
      guideBottom: !isCountdown && !_raceUndoOpen && _selectedRoute != null
          ? (context, mapWidth, end) => RunTopOverlay.turnBottomOf(
              context, mapWidth, end,
              shared: liveShare != null)
          : null,
      heldBottom: !isCountdown && liveShare != null
          ? (context, mapWidth, end) => RunTopOverlay.shareBottomOf(context, end)
          : null,
      // Every top-anchored overlay in ONE column — see [RunTopOverlay].
      topBand: isCountdown
          ? null
          : (context, layout, onBottom) => RunTopOverlay(
                bottomClearance: layout.foot + layout.base,
                endInset: layout.end,
                stackClearance: LiveRunMap.controlStackRow +
                    LiveRunMap.controlStackLifted(layout.lift),
                pinnedHeight:
                    _selectedRoute == null ? 0 : NextTurnPill.heightOf(context),
                warned: warned,
                cardsHeight: warned ? 0 : layout.lift,
                onBottom: onBottom,
                // Structured-workout band — only mounts when the run was
                // started from a planned workout. Reads through its own
                // ValueListenable so the band rebuilds on transitions /
                // progress without forcing a Stack-wide rebuild.
                workoutBand: _workoutRunner == null
                    ? null
                    : WorkoutExecutionBand(
                        state: _workoutBand,
                        onSkip: _onSkipWorkoutStep,
                        onRewind: _onRewindWorkoutStep,
                        onAbandon: _onAbandonWorkout,
                        effortTarget: _workoutEffortTarget(),
                      ),
                nextTurn: ValueListenableBuilder<_LiveStats>(
                  valueListenable: _statsNotifier,
                  builder: (context, stats, _) => NextTurnPill(
                    turn: _routeVoice?.guide.next,
                    progress: stats.routeProgress,
                    unit: _unit,
                    quietOffRoute: _routeOffRouteQuiet,
                  ),
                ),
                // Standing confirmation that a broadcast is on (issue #613),
                // and the only mid-run tap target to re-share the link or
                // stop sharing.
                liveShare: liveShare,
                badges: ValueListenableBuilder<_LiveStats>(
                  valueListenable: _statsNotifier,
                  builder: (context, stats, _) => Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Align(
                      alignment: Alignment.topRight,
                      child: _routeChip(stats.routeProgress),
                    ),
                  ),
                ),
                // Off a timed course: above the workout band, where a tall band at
                // large text cannot push it out of sight.
                warnings: RunRouteWarnings(offCourseMessage: offCourse),
                notice: ValueListenableBuilder<String?>(
                  valueListenable: _runNotice,
                  builder: (context, notice, _) => notice == null
                      ? const SizedBox.shrink()
                      : RunNoticePill(message: notice),
                ),
                banners: RunTopBanners(
                  permissionLost: _permissionLost,
                  gpsLost: _gpsLost,
                  weakGps: _weakGps,
                  approximateLocation: _preciseLocationOff,
                  onTurnOnPreciseLocation: _openPreciseLocationSettings,
                  safetyNudgeVisible: _safetyNudgeVisible,
                  onSafetyNudgeShare: _onSafetyNudgeShare,
                  onSafetyNudgeDismiss: _dismissSafetyNudge,
                ),
              ),
      // Bottom-anchored utility stack above the stats overlay: the
      // race-strategy phase chip, the next-cutoff card (L4), and the
      // treadmill live-mode toggle compose in one Column so their real
      // heights stack — fixed per-widget offsets overlapped the moment a
      // card grew (a11y text scaling, long labels).
      cards: !hasUtilityColumn
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_raceUndoOpen) _raceUndoCard(context, l10n),
                ..._cardChips(l10n),
                if (_cutoffLegs.isNotEmpty) _cutoffCard(short: false),
                if (_treadmillPaired) _buildTreadmillToggle(context, l10n),
              ],
            ),
      leadCard: !hasUtilityColumn
          ? null
          : _raceUndoOpen
              ? _raceUndoCardShort(context, l10n)
              : _cutoffLegs.isNotEmpty
                  ? _cutoffCard(short: true)
                  : _treadmillPaired
                      ? _buildTreadmillToggle(context, l10n)
                      : null,
      otherCards: !hasUtilityColumn
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_raceUndoOpen) const SizedBox(height: 8),
                if (_raceUndoOpen && _cutoffLegs.isNotEmpty)
                  _cutoffCard(short: true),
                if (_treadmillPaired &&
                    (_raceUndoOpen || _cutoffLegs.isNotEmpty))
                  _buildTreadmillToggle(context, l10n),
                ..._cardChips(l10n),
              ],
            ),
      overlay: isCountdown
          // Countdown chrome — scrim + digit + cancel hint, layered on top
          // of the same map. Tap-anywhere cancels and resets to idle.
          ? GestureDetector(
              onTap: _discard,
              behavior: HitTestBehavior.opaque,
              child: LayoutBuilder(
                builder: (context, map) => Container(
                  // Soft scrim — strong enough that the digit's strokes
                  // don't fight tile contrast, light enough that the map
                  // stays readable around the edges.
                  color: Colors.black.withValues(alpha: 0.45),
                  // Above the map credit, which wraps and grows with the
                  // text size.
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.paddingOf(context).bottom +
                        DockedFabInset.of(context) +
                        LiveRunMap.controlStackBase(context, map.maxWidth,
                            creditMaxTextScale: _creditMaxTextScale(context)),
                  ),
                  // One column, so the digit never runs under the route card
                  // or the hint.
                  child: Column(
                    children: [
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, room) => Column(
                            children: [
                              if (_selectedRoute case final route?)
                                _countdownRoute(
                                    context, route, room.maxHeight),
                              Expanded(
                                child: Center(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    // audit/accessibility (May 2026) High — WCAG
                                    // 2.3.3. AnimatedSwitcher always animates (no
                                    // null-duration accepted), so the reduced pose is
                                    // Duration.zero — it still fires the right build
                                    // callbacks but skips the transition.
                                    child: AnimatedSwitcher(
                                      duration: motionDuration(context, AppMotion.brief),
                                      transitionBuilder: (child, anim) =>
                                          ScaleTransition(
                                        scale: Tween<double>(begin: 1.4, end: 1.0)
                                            .animate(
                                          CurvedAnimation(
                                              parent: anim,
                                              curve: AppMotion.curveEmphasised),
                                        ),
                                        child:
                                            FadeTransition(opacity: anim, child: child),
                                      ),
                                      child: Text(
                                        '$_countdownValue',
                                        key: ValueKey(_countdownValue),
                                        style: TextStyle(
                                          fontSize: 200,
                                          fontWeight: FontWeight.w900,
                                          color: Colors.white,
                                          shadows: [
                                            Shadow(
                                              color:
                                                  Colors.black.withValues(alpha: 0.8),
                                              offset: const Offset(0, 2),
                                              blurRadius: 16,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      // "Tap to cancel" hint — visible for every countdown
                      // tick (the outer `if (isCountdown)` already gates
                      // the whole overlay). Persona-hunt Round 2 finding
                      // Casual #5: pre-fix the hint only rendered while
                      // `_countdownValue == 3` and disappeared at the
                      // 2-second mark, leaving a fat-finger-Start casual
                      // user no idea they could still abort.
                      //
                      // On its own backing, so its contrast does not depend
                      // on the tile under the scrim: white at 0.7 over the
                      // scrim over a white basemap was about 2.5:1.
                      StatusPill(
                        key: const Key('runCountdownCancelHint'),
                        label: l10n.runTapToCancel,
                        foreground: Colors.white,
                        fill: kCountdownHintBacking,
                      ),
                    ],
                  ),
                ),
              ),
            )
          // A followed park course's "Timing started" / "Finished!" (#1446).
          : IgnorePointer(
              child: ValueListenableBuilder<String?>(
                valueListenable: _courseCue,
                builder: (context, message, _) => message == null
                    ? const SizedBox.shrink()
                    : Align(
                        alignment: const Alignment(0, -0.45),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: CourseTimingCue(message: message),
                        ),
                      ),
              ),
            ),
      // Top banner is rendered via the Overlay-based `showTopBanner`
      // helper (lib/widgets/top_banner.dart) — no inline pill needed
      // over the recording map.
      panel: isCountdown
          ? null
          : CollapsiblePanel(
              // The collapsed bar only shows elapsed time; listen to the
              // notifier so the clock ticks without rebuilding the
              // enclosing Stack.
              collapsedChild: ValueListenableBuilder<_LiveStats>(
                valueListenable: _statsNotifier,
                builder: (context, _, _) => _CollapsedStatsBar(
                  time: _formattedTime,
                  paused: _manualPaused,
                  onResume: _toggleManualPause,
                  onHoldComplete: dockedStop ? null : _requestStop,
                ),
              ),
              // Expanded panel reads every stat — wrap once so the whole
              // body rebuilds on each snapshot, but the map, chips, and
              // banners above do not.
              expandedChild: ValueListenableBuilder<_LiveStats>(
                valueListenable: _statsNotifier,
                builder: (context, _, _) => LiveStatsOverlay(
                  time: _formattedTime,
                  distanceValue: _formattedDistanceValue,
                  distanceUnit: UnitFormat.distanceLabel(_unit),
                  primaryValue: _activityType.usesSpeed
                      ? UnitFormat.speed(_pace, _unit)
                      : _formattedPaceValue,
                  primaryUnit: _activityType.usesSpeed
                      ? UnitFormat.speedLabel(_unit)
                      : UnitFormat.paceLabel(_unit),
                  primaryLabel: _activityType.usesSpeed
                      ? l10n.runStatSpeed
                      : l10n.runStatPace,
                  secondaryValue: _activityType.usesSpeed
                      ? _formattedAvgSpeedValue(_moving.movingTime)
                      : _formattedAvgPaceValue(_moving.movingTime),
                  secondaryLabel: _activityType.usesSpeed
                      ? l10n.runStatAvgSpeed
                      : l10n.runStatAvgPace,
                  calories: _formattedCalories,
                  elevation: _formattedElevation,
                  elevationUnit: UnitFormat.elevationLabel(_unit),
                  steps: '$_steps',
                  cadence: '$_cadence',
                  bpm: _currentBpm,
                  lapCount: _lapCount,
                  paused: _manualPaused,
                  stopped: _standingStill,
                  workoutActive: _workoutRunner != null &&
                      _workoutBand.value.step != null,
                  onHoldComplete: dockedStop ? null : _requestStop,
                  onDiscard: _confirmDiscardMidRun,
                  onPauseToggle: _toggleManualPause,
                  onLap: _markLap,
                  paceCuesActive: !_activityType.usesSpeed &&
                      widget.preferences.audioCues &&
                      widget.preferences.targetPaceSecPerKm > 0,
                  paceCuesMuted: _paceCuesMuted,
                  onTogglePaceMute: () =>
                      setState(() => _paceCuesMuted = !_paceCuesMuted),
                ),
              ),
            ),
    );
  }

  /// Ceiling on the map credit's text scale where the page has no room for it:
  /// at 2.0x it alone takes half of a phone on its side, and upright as much
  /// as the card standing on it or the warning over it.
  double _creditMaxTextScale(BuildContext context) {
    final live = _state != _ScreenState.countdown;
    final held = live &&
        (_raceUndoOpen || _offRouteWarned || _offCourseCue.value != null);
    if (held && RunTopOverlay.isLowPhone(context)) return 1;
    return isShortScreen(context) ||
            held ||
            (live && (_cutoffLegs.isNotEmpty || _treadmillPaired))
        ? 1.3
        : double.infinity;
  }

  /// The route named over the countdown, in the room the digit can spare: the
  /// whole card, one line of it, or nothing.
  Widget _countdownRoute(BuildContext context, cm.Route route, double room) {
    void drop() => _setFollowedRoute(null);
    final top = MediaQuery.paddingOf(context).top;
    return ConstrainedBox(
      constraints:
          BoxConstraints(maxHeight: math.max(0, room - _countdownDigitRoom)),
      child: FirstThatFits(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, top + 24, 16, 0),
            child: Center(
              heightFactor: 1,
              child: CountdownRouteCard(name: route.name, onDrop: drop),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(16, top + 8, 16, 0),
            child: Center(
              heightFactor: 1,
              child: CountdownRouteCard(
                  name: route.name, onDrop: drop, short: true),
            ),
          ),
          const SizedBox.shrink(),
        ],
      ),
    );
  }

  /// What the countdown's digit keeps before the route card takes any.
  static const double _countdownDigitRoom = 120;

  /// A line finish, held open: "Not finished? Resume" (#1307).
  Widget _raceUndoCard(BuildContext context, AppLocalizations l10n) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ListCard(
        key: const ValueKey('race-undo'),
        dense: true,
        // A Wrap, not a Row: at large text on a narrow phone the button is
        // wider than the card, and a Row then squeezes the sentence to
        // nothing and overflows.
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            Text(
              _raceFinishSaid(l10n, _raceUndoGunS),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            _raceUndoButton(l10n),
          ],
        ),
      ),
    );
  }

  /// The same card for a page with no room for it: its text grows no further
  /// than the cut-off card's short form.
  Widget _raceUndoCardShort(BuildContext context, AppLocalizations l10n) {
    final theme = Theme.of(context);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: CutoffCard.shortMaxTextScale,
      child: ListCard.flush(
        key: const ValueKey('race-undo-short'),
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _raceFinishSaid(l10n, _raceUndoGunS),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              _raceUndoButton(l10n),
            ],
          ),
        ),
      ),
    );
  }

  Widget _raceUndoButton(AppLocalizations l10n) => FilledButton(
        key: const ValueKey('race-undo-resume'),
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        ),
        onPressed: () => unawaited(_onRaceUndo()),
        child: Text(l10n.runRaceUndoResume, textAlign: TextAlign.center),
      );

  List<Widget> _cardChips(AppLocalizations l10n) => [
        // How far the start line is, until the start commits.
        if (widget.raceController != null)
          ValueListenableBuilder<double?>(
            valueListenable: widget.raceController!.distanceToStartM,
            builder: (context, toStart, _) {
              if (toStart == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Center(
                  child: MapOverlayChip(
                    key: const ValueKey('race-to-start'),
                    label: l10n.runRaceToStartLine(
                        UnitFormat.distance(toStart, _unit)),
                  ),
                ),
              );
            },
          ),
        // Current phase + intent (+ the phase's target pace when a
        // goal time was set).
        if (_phasePlan.isNotEmpty)
          ValueListenableBuilder<_LiveStats>(
            valueListenable: _statsNotifier,
            builder: (context, _, _) {
              final idx = phaseAt(_phasePlan, _displayDistanceMetres);
              if (idx < 0) return const SizedBox.shrink();
              final phase = _phasePlan[idx];
              final target = phaseTargetPaceSecPerKm(
                  phase, _strategyGoalPaceSecPerKm);
              final prefUnit = widget.preferences.unit;
              final intent = switch (phase.intent) {
                RacePhaseIntent.holdBack => l10n.phaseIntentHoldBack,
                RacePhaseIntent.settle => l10n.phaseIntentSettle,
                RacePhaseIntent.race => l10n.phaseIntentRace,
                RacePhaseIntent.even => l10n.phaseIntentEven,
              };
              var text =
                  l10n.runPhaseChip(idx + 1, _phasePlan.length, intent);
              if (target != null) {
                text =
                    '$text · ${UnitFormat.pace(target, prefUnit)} ${UnitFormat.paceLabel(prefUnit)}';
              }
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Center(child: MapOverlayChip(label: text)),
              );
            },
          ),
      ];

  /// Only when the followed route carries cutoff markers and there's a next
  /// cutoff ahead; the ETA refreshes at GPS rate.
  Widget _cutoffCard({required bool short}) =>
      ValueListenableBuilder<_LiveStats>(
        valueListenable: _statsNotifier,
        builder: (context, stats, _) {
          final stale = _gpsLost || _weakGpsLatest;
          final eta = _cutoffEta(stats, stale);
          if (eta == null) return const SizedBox.shrink();
          return Padding(
            padding: EdgeInsets.only(bottom: _treadmillPaired ? 8 : 0),
            child: CutoffCard(eta: eta, stale: stale, short: short),
          );
        },
      );

  /// The treadmill live-mode toggle card shown over the recording view.
  ///
  /// The subtitle is switched on the belt's own status rather than only on
  /// whether a speed is known, so a non-feeding belt stays disclosed after the
  /// drop banner has expired — an engaged toggle with a blank subtitle reads
  /// identically to "connected, first sample pending", which is the one thing
  /// it must never claim while the headline distance is really coming from
  /// GPS. Making [BleTreadmillStatus.connected] the only arm that can format a
  /// speed also means no belt-derived figure can survive a drop even if the
  /// status listener's null-out were missed.
  Widget _buildTreadmillToggle(BuildContext context, AppLocalizations l10n) {
    final theme = Theme.of(context);
    String? subtitle;
    if (_treadmillMode) {
      switch (_treadmillStatus) {
        case BleTreadmillStatus.reconnecting:
          subtitle = l10n.runTreadmillLostReconnecting;
        case BleTreadmillStatus.connecting:
          subtitle = l10n.runTreadmillConnecting;
        case BleTreadmillStatus.disconnected:
        case BleTreadmillStatus.connectFailed:
          subtitle = l10n.runTreadmillNoBeltData;
        case BleTreadmillStatus.connected:
          final kmh = _treadmillSpeedKmh;
          if (kmh != null) {
            subtitle = l10n
                .runTreadmillModeSpeed(UnitFormat.speedFromKmh(kmh, _unit));
          }
      }
    }
    return ListCard.flush(
      color: theme.colorScheme.surface.withValues(alpha: 0.94),
      margin: EdgeInsets.zero,
      child: SwitchListTile(
        dense: true,
        secondary: const Icon(Icons.directions_run),
        title: Text(l10n.runTreadmillModeLabel),
        subtitle: subtitle == null ? null : Text(subtitle),
        value: _treadmillMode,
        onChanged: (on) => _toggleTreadmillMode(on),
      ),
    );
  }

  Future<void> _pushFinishedRun(ApiClient api, cm.Run run) async {
    await api
        .saveRun(
          run,
          isPublic: widget.preferences.newRunsArePublic ? true : null,
          followersOnly: widget.preferences.newRunsAreFollowersOnly,
        )
        .timeout(kBackendLoadTimeout);
    await widget.runStore.markSynced(run.id);
  }

  /// Add to board on a summary whose upload failed: one more upload of the
  /// run the summary shows. Throws when it fails again.
  Future<void> _retrySummarySync() async {
    final api = _recordingApi;
    final run = _finishedRun;
    if (api == null ||
        api.userId == null ||
        run == null ||
        !widget.runStore.runs.any((r) => r.id == run.id)) {
      throw StateError('no saved run to upload');
    }
    await _pushFinishedRun(api, run);
    if (!mounted || _finishedRun?.id != run.id) return;
    setState(() {
      _synced = true;
      _syncError = null;
    });
  }

  Widget _buildFinished(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // The line, exactly what the live map drew; off-track fixes are stored
    // for the server's distance replay only.
    final track = cm.trackLine(_finishedRun?.track ?? <cm.Waypoint>[]);
    // Over every stored fix, as the live tile, run detail and web fold it.
    final movingTime = movingTimeOf(_finishedRun?.track ?? <cm.Waypoint>[]);
    final finished = _finishedRun;
    // Grisnir only on a clean finish: never beside a failed sync or a DNF.
    final milestone = finished != null &&
            _syncError == null &&
            finished.metadata?[cm.MetadataKeys.isDnf] != true &&
            mascotShown()
        ? localMilestone(finished, widget.runStore.runs)
        : null;

    return Column(
      children: [
        Expanded(
          flex: 3,
          child: LiveRunMap(track: track, followRunner: false),
        ),
        Expanded(
          flex: 4,
          child: FinishedSummary(
            distanceValue: _formattedDistanceValue,
            distanceUnit: UnitFormat.distanceLabel(_unit),
            timeValue: _formattedTime,
            movingValue: _formatDuration(movingTime),
            primaryLabel: _activityType.usesSpeed
                ? l10n.runStatAvgSpeed
                : l10n.runStatPace,
            primaryValue: _activityType.usesSpeed
                ? _formattedAvgSpeedValue(movingTime)
                : _formattedAvgPaceValue(movingTime),
            primaryUnit: _activityType.usesSpeed
                ? UnitFormat.speedLabel(_unit)
                : UnitFormat.paceLabel(_unit),
            synced: _synced,
            syncError: _syncError,
            onDone: _doneFromSummary,
            milestone: milestone,
            courseNote: _courseStoppedShort
                ? l10n.runCourseStoppedShort
                : _courseSettledSeconds != null
                    ? l10n.runCourseFinished(
                        formatEffortTime(_courseSettledSeconds!))
                    : null,
            courseClaims: finished == null || _coveredCourses.isEmpty
                ? null
                : FinishedCourseClaims(
                    key: ValueKey('course-claims-${finished.id}'),
                    api: _recordingApi,
                    runId: finished.id,
                    covered: _coveredCourses,
                    synced: _synced,
                    syncFailed: _syncError != null,
                    retrySync: _retrySummarySync,
                  ),
            onGiveHealthConsent: _heartRateNotSaved
                ? () => openHealthConsent(context,
                    api: widget.apiClient,
                    settingsSync: widget.settingsSync,
                    preferences: widget.preferences)
                : null,
          ),
        ),
      ],
    );
  }
}

/// The stats pane of the finished-run summary — everything below the map.
/// A fixed-height centered Column clipped the sync status + Done button at
/// large OS text scaling (~2x on a compact-height phone), so the pane uses
/// the same scroll fallback as `_buildIdle`: content that fits stays
/// vertically centered, content that doesn't scrolls.
class FinishedSummary extends StatelessWidget {
  const FinishedSummary({
    super.key,
    required this.distanceValue,
    required this.distanceUnit,
    required this.timeValue,
    required this.movingValue,
    required this.primaryLabel,
    required this.primaryValue,
    required this.primaryUnit,
    required this.synced,
    required this.syncError,
    required this.onDone,
    this.milestone,
    this.onGiveHealthConsent,
    this.courseNote,
    this.courseClaims,
  });

  /// The "You also ran <course>" lines of a plain run that covered a park
  /// course (#1661). Null shows nothing.
  final Widget? courseClaims;

  /// One line when the runner stopped a park course short (#1446): no
  /// course time, the run kept. Null shows nothing.
  final String? courseNote;

  /// Grisnir's milestone for this run, or null; the caller passes null on a
  /// failed sync, a DNF and when the runner hides him.
  final MilestoneKind? milestone;

  /// Non-null when the run's heart rate was not saved for want of
  /// health-data consent: the summary says so and this opens the consent
  /// screen (decisions § 2514).
  final VoidCallback? onGiveHealthConsent;

  final String distanceValue;
  final String distanceUnit;
  final String timeValue;
  final String movingValue;
  final String primaryLabel;
  final String primaryValue;
  final String primaryUnit;
  final bool synced;
  final String? syncError;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final l10n = AppLocalizations.of(context);
    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              24, 24, 24, 24 + DockedFabInset.of(context)),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: clampDouble(
                  constraints.maxHeight - 48 - DockedFabInset.of(context),
                  0,
                  double.maxFinite),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(l10n.runComplete, style: theme.textTheme.headlineSmall),
                if (courseNote != null) ...[
                  const SizedBox(height: 12),
                  CourseStoppedShortNote(message: courseNote!),
                ],
                ?courseClaims,
                // A sync that fails after the summary opened takes him away.
                if (milestone != null && syncError == null) ...[
                  const SizedBox(height: 12),
                  GrisnirMilestone(kind: milestone!),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: StatTile.medium(
                        label: l10n.runStatDistance,
                        value: distanceValue,
                        unit: distanceUnit,
                      ),
                    ),
                    Expanded(
                      child: StatTile.medium(
                        label: primaryLabel,
                        value: primaryValue,
                        unit: primaryUnit,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: StatTile.medium(
                          label: l10n.runStatTime, value: timeValue),
                    ),
                    Expanded(
                      child: StatTile.medium(
                          label: l10n.runStatMoving, value: movingValue),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (synced) ...[
                  Icon(Icons.cloud_done, color: semantic.success, size: 24),
                  const SizedBox(height: 4),
                  Text(l10n.runSynced),
                ] else if (syncError != null) ...[
                  Icon(Icons.cloud_off, size: 24, color: semantic.warning),
                  const SizedBox(height: 4),
                  Text(syncError!,
                      style: TextStyle(color: semantic.warning)),
                ] else ...[
                  const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(height: 4),
                  Text(l10n.runSyncing),
                ],
                if (onGiveHealthConsent != null) ...[
                  const SizedBox(height: 12),
                  HeartRateNotKeptNote(
                    message: l10n.runHeartRateNotSaved,
                    onGiveConsent: onGiveHealthConsent!,
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton(onPressed: onDone, child: Text(l10n.runDone)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StoppedChip extends StatelessWidget {
  final String label;

  /// Off for Paused, whose announcement the pause itself already makes.
  final bool announce;

  const _StoppedChip({super.key, required this.label, this.announce = true});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: announce,
      container: true,
      label: label,
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: scheme.secondaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: scheme.onSecondaryContainer,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ),
      ),
    );
  }
}

/// A metric the live stats panel can show.
enum LiveStatField {
  distance,
  pace,
  avgPace,
  heartRate,
  elevation,
  cadence,
  calories,
  steps,
}

/// Most tiles the glance page holds: three [StatTile.large] cells still share
/// a 360 dp phone's 320 dp row without scaling (`kStatLargeCellMinWidth`).
const int kLiveStatsGlanceMax = 3;

/// Most tiles any later page holds in its one row.
const int kLiveStatsPerPage = 4;

/// The live panel's tiles as pages, glance page first.
///
/// Every page is ONE row, so the panel is the same height on every page and
/// with every sensor combination: what does not fit the glance row moves to a
/// later page instead of growing another row under it (#1300 §1, decisions
/// § 2374). The glance row is Distance, the live Pace (or Speed) and one third
/// slot: Heart rate when a strap is reporting, otherwise Avg pace. While a
/// workout step is showing, Avg pace leaves the glance row: the workout card
/// already carries the step's progress and its pace against the target, and a
/// whole-run average across warm-up and reps is the figure an interval
/// session makes misleading. Nothing is dropped, only moved, except Calories
/// for a runner who hides them.
List<List<LiveStatField>> liveStatPages({
  required bool workoutActive,
  required bool hasHeartRate,
  required bool showCalories,
}) {
  final glance = <LiveStatField>[
    LiveStatField.distance,
    LiveStatField.pace,
    if (hasHeartRate)
      LiveStatField.heartRate
    else if (!workoutActive)
      LiveStatField.avgPace,
  ];
  assert(glance.length <= kLiveStatsGlanceMax);
  final rest = <LiveStatField>[
    if (!glance.contains(LiveStatField.avgPace)) LiveStatField.avgPace,
    LiveStatField.elevation,
    LiveStatField.cadence,
    if (showCalories) LiveStatField.calories,
    LiveStatField.steps,
  ];
  // Spread the rest evenly over as few pages as hold it, so five tiles read
  // three and two rather than four and an orphan.
  final pageCount = (rest.length / kLiveStatsPerPage).ceil();
  final perPage = (rest.length / pageCount).ceil();
  return [
    glance,
    for (var i = 0; i < rest.length; i += perPage)
      rest.sublist(i, math.min(i + perPage, rest.length)),
  ];
}

/// The frosted stats panel over the map while recording: the clock, one row
/// of stat tiles paged by tap or swipe ([liveStatPages]), and the controls.
///
/// Public so its density can be widget-tested on a small phone at large text
/// scales without pumping the whole run screen.
class LiveStatsOverlay extends StatefulWidget {
  final String time;
  final String distanceValue;
  final String distanceUnit;
  final String primaryValue;
  final String primaryUnit;
  final String primaryLabel;
  final String secondaryValue;
  final String secondaryLabel;

  /// Null when the runner hides calories, which leaves the tile out.
  final String? calories;
  final String elevation;
  final String elevationUnit;
  final String steps;
  final String cadence;
  final int? bpm;
  final int lapCount;
  final bool paused;

  /// Moving slower than [kMovingMinSpeedMps] for [kStoppedAfter] while
  /// recording. Shows a chip beside the clock; changes nothing else.
  final bool stopped;

  /// A structured-workout step is on the workout card; see [liveStatPages].
  final bool workoutActive;

  /// Null when the shell's docked centre button is the Stop ([RunStopDock]),
  /// which leaves the row Discard · Pause · Lap.
  final VoidCallback? onHoldComplete;
  final VoidCallback onDiscard;
  final VoidCallback onPauseToggle;
  final VoidCallback onLap;
  /// Pace-cue mute toggle — only shown when pace cues can actually fire
  /// (a pace target is set and audio cues are on). Lets a runner on a
  /// social group run silence the pace nagging for this session only,
  /// without touching their saved audio-cue preference (round-5 social-group).
  final bool paceCuesActive;
  final bool paceCuesMuted;
  final VoidCallback? onTogglePaceMute;

  const LiveStatsOverlay({
    super.key,
    required this.time,
    required this.distanceValue,
    required this.distanceUnit,
    required this.primaryValue,
    required this.primaryUnit,
    required this.primaryLabel,
    required this.secondaryValue,
    required this.secondaryLabel,
    required this.calories,
    required this.elevation,
    required this.elevationUnit,
    required this.steps,
    required this.cadence,
    required this.bpm,
    required this.lapCount,
    required this.paused,
    this.stopped = false,
    this.workoutActive = false,
    required this.onHoldComplete,
    required this.onDiscard,
    required this.onPauseToggle,
    required this.onLap,
    this.paceCuesActive = false,
    this.paceCuesMuted = false,
    this.onTogglePaceMute,
  });

  /// Ceiling on the clock's text scale. The clock is 45 sp display type,
  /// already the largest thing on the panel at 1.0x; at the OS's 2.0x it alone
  /// would take over 100 dp of a 640 dp phone. Android 14's non-linear font
  /// scaling grows type this size by about 1.3x at a 200% setting, so this
  /// matches what the platform does to large text; tile labels and the rest
  /// of the panel keep the full OS scale.
  static const double clockMaxTextScale = 1.3;

  @override
  State<LiveStatsOverlay> createState() => _LiveStatsOverlayState();
}

class _LiveStatsOverlayState extends State<LiveStatsOverlay> {
  int _page = 0;

  static const double _gap = 12;
  static const double _tightGap = 8;
  static const double _edge = 4;
  static const double _swipeVelocity = 200;

  void _turn(int by, int pageCount) =>
      setState(() => _page = (_page + by) % pageCount);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final pages = liveStatPages(
      workoutActive: widget.workoutActive,
      hasHeartRate: widget.bpm != null,
      showCalories: widget.calories != null,
    );
    // A strap that drops out takes a page with it; never index past the end.
    final page = _page.clamp(0, pages.length - 1);
    return LayoutBuilder(builder: (context, panel) {
      final text = MediaQuery.textScalerOf(context);
      final line = theme.textTheme.titleLarge!;
      // The buttons' captions go before the clock does.
      final captions = panel.maxHeight >=
          2 * _edge +
              text.clamp(maxScaleFactor: LiveStatsOverlay.clockMaxTextScale)
                      .scale(line.fontSize!) *
                  line.height! +
              _gap +
              _RunControl.heightOf(theme, text);
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, _edge, 20, _edge),
        child: FirstThatFits(
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _clock(context, theme, l10n),
                const SizedBox(height: _gap),
                _pager(theme, l10n, pages, page),
                const SizedBox(height: _gap),
                _controls(context, theme, l10n, captions: true),
              ],
            ),
            // When the panel is bounded the clock and the distance share a
            // line, the rest scrolls under it and the controls stay. The line
            // is too low for a button, so the mute joins the controls.
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: LayoutBuilder(
                    builder: (context, room) => SingleChildScrollView(
                      key: const Key('liveStatsScroll'),
                      primary: false,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ConstrainedBox(
                            constraints:
                                BoxConstraints(maxHeight: room.maxHeight),
                            child: _clockLine(context, theme, l10n),
                          ),
                          const SizedBox(height: _gap),
                          _pager(theme, l10n, pages, page),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(height: captions ? _gap : _edge),
                _controls(context, theme, l10n,
                    captions: captions, mute: widget.paceCuesActive),
              ],
            ),
          ],
        ),
      );
    });
  }

  Widget _pager(ThemeData theme, AppLocalizations l10n,
      List<List<LiveStatField>> pages, int page) {
    // semantics-children: the stat values on the page stay readable under the pager
    return Semantics(
      container: true,
      button: true,
      label: l10n.runStatsPageA11yLabel(page + 1, pages.length),
      hint: l10n.runStatsNextPageA11yHint,
      onTap: () => _turn(1, pages.length),
      child: GestureDetector(
        key: const Key('liveStatsPager'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _turn(1, pages.length),
        onHorizontalDragEnd: (d) {
          final v = d.primaryVelocity ?? 0;
          if (v < -_swipeVelocity) _turn(1, pages.length);
          if (v > _swipeVelocity) _turn(-1, pages.length);
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Every page stays laid out, so the panel is as tall as its
            // tallest page on all of them and the follow-cam offset
            // does not jump when the runner pages.
            IndexedStack(
              index: page,
              children: [
                for (var i = 0; i < pages.length; i++)
                  _row(theme, l10n, pages[i], hero: i == 0),
              ],
            ),
            const SizedBox(height: _tightGap),
            ExcludeSemantics(child: _dots(theme, page, pages.length)),
          ],
        ),
      ),
    );
  }

  /// The clock and the distance on one line, for a panel too short for both.
  Widget _clockLine(
      BuildContext context, ThemeData theme, AppLocalizations l10n) {
    final style = theme.textTheme.titleLarge?.copyWith(
      fontFeatures: [const FontFeature.tabularFigures()],
      fontWeight: FontWeight.w700,
    );
    final scaler = MediaQuery.textScalerOf(context)
        .clamp(maxScaleFactor: LiveStatsOverlay.clockMaxTextScale);
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        children: [
          Text(
            widget.time,
            key: const Key('liveStatsClock'),
            textScaler: scaler,
            style: style,
          ),
          const SizedBox(width: 24),
          Text(
            '${widget.distanceValue} ${widget.distanceUnit}',
            key: const Key('liveStatsDistanceLine'),
            textScaler: scaler,
            style: style,
          ),
          if (_stoppedChip(l10n) case final chip?) ...[
            const SizedBox(width: 12),
            MediaQuery.withClampedTextScaling(
              maxScaleFactor: LiveStatsOverlay.clockMaxTextScale,
              child: chip,
            ),
          ],
        ],
      ),
    );
  }

  Widget _muteButton(AppLocalizations l10n) => IconButton(
        key: const Key('liveStatsPaceMute'),
        isSelected: widget.paceCuesMuted,
        tooltip:
            widget.paceCuesMuted ? l10n.runPaceCuesMuted : l10n.runMutePaceCues,
        onPressed: widget.onTogglePaceMute,
        icon: const Icon(Icons.volume_up),
        selectedIcon: const Icon(Icons.volume_off_rounded),
      );

  Widget? _stoppedChip(AppLocalizations l10n) => widget.paused
      ? _StoppedChip(
          key: const Key('liveStatsPaused'),
          label: l10n.runPausedChip,
          announce: false,
        )
      : widget.stopped
          ? _StoppedChip(label: l10n.runStoppedChip)
          : null;

  Widget _clock(BuildContext context, ThemeData theme, AppLocalizations l10n) {
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          // Equal flex either side keeps the clock centred whether or not
          // the mute toggle or the chip is showing; the clock's width cap
          // leaves both room. The toggle sits in the clock row rather than a
          // row of its own (#1300 §1).
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: widget.paceCuesActive
                  ? _muteButton(l10n)
                  : const SizedBox.shrink(),
            ),
          ),
          ConstrainedBox(
            // Paused, the clock stands still and the chip needs the width.
            constraints: BoxConstraints(
                maxWidth: constraints.maxWidth * (widget.paused ? 0.5 : 0.6)),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                widget.time,
                key: const Key('liveStatsClock'),
                maxLines: 1,
                textScaler: MediaQuery.textScalerOf(context)
                    .clamp(maxScaleFactor: LiveStatsOverlay.clockMaxTextScale),
                style: theme.textTheme.displayMedium?.copyWith(
                  fontFeatures: [const FontFeature.tabularFigures()],
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: switch (_stoppedChip(l10n)) {
                null => const SizedBox.shrink(),
                final chip => Padding(
                    padding: const EdgeInsetsDirectional.only(start: 8),
                    child: FittedBox(fit: BoxFit.scaleDown, child: chip),
                  ),
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(ThemeData theme, AppLocalizations l10n,
      List<LiveStatField> fields, {required bool hero}) {
    return Row(
      children: [
        for (var i = 0; i < fields.length; i++) ...[
          if (i > 0) _divider(theme),
          Expanded(child: _tile(l10n, fields[i], hero: hero)),
        ],
      ],
    );
  }

  Widget _tile(AppLocalizations l10n, LiveStatField field,
      {required bool hero}) {
    final (label, value, unit) = switch (field) {
      LiveStatField.distance =>
        (l10n.runStatDistance, widget.distanceValue, widget.distanceUnit),
      LiveStatField.pace =>
        (widget.primaryLabel, widget.primaryValue, widget.primaryUnit),
      LiveStatField.avgPace =>
        (widget.secondaryLabel, widget.secondaryValue, widget.primaryUnit),
      LiveStatField.heartRate =>
        (l10n.runStatHeartRate, '${widget.bpm ?? '-'}', l10n.runUnitBpm),
      LiveStatField.elevation =>
        (l10n.runStatElevation, widget.elevation, widget.elevationUnit),
      LiveStatField.cadence =>
        (l10n.runStatCadence, widget.cadence, l10n.runUnitSpm),
      LiveStatField.calories =>
        (l10n.runStatCalories, widget.calories ?? '', l10n.runUnitKcal),
      LiveStatField.steps => (l10n.runStatSteps, widget.steps, null),
    };
    return hero
        ? StatTile.large(label: label, value: value, unit: unit)
        : StatTile.medium(label: label, value: value, unit: unit);
  }

  Widget _dots(ThemeData theme, int page, int count) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < count; i++)
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 3),
            // The current page is a pill as well as a darker shade, so it
            // does not lean on colour alone.
            width: i == page ? 16 : 6,
            height: 6,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              color: i == page
                  ? theme.colorScheme.onSurface
                  : theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }

  Widget _controls(
      BuildContext context, ThemeData theme, AppLocalizations l10n,
      {required bool captions, bool mute = false}) {
    final semantic = AppSemanticColors.of(context);
    final paused = widget.paused;
    final lapCount = widget.lapCount;
    // One cell each, so the row cannot overflow and a button never moves when
    // another appears: Discard's cell is kept, empty, until the run is paused,
    // which holds Pause under the thumb.
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (mute)
              SizedBox(
                height: captions
                    ? _RunControl.heightOf(
                        theme, MediaQuery.textScalerOf(context))
                    : _RunControl._size,
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: 1,
                  child: SizedBox(
                    height: _RunControl._size,
                    child: Center(widthFactor: 1, child: _muteButton(l10n)),
                  ),
                ),
              ),
            // Only while paused: beside a running clock it is one sweaty thumb
            // away from the dialog that throws the run out.
            Expanded(
              child: paused
                  ? _RunControl(
                      label: l10n.runDiscardA11yLabel,
                      hint: l10n.runDiscardA11yHint,
                      caption: captions ? l10n.runDiscardCaption : null,
                      icon: Icons.delete_outline,
                      fill: theme.colorScheme.surfaceContainerHighest,
                      foreground: theme.colorScheme.onSurfaceVariant,
                      onTap: widget.onDiscard,
                    )
                  : const SizedBox.shrink(),
            ),
            Expanded(
              child: _RunControl(
                label: paused ? l10n.runResumeA11yLabel : l10n.runPauseA11yLabel,
                hint: paused ? l10n.runResumeA11yHint : l10n.runPauseA11yHint,
                caption: !captions
                    ? null
                    : paused
                        ? l10n.runResumeAction
                        : l10n.runPauseCaption,
                toggled: paused,
                icon: paused ? Icons.play_arrow : Icons.pause,
                fill: paused ? semantic.success : semantic.warning,
                foreground: paused ? semantic.onSuccess : semantic.onWarning,
                onTap: widget.onPauseToggle,
              ),
            ),
            // Hold-to-stop, 800ms. Prevents accidental one-tap stops mid-run.
            if (widget.onHoldComplete case final stop?)
              Expanded(
                child: Center(child: HoldToStopButton(onHoldComplete: stop)),
              ),
            Expanded(
              child: _RunControl(
                // The count is announced so a screen-reader user knows how
                // many laps the gesture produced.
                label: lapCount > 0
                    ? l10n.runMarkLapWithCountA11yLabel(lapCount)
                    : l10n.runMarkLapA11yLabel,
                hint: l10n.runMarkLapA11yHint,
                caption: captions ? l10n.runLapCaption : null,
                icon: Icons.timer,
                fill: theme.colorScheme.primaryContainer,
                foreground: theme.colorScheme.onPrimaryContainer,
                count: lapCount,
                onTap: widget.onLap,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _divider(ThemeData theme) {
    return Container(width: 1, height: 28, color: theme.dividerColor);
  }
}

/// One round button of the recording panel with its name under it. The caption
/// is part of the target, and shrinks rather than wrap or cut at a large text
/// size; a screen reader hears [label] and [hint] instead of it.
class _RunControl extends StatelessWidget {
  const _RunControl({
    required this.label,
    required this.hint,
    required this.caption,
    required this.icon,
    required this.fill,
    required this.foreground,
    required this.onTap,
    this.toggled,
    this.count = 0,
  });

  final String label;
  final String hint;
  final String? caption;
  final IconData icon;
  final Color fill;
  final Color foreground;
  final VoidCallback onTap;
  final bool? toggled;

  /// Drawn as a badge on the button when above zero.
  final int count;

  static const double _size = 56;

  /// How tall a control is with its caption.
  static double heightOf(ThemeData theme, TextScaler text) {
    final style = theme.textTheme.labelMedium!;
    return _size + AppSpace.xs + text.scale(style.fontSize!) * style.height!;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    return Semantics(
      excludeSemantics: true,
      onTap: onTap,
      button: true,
      enabled: true,
      toggled: toggled,
      label: label,
      hint: hint,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: _size,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    decoration:
                        BoxDecoration(shape: BoxShape.circle, color: fill),
                  ),
                  Icon(icon, size: 24, color: foreground),
                  if (count > 0)
                    Positioned(
                      right: 6,
                      top: 6,
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: semantic.danger,
                        ),
                        constraints:
                            const BoxConstraints(minWidth: 14, minHeight: 14),
                        child: Text(
                          '$count',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: semantic.onDanger,
                            fontWeight: FontWeight.w700,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (caption case final caption?) ...[
              const SizedBox(height: AppSpace.xs),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    caption,
                    maxLines: 1,
                    style: theme.textTheme.labelMedium
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StepSample {
  final DateTime time;
  final int steps;
  const _StepSample(this.time, this.steps);
}

/// Immutable per-snapshot bundle fed through `_statsNotifier`. Wrapping
/// this in a `ValueNotifier` + `ValueListenableBuilder` lets the hot-path
/// subtrees rebuild without forcing a `setState` that would rebuild the
/// entire recording screen at 1 Hz minimum. Only the subtrees that
/// actually display these values listen; banners driven by other fields
/// (`_gpsLost`, `_permissionLost`) continue to rebuild through their
/// usual `setState` path.
class _TargetMarker {
  final double positionM;
  final String kind;
  final String label;
  final int targetS;

  const _TargetMarker({
    required this.positionM,
    required this.kind,
    required this.label,
    required this.targetS,
  });
}

/// The conditional banners over the top of the live map — off-route, the
/// permission / GPS status chain, and the solo-safety nudge — composed in
/// one Column so any combination stacks vertically instead of overlapping
/// (issue #666 V10; the bottom-anchored utility stack got the same
/// treatment first). Public so the composition is widget-testable without
/// pumping the whole run screen.
/// Every top-anchored recording overlay, composed into ONE `Positioned`
/// column so their real heights stack.
///
/// Fixed per-widget offsets overlapped the moment two showed at once: the
/// off-route and GPS-lost banners were both pinned to `top: 60` and the
/// centred cards crossed the `top: 56` badges (issue #666 V10), and the
/// workout band — anchored separately at the status-bar inset — sat on top of
/// the badge row whenever a run was started from a planned workout. Adding a
/// new top overlay means adding a slot here, not another `Positioned`.
///
/// [Positioned] is returned rather than wrapped around this widget so the
/// single anchor lives with the composition; it still applies to the host
/// [Stack] because parent-data widgets walk up to the nearest render object.
class RunTopOverlay extends StatelessWidget {
  const RunTopOverlay({
    super.key,
    this.warnings,
    this.workoutBand,
    this.nextTurn,
    this.liveShare,
    required this.badges,
    this.notice,
    required this.banners,
    required this.bottomClearance,
    this.stackClearance = 0,
    this.pinnedHeight = 0,
    this.warned = false,
    this.cardsHeight = 0,
    this.endInset = 0,
    this.onBottom,
  });

  /// What a panel at the end edge of the screen covers: the band keeps to the
  /// map beside it, and starts under the status bar, because a phone on its
  /// side has no height to leave above it.
  final double endInset;

  /// Off a timed course. First in the column.
  final RunRouteWarnings? warnings;

  /// The structured-workout band, or null when no workout is armed. Under the
  /// badge row: at 2x text on a 320 dp phone the band alone is taller than the
  /// room above the stats, and over the row it pushed "to go" and the next
  /// turn out of sight.
  final WorkoutExecutionBand? workoutBand;

  /// The next turn, at the start of the badge row: top left of the map, with
  /// the "to go" chip at the top right. Off the route it is the way back, and
  /// the only warning on the map, so it stays put while the rest of the column
  /// scrolls. Null draws nothing there.
  final Widget? nextTurn;

  /// A short passing line under the badges ([RunNoticePill]: a split, "Route
  /// complete"), in the column so it moves what is below it down and covers
  /// nothing.
  final Widget? notice;

  /// The live-share indicator, at the start of the badge row. Over cards it is
  /// the last thing to go.
  final Widget? liveShare;

  /// The "to go" chip, at the end of the badge row.
  final Widget badges;

  /// The conditional banner stack ([RunTopBanners]).
  final Widget banners;

  /// How far above the bottom of the screen the band must stop: the stats
  /// overlay's height and its gap. At 2x in de / es / fr the safety nudge
  /// alone is taller than the screen above the stats, and a band hung from
  /// the top with no limit drew its Share button off the bottom; bounded,
  /// the band scrolls, so every line and both actions stay reachable.
  final double bottomClearance;

  /// The height above [bottomClearance] the map's control stack asks for:
  /// one row of it ([LiveRunMap.controlStackRow]) plus its lift over the
  /// bottom cards. The band scrolls, the stack cannot, so the band gives the
  /// room up: the row first, then the lift for as long as the band keeps one
  /// tap target of its own height.
  final double stackClearance;

  /// The height [nextTurn] needs to be read whole. The column is never cut
  /// shorter than it, over either clearance: off the route it is the runner's
  /// only warning on the map.
  final double pinnedHeight;

  /// [nextTurn] is the way back, or [warnings] has a sentence. The warning and
  /// the live share then stay put while the rest scrolls under them; the
  /// sentence's text steps down where it does not fit over the live share.
  final bool warned;

  /// How tall the cards over the map's foot are, where they outrank the next
  /// turn. The band ends above them, and each part of it is drawn whole there
  /// or not at all. 0 off the route, where the cards make way for it.
  final double cardsHeight;

  /// Called after layout with the band's bottom edge, measured from the top
  /// of the screen, or 0 when the band draws nothing.
  final ValueChanged<double>? onBottom;

  static const _badgeGap = 4.0;
  static const _badgeInset = 4.0;

  /// The width the next turn and the "to go" chip need on one row, at 1x.
  static const _turnBesideBadges = 280.0;

  /// Clearance from the top of the screen. The column carries the whole top
  /// band now, so it takes the larger of this and the device's status-bar
  /// inset — the band used to anchor on the inset itself and must not end up
  /// under a tall cutout.
  static const topInset = 56.0;

  /// An upright phone with no height to leave over the band.
  static bool isLowPhone(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.width < size.height && size.height <= 640;
  }

  /// Where the band starts, given [endInset].
  static double topOf(BuildContext context, double endInset) {
    final statusBar = MediaQuery.paddingOf(context).top;
    return endInset > 0 || isLowPhone(context)
        ? statusBar + 8
        : math.max(topInset, statusBar);
  }

  /// Side by side only where both can be read: at large text on a phone the
  /// next turn has its own row.
  static bool _turnBeside(BuildContext context, double mapWidth) =>
      MediaQuery.textScalerOf(context).scale(16) / 16 * _turnBesideBadges <=
      mapWidth - 24;

  /// Whether the next turn and the live share fit one row without the chip.
  static bool _shareBeside(BuildContext context, double mapWidth) =>
      NextTurnPill.widthOf(context) + LiveShareIndicator.sizeOf(context).width <=
      mapWidth - 24 - _badgeInset * 2;

  /// Where the next turn ends from the top of the screen and, [shared], the
  /// live share under it.
  static double turnBottomOf(
          BuildContext context, double mapWidth, double endInset,
          {required bool shared}) =>
      topOf(context, endInset) +
      NextTurnPill.heightOf(context) +
      (shared &&
              !_turnBeside(context, mapWidth) &&
              !_shareBeside(context, mapWidth)
          ? LiveShareIndicator.sizeOf(context).height + _badgeGap
          : 0);

  /// Where the live share ends from the top of the screen, the next turn gone.
  static double shareBottomOf(BuildContext context, double endInset) =>
      topOf(context, endInset) +
      LiveShareIndicator.sizeOf(context).height +
      _badgeGap;

  /// Where a warning and, [shared], the live share end from the top of the
  /// screen: the [offCourse] sentence, or without one the way back.
  static double warningBottomOf(
      BuildContext context, double mapWidth, double endInset,
      {required String? offCourse, required bool shared}) {
    final share =
        shared ? LiveShareIndicator.sizeOf(context).height + _badgeGap : 0;
    return topOf(context, endInset) +
        (offCourse == null
            ? NextTurnPill.heightOf(context) +
                (_turnBeside(context, mapWidth) ? 0 : share)
            : RunRouteWarnings.heightOf(context, offCourse, mapWidth - 24) +
                share);
  }

  /// The cards' height arrives rounded to the pixel their slot reports.
  static const _heightSlack = 1.5;

  @override
  Widget build(BuildContext context) {
    // A top band, bounded below: it takes only its content's height, and
    // the space under it stays the map's, for taps as well as paint.
    final top = topOf(context, endInset);
    return Positioned.fill(
      right: endInset,
      child: LayoutBuilder(
        builder: (context, screen) {
          final room =
              math.max(0.0, screen.maxHeight - top - bottomClearance);
          if (warned) return _warning(context, top, room, screen.maxWidth);
          final beside = _turnBeside(context, screen.maxWidth);
          final overCards = cardsHeight > 0;
          final free =
              overCards ? math.max(0.0, room - cardsHeight) : double.infinity;
          bool fits(double height) => height <= free + _heightSlack;
          final shareHeight = LiveShareIndicator.sizeOf(context).height;
          final shareBeside =
              overCards && !beside && _shareBeside(context, screen.maxWidth);
          final shareUnder = this.liveShare != null && !beside && !shareBeside;
          final nextTurn =
              fits(pinnedHeight + (shareUnder ? shareHeight : 0))
                  ? this.nextTurn
                  : null;
          final turnHeight = nextTurn == null ? 0.0 : pinnedHeight;
          // What stands over the badge row, in it or not.
          final above = beside ? 0.0 : turnHeight;
          final inTurnRow = nextTurn != null && (beside || shareBeside);
          final liveShare =
              inTurnRow || fits(above + shareHeight) ? this.liveShare : null;
          final double height;
          if (overCards) {
            final chipRow =
                above + math.max(kMinInteractiveDimension, shareHeight);
            final least = [
              turnHeight,
              if (liveShare != null && !inTurnRow) above + shareHeight,
              if (fits(chipRow)) chipRow,
            ].reduce(math.max);
            // With no row of the map's controls to leave room for, the band
            // takes what there is.
            final overControls = free - LiveRunMap.controlStackRow - 8;
            height = math.max(least, overControls >= least ? overControls : free);
          } else {
            height = _heightOver(room, pinnedHeight);
          }
          Widget row(List<Widget> children) => Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: children,
              );
          final rowShare =
              liveShare == null || (inTurnRow && shareBeside)
                  ? null
                  : Padding(
                      padding: const EdgeInsets.only(left: _badgeInset),
                      child: liveShare,
                    );
          final badgeRow = row([?rowShare, Expanded(child: this.badges)]);
          final badges = overCards
              ? ConstrainedBox(
                  constraints:
                      BoxConstraints(maxHeight: math.max(0, height - above)),
                  child: FirstThatFits(children: [
                    badgeRow,
                    if (rowShare == null)
                      const SizedBox.shrink()
                    else
                      row([rowShare]),
                  ]),
                )
              : badgeRow;
          return _column(
            top: top,
            height: height,
            // Gone for want of room, the turn still holds its place: the
            // map's controls do not move into it and out again.
            leastBottom:
                nextTurn == null && pinnedHeight > 0 ? top + pinnedHeight : 0,
            // The next turn is pinned, so the rest scrolls under it.
            pinned: nextTurn == null
                ? null
                : beside
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          nextTurn,
                          Expanded(child: badges),
                        ],
                      )
                    : shareBeside && liveShare != null
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Flexible(child: nextTurn),
                              const SizedBox(width: _badgeInset),
                              liveShare,
                            ],
                          )
                        : Align(
                            alignment: AlignmentDirectional.topStart,
                            heightFactor: 1,
                            child: nextTurn,
                          ),
            badges: nextTurn == null || !beside ? badges : null,
          );
        },
      ),
    );
  }

  /// The band's height over the map's control stack, never under [least].
  double _heightOver(double room, double least) => stackClearance <= 0
      ? math.max(room, least)
      : math.max(
          least,
          math.max(
            room - stackClearance,
            math.min(
              kMinInteractiveDimension,
              room - LiveRunMap.controlStackRow,
            ),
          ),
        );

  Widget _warning(
      BuildContext context, double top, double room, double mapWidth) {
    final liveShare = this.liveShare;
    final shareHeight = liveShare == null
        ? 0.0
        : LiveShareIndicator.sizeOf(context).height + _badgeGap;
    final message = warnings?.offCourseMessage;
    final beside = message == null && _turnBeside(context, mapWidth);
    final double leadHeight;
    final Widget lead;
    if (message == null) {
      leadHeight = pinnedHeight;
      lead = nextTurn ?? const SizedBox.shrink();
    } else {
      final width = mapWidth - 24;
      final left =
          math.max(kMinInteractiveDimension, room - shareHeight);
      final scale = RunRouteWarnings.textScales.firstWhere(
          (scale) =>
              RunRouteWarnings.heightOf(context, message, width,
                  maxTextScale: scale) <=
              left,
          orElse: () => RunRouteWarnings.textScales.last);
      // Shrunk, the sentence is set wider first: fewer lines need less of it.
      var drawn = 1.0;
      double full() =>
          drawn *
          RunRouteWarnings.heightOf(context, message, width / drawn,
              maxTextScale: scale);
      while (drawn > 0.5 && full() > left) {
        drawn -= 0.05;
      }
      leadHeight = math.min(full(), left);
      lead = SizedBox(
        height: leadHeight,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(
            width: width / drawn,
            child: RunRouteWarnings(
                offCourseMessage: message, maxTextScale: scale),
          ),
        ),
      );
    }
    final height =
        _heightOver(room, leadHeight + (beside ? 0 : shareHeight));
    Widget whole(double maxHeight, List<Widget> forms) => ConstrainedBox(
          constraints: BoxConstraints(maxHeight: math.max(0, maxHeight)),
          child: FirstThatFits(children: [...forms, const SizedBox.shrink()]),
        );
    final share = liveShare == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(left: _badgeInset),
            child: liveShare,
          );
    Widget row(List<Widget> children) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        );
    return _column(
      top: top,
      height: height,
      pinned: beside
          ? row([
              if (share == null) ...[
                lead,
                Expanded(child: whole(height, [badges])),
              ] else ...[
                Flexible(child: lead),
                share,
              ],
            ])
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                lead,
                if (share != null)
                  whole(height - leadHeight, [
                    row([share, Expanded(child: badges)]),
                    share,
                  ]),
              ],
            ),
      // Beside the way back and the live share the chip has no width left.
      badges: beside == (share != null)
          ? whole(height - leadHeight, [badges])
          : null,
    );
  }

  Widget _column({
    required double top,
    required double height,
    double leastBottom = 0,
    required Widget? pinned,
    required Widget? badges,
  }) =>
      Padding(
        padding: EdgeInsets.fromLTRB(12, top, 12, 0),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height),
            child: ReportSize(
              // The gap alone is a band with nothing in it.
              onSize: (size) => onBottom?.call(math.max(
                  size.height <= _badgeGap ? 0 : top + size.height,
                  leastBottom)),
              child: CustomScrollView(
                key: const ValueKey('run-top-overlay'),
                shrinkWrap: true,
                slivers: [
                  if (pinned != null) PinnedHeaderSliver(child: pinned),
                  SliverToBoxAdapter(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ?badges,
                        const SizedBox(height: _badgeGap),
                        ?notice,
                        ?workoutBand,
                        banners,
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

/// The chip at the top right while recording: how far to the route's end
/// or the course's start or finish, and under it a quieter [hint].
class RunTopChip extends StatelessWidget {
  const RunTopChip(
      {super.key, required this.label, this.hint, this.name, this.onTap});

  final String label;
  final String? hint;

  /// The course the figure belongs to, before it: one line that gives way
  /// to an ellipsis, so the figure is never the part cut off.
  final String? name;

  /// Opens the followed route's options; null draws the chip alone.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hint = this.hint;
    final name = this.name;
    final figure = Text(
      label,
      key: const ValueKey('run-top-chip-label'),
      style: const TextStyle(fontWeight: FontWeight.w600),
    );
    final chip = Container(
      key: const ValueKey('run-top-chip'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(color: Colors.black26, blurRadius: 8),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              Icons.flag_outlined,
              size: 16,
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (name == null)
                  figure
                else
                  Wrap(
                    spacing: 4,
                    children: [
                      Text(
                        AppLocalizations.of(context).runCourseChipName(name),
                        key: const ValueKey('run-top-chip-name'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      figure,
                    ],
                  ),
                if (hint != null)
                  Text(
                    hint,
                    key: const ValueKey('run-top-chip-hint'),
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
          ),
          if (onTap != null)
            Padding(
              padding: const EdgeInsets.only(left: 2, top: 1),
              child: Icon(Icons.expand_more,
                  size: 18, color: theme.colorScheme.onSurfaceVariant),
            ),
        ],
      ),
    );
    if (onTap == null) return chip;
    return Semantics(
      button: true,
      onTapHint: AppLocalizations.of(context).runRouteOptions,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints:
              const BoxConstraints(minHeight: kMinInteractiveDimension),
          child: Align(
            alignment: Alignment.topRight,
            widthFactor: 1,
            heightFactor: 1,
            child: chip,
          ),
        ),
      ),
    );
  }
}

/// Off the timed course: the warning a runner must not miss, shown above
/// everything else in [RunTopOverlay]. Off a followed route is the next-turn
/// pill's to say.
class RunRouteWarnings extends StatelessWidget {
  const RunRouteWarnings(
      {super.key,
      this.offCourseMessage,
      this.maxTextScale = double.infinity});

  /// A timed park course's off-course sentence ("You're off the course.
  /// Head back to checkpoint 3."); null hides it.
  final String? offCourseMessage;

  final double maxTextScale;

  /// The ceilings the sentence's text steps down through.
  static const textScales = [double.infinity, 1.3, 1.0];

  static const double _iconSize = 20;
  static const double _iconGap = 8;
  static const double _margin = 4;

  static TextStyle? _styleOf(BuildContext context) => Theme.of(context)
      .textTheme
      .titleMedium
      ?.copyWith(fontWeight: FontWeight.w700);

  /// The room [message] takes on a card [width] wide.
  static double heightOf(BuildContext context, String message, double width,
      {double maxTextScale = double.infinity}) {
    final text = TextPainter(
      text: TextSpan(
          text: message,
          style: (Theme.of(context).textTheme.bodyMedium ?? const TextStyle())
              .merge(_styleOf(context))),
      textDirection: TextDirection.ltr,
      textScaler:
          MediaQuery.textScalerOf(context).clamp(maxScaleFactor: maxTextScale),
    )..layout(
        maxWidth: math.max(0,
            width - AppInsets.cardDense.horizontal - _iconSize - _iconGap));
    final height = math.max(_iconSize, text.height);
    text.dispose();
    return height + AppInsets.cardDense.vertical + _margin * 2;
  }

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemanticColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (offCourseMessage case final message?)
          Center(
            child: ListCard(
              key: const ValueKey('course-off-course'),
              color: semantic.danger,
              dense: true,
              margin: const EdgeInsets.symmetric(vertical: _margin),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.wrong_location,
                      color: semantic.onDanger, size: _iconSize),
                  const SizedBox(width: _iconGap),
                  Flexible(
                    child: Text(
                      message,
                      textScaler: MediaQuery.textScalerOf(context)
                          .clamp(maxScaleFactor: maxTextScale),
                      style:
                          _styleOf(context)?.copyWith(color: semantic.onDanger),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// A passing line in [RunTopOverlay]'s notice slot.
class RunNoticePill extends StatelessWidget {
  const RunNoticePill({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Center(
        child: Container(
          key: const ValueKey('run-notice'),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: theme.colorScheme.inverseSurface,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onInverseSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class RunTopBanners extends StatelessWidget {
  const RunTopBanners({
    super.key,
    required this.permissionLost,
    required this.gpsLost,
    required this.weakGps,
    this.approximateLocation = false,
    this.onTurnOnPreciseLocation,
    required this.safetyNudgeVisible,
    required this.onSafetyNudgeShare,
    required this.onSafetyNudgeDismiss,
  });

  final bool permissionLost;
  final bool gpsLost;
  final bool weakGps;

  /// The run records under an approximate grant. Shown from the first
  /// second rather than on a rejected fix, because the grant may deliver no
  /// fix at all; it outranks [weakGps] since the grant, not the sky, is why
  /// distance is not moving.
  final bool approximateLocation;
  final VoidCallback? onTurnOnPreciseLocation;
  final bool safetyNudgeVisible;
  final VoidCallback onSafetyNudgeShare;
  final VoidCallback onSafetyNudgeDismiss;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final semantic = AppSemanticColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (permissionLost)
          Center(
            child: ListCard(
              color: semantic.danger,
              dense: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.location_off,
                      color: semantic.onDanger, size: 18),
                  const SizedBox(width: 8),
                  // Flexible, as the approximate strip's is: at 2x the
                  // line is wider than the screen and has to wrap.
                  Flexible(
                    child: Text(
                      l10n.runPermissionRevoked,
                      style: TextStyle(
                          color: semantic.onDanger,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          )
        else if (gpsLost)
          Center(
            child: ListCard(
              color: semantic.danger,
              dense: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.gps_off, color: semantic.onDanger, size: 18),
                  const SizedBox(width: 8),
                  // Flexible, as the approximate strip's is: at 2x the
                  // line is wider than the screen and has to wrap.
                  Flexible(
                    child: Text(
                      l10n.runGpsLost,
                      style: TextStyle(
                          color: semantic.onDanger,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          )
        else if (approximateLocation)
          Center(
            child: ListCard(
              color: semantic.warning,
              dense: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.gps_not_fixed,
                          color: semantic.onWarning, size: 18),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          l10n.runWeakGpsApproximate,
                          style: TextStyle(
                              color: semantic.onWarning,
                              fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  if (onTurnOnPreciseLocation != null)
                    TextButton(
                      onPressed: onTurnOnPreciseLocation,
                      style: AppButtonStyles.label(semantic.onWarning),
                      child: Text(l10n.runTurnOnPreciseLocation),
                    ),
                ],
              ),
            ),
          )
        else if (weakGps)
          Center(
            child: ListCard(
              color: semantic.warning,
              dense: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.gps_not_fixed,
                      color: semantic.onWarning, size: 18),
                  const SizedBox(width: 8),
                  // Flexible, as the approximate strip's is: at 2x the
                  // line is wider than the screen and has to wrap.
                  Flexible(
                    child: Text(
                      l10n.runWeakGps,
                      style: TextStyle(
                          color: semantic.onWarning,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ),
        // Solo-run safety nudge — a persistent, dismissible action card
        // (not a 6-second toast) so an after-dark solo runner can't miss
        // it. Acting on it (Share / Not now) stamps the throttle; merely
        // showing it does not.
        if (safetyNudgeVisible)
          SafetyNudgeBanner(
            onShare: onSafetyNudgeShare,
            onDismiss: onSafetyNudgeDismiss,
          ),
      ],
    );
  }
}

class _LiveStats {
  final Duration elapsed;
  final double distanceMetres;
  final double? pace;
  final List<cm.Waypoint> track;
  final cm.Waypoint? currentPosition;

  /// Where the recorder matched the runner on the followed route, metres from
  /// its start. [currentPosition] can be a rejected teleport; this only moves
  /// on a fix the distance chain accepted.
  final double? routeAlong;

  /// The route model's whole answer; null when no route is followed.
  final cm.RouteProgress? routeProgress;

  const _LiveStats({
    required this.elapsed,
    required this.distanceMetres,
    required this.pace,
    required this.track,
    required this.currentPosition,
    required this.routeAlong,
    required this.routeProgress,
  });

  static const _LiveStats empty = _LiveStats(
    elapsed: Duration.zero,
    distanceMetres: 0,
    pace: null,
    track: [],
    currentPosition: null,
    routeAlong: null,
    routeProgress: null,
  );
}

/// Minimal stats bar shown when the overlay is collapsed. Keeps time visible
/// plus a hold-to-stop button so the runner can still abort without
/// expanding first — unless the shell's docked centre button is the Stop
/// ([RunStopDock]), which already sits under the bar.
class _CollapsedStatsBar extends StatelessWidget {
  final String time;
  final bool paused;
  final VoidCallback onResume;
  final VoidCallback? onHoldComplete;

  const _CollapsedStatsBar({
    required this.time,
    required this.paused,
    required this.onResume,
    required this.onHoldComplete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final semantic = AppSemanticColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
      child: Row(
        children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                time,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontFeatures: [const FontFeature.tabularFigures()],
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          if (paused) ...[
            const SizedBox(width: 8),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: _StoppedChip(
                  key: const Key('collapsedStatsPaused'),
                  label: l10n.runPausedChip,
                  announce: false,
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              key: const Key('collapsedStatsResume'),
              tooltip: l10n.runResumeA11yLabel,
              onPressed: onResume,
              style: IconButton.styleFrom(
                backgroundColor: semantic.success,
                foregroundColor: semantic.onSuccess,
                fixedSize: const Size.square(48),
              ),
              icon: const Icon(Icons.play_arrow),
            ),
            const SizedBox(width: 8),
          ],
          if (onHoldComplete case final stop?)
            HoldToStopButton(
              size: 48,
              iconSize: 24,
              showHint: false,
              onHoldComplete: stop,
            ),
        ],
      ),
    );
  }
}

/// Big red stop button that must be *held* for [holdDuration] before the run
/// is actually stopped. The circular progress ring grows during the hold so
/// the user gets clear visual feedback, and (when [showHint]) a "hold to stop"
/// caption tells the user the control needs a press-and-hold, not a tap.
/// Cancels cleanly on release. The shell's docked centre button reuses it as
/// the phone layout's Stop ([RunStopDock]), so both share one gate.
///
/// Until this device has seen one completed hold, the button also plays a
/// one-time demonstration: a ghost ring fills once and, where
/// no caption sits beside the button, a "Hold to stop" bubble fades in above
/// it. It plays when the button appears and again after any release that
/// fell short of a full hold. Under reduce motion the bubble is shown still
/// and nothing moves.
class HoldToStopButton extends StatefulWidget {
  static const holdDuration = Duration(milliseconds: 800);
  static const hintDuration = Duration(milliseconds: 2600);

  /// The demonstration ring, kept apart from the real hold's progress ring.
  static const hintRingKey = ValueKey('hold-to-stop-hint-ring');

  /// The floating caption shown by the surfaces built with `showHint: false`.
  static const hintBubbleKey = ValueKey('hold-to-stop-hint-bubble');

  final VoidCallback onHoldComplete;
  final double size;
  final double iconSize;
  final bool showHint;

  /// Replaces the spoken hint. The docked Stop has no visible "Hold to stop"
  /// caption beside it, so it says so to a screen reader instead.
  final String? semanticsHint;

  const HoldToStopButton({
    super.key,
    required this.onHoldComplete,
    this.size = 68,
    this.iconSize = 36,
    this.showHint = true,
    this.semanticsHint,
  });

  @override
  State<HoldToStopButton> createState() => _HoldToStopButtonState();
}

/// Owns the 60 Hz progress ticker locally so the surrounding run screen
/// (map, stats panel, banners) doesn't rebuild at 60 Hz during a hold.
/// Only this ~68 px button rebuilds while the user holds the stop.
class _HoldToStopButtonState extends State<HoldToStopButton>
    with TickerProviderStateMixin {
  Ticker? _ticker;
  Duration _holdStart = Duration.zero;
  double _progress = 0;

  late final AnimationController _hint;

  // Null until the device flag has been read. The hint never plays on an
  // unknown answer, so a slow or failed read costs the hint, never the stop.
  bool? _learned;

  /// The device flag once the read started on mount has landed; null before.
  /// A test that asserts the hint stays quiet waits on this, so its absence
  /// assertion runs after the answer it depends on rather than after a guess.
  @visibleForTesting
  bool? get learned => _learned;

  @override
  void initState() {
    super.initState();
    _hint = AnimationController(
        vsync: this, duration: HoldToStopButton.hintDuration);
    unawaited(_loadLearned());
  }

  Future<void> _loadLearned() async {
    final learned = await holdToStopLearned();
    if (!mounted || _learned != null) return;
    setState(() => _learned = learned);
    if (!learned && _ticker == null) _playHint();
  }

  void _playHint() {
    if (_learned != false || _reduceMotion) return;
    _hint.forward(from: 0);
  }

  void _stopHint() {
    _hint.stop();
    _hint.value = 0;
  }

  void _retireHint() {
    _stopHint();
    if (mounted) setState(() => _learned = true);
    unawaited(markHoldToStopLearned());
  }

  bool get _reduceMotion =>
      mounted && (MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  @override
  void dispose() {
    _ticker?.dispose();
    _hint.dispose();
    super.dispose();
  }

  void _onPointerDown() {
    _ticker?.dispose();
    _stopHint();
    _holdStart = Duration.zero;
    _ticker = createTicker((elapsed) {
      if (_holdStart == Duration.zero) _holdStart = elapsed;
      final held = elapsed - _holdStart;
      final p = (held.inMilliseconds / HoldToStopButton.holdDuration.inMilliseconds)
          .clamp(0.0, 1.0);
      if (p != _progress && mounted) setState(() => _progress = p);
      if (p >= 1.0) {
        _ticker?.dispose();
        _ticker = null;
        if (mounted) setState(() => _progress = 0);
        widget.onHoldComplete();
        if (_learned != true) _retireHint();
      }
    })
      ..start();
  }

  void _onPointerUpOrCancel() {
    final released = _ticker != null;
    _ticker?.dispose();
    _ticker = null;
    if (_progress != 0 && mounted) setState(() => _progress = 0);
    // A release before the hold completed is the clearest sign the gesture
    // hasn't been learned yet, so the demonstration plays again.
    if (released) _playHint();
  }

  Widget _hintRing() {
    return AnimatedBuilder(
      animation: _hint,
      builder: (context, _) {
        final t = _hint.value;
        if (t <= 0 || t >= 1) return const SizedBox.shrink();
        final fill = AppMotion.curveStandard
            .transform(const Interval(0.1, 0.55).transform(t));
        final fade = 1 - const Interval(0.75, 0.95).transform(t);
        return IgnorePointer(
          child: Opacity(
            opacity: fade,
            child: SizedBox(
              key: HoldToStopButton.hintRingKey,
              width: widget.size,
              height: widget.size,
              child: CircularProgressIndicator(
                value: fill,
                strokeWidth: 4,
                color: Colors.white.withValues(alpha: 0.85),
                backgroundColor: Colors.transparent,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _hintBubble(BuildContext context, String text) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: HoldToStopButton.hintBubbleKey,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.inverseSurface,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: scheme.onInverseSurface,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }

  /// The caption for the surfaces with none beside the button, floated above
  /// it so the docked Stop keeps its exact footprint in the nav bar.
  Widget _floatingBubble(BuildContext context, String text) {
    Widget place(Widget child) => Positioned(
          left: -100,
          right: -100,
          bottom: widget.size + 8,
          child: IgnorePointer(
            child: ExcludeSemantics(child: Center(child: child)),
          ),
        );
    if (_reduceMotion) return place(_hintBubble(context, text));
    return AnimatedBuilder(
      animation: _hint,
      builder: (context, _) {
        final t = _hint.value;
        if (t <= 0 || t >= 1) return const SizedBox.shrink();
        final opacity = math.min(
          const Interval(0.0, 0.15).transform(t),
          1 - const Interval(0.8, 1.0).transform(t),
        );
        return place(Opacity(
          opacity: opacity,
          child: _hintBubble(context, text),
        ));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemanticColors.of(context);
    final l10n = AppLocalizations.of(context);
    final hinting = _learned == false && _progress == 0;
    // The hold gesture is a sighted-user accidental-stop guard built on
    // raw Listener pointer events — a screen-reader user navigates by
    // element + double-tap-to-activate and can't perform a sustained
    // hold, so without an explicit Semantics(onTap) the stop control is
    // unreachable for them. The Semantics gives it a name + role and
    // routes the activate gesture straight to onHoldComplete;
    // ExcludeSemantics drops the bare Container/Icon below so the node
    // has no competing child semantics.
    final button = Semantics(
      button: true,
      enabled: true,
      label: l10n.runStopA11yLabel,
      hint: widget.semanticsHint ?? l10n.runStopA11yHint,
      onTap: widget.onHoldComplete,
      child: ExcludeSemantics(
        // `behavior: HitTestBehavior.opaque` so the Listener claims any
        // touch inside its 48–68 px square outright, instead of the default
        // `deferToChild` which delegates to whichever child happens to be
        // opaque at that pixel. The visible Container only claims hits
        // within its painted circle, so a tap inside the square but
        // outside the circle (corners + the ring overlay during a hold)
        // would otherwise pass straight through to whatever sat behind
        // — most visibly inside the AnimatedCrossFade-driven collapsed
        // stats bar where the button is at the smaller 48 px size and
        // the corner gap is proportionally bigger.
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (_) => _onPointerDown(),
          onPointerUp: (_) => _onPointerUpOrCancel(),
          onPointerCancel: (_) => _onPointerUpOrCancel(),
          child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            Container(
              width: widget.size,
              height: widget.size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: semantic.danger,
                boxShadow: [
                  BoxShadow(
                    color: semantic.danger.withValues(alpha: 0.25),
                    blurRadius: 16,
                    spreadRadius: 2,
                  ),
                ],
              ),
              child: Center(
                child: Icon(Icons.stop_rounded,
                    size: widget.iconSize, color: semantic.onDanger),
              ),
            ),
            if (_progress > 0)
              SizedBox(
                width: widget.size,
                height: widget.size,
                child: CircularProgressIndicator(
                  value: _progress,
                  strokeWidth: 4,
                  color: Colors.white,
                  backgroundColor: Colors.transparent,
                ),
              ),
            if (hinting) _hintRing(),
            if (hinting && !widget.showHint)
              _floatingBubble(context, l10n.runHoldToStopHint),
          ],
        ),
          ),
        ),
      ),
    );

    if (!widget.showHint) return button;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        button,
        const SizedBox(height: 6),
        // Bounded so a long or text-scaled caption wraps under the button
        // instead of widening its slot and pushing the control row off the
        // screen (#1300 §1).
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: widget.size + 24),
          child: ExcludeSemantics(
            child: Text(
              l10n.runHoldToStopHint,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
        ),
      ],
    );
  }
}

/// How long the app must have been off screen before an absent GPS fix is
/// evidence that Android cut location delivery, rather than simply the gap
/// between two fixes. One fix interval plus margin.
const kBackgroundLocationDisclosureMinAway = Duration(seconds: 15);

/// Whether returning to a recording run should disclose that a
/// foreground-only location grant cost it the stretch spent off screen.
///
/// Requires evidence, not a guess: the grant is foreground-only, the run was
/// recording and not manually paused across the whole absence, the absence
/// was long enough for a fix to be due ([kBackgroundLocationDisclosureMinAway]),
/// and no fix arrived while away. A run that has never had a fix at all
/// (indoor / treadmill) is not evidence of anything and is left alone, as is
/// a run that kept receiving fixes in the background — telling that runner
/// their tracking paused would be false.
@visibleForTesting
bool shouldDiscloseBackgroundLocationLimit({
  required bool limitedGrant,
  required bool recording,
  required bool manualPaused,
  required bool alreadyDisclosed,
  required DateTime leftForegroundAt,
  required DateTime returnedAt,
  required DateTime? lastFixAt,
}) {
  if (!limitedGrant || !recording || manualPaused || alreadyDisclosed) {
    return false;
  }
  if (returnedAt.difference(leftForegroundAt) <
      kBackgroundLocationDisclosureMinAway) {
    return false;
  }
  if (lastFixAt == null) return false;
  return !lastFixAt.isAfter(leftForegroundAt);
}

/// Whether the run-start wiring should (re)attach the live broadcast: either
/// the device auto-live-share pref is on, or the runner manually asked to share
/// this run's link — unless a broadcast is already active. The manual-request
/// arm is what stops a shared link from staying dead when the pre-GO begin
/// failed transiently and auto-live-share is off (persona-woman safety fix).
@visibleForTesting
bool shouldStartBroadcastOnRunStart({
  required bool autoLiveShareEnabled,
  required bool liveShareRequested,
  required bool broadcasterActive,
}) =>
    (autoLiveShareEnabled || liveShareRequested) && !broadcasterActive;

/// What the stop path owes the saved run's visibility after a live share
/// (issue #664). The live window's is_public=true opt-in ends with the run:
/// never a silent permanent public flip.
enum PostLiveVisibilityAction {
  /// Nothing to resolve — no broadcast was begun, signed out, or the
  /// runner's default is already public (the save honoured it).
  none,

  /// The broadcast was live at stop: ask, and only an explicit choice
  /// keeps the run public.
  prompt,

  /// The runner already ended the share mid-run: no dialog, quietly
  /// assert the not-public default (covers the failed-cloud-save stub).
  revertToDefault,
}

@visibleForTesting
PostLiveVisibilityAction postLiveVisibilityActionOnStop({
  required bool broadcastBegun,
  required bool broadcasterActiveAtStop,
  required bool defaultPublic,
  required bool signedIn,
  bool broadcastWasPublic = true,
}) {
  if (!broadcastBegun || !signedIn) return PostLiveVisibilityAction.none;
  // A safety-contacts broadcast (decisions § 1964) never flipped the run
  // public, so there is no public window to close and nothing to ask.
  if (!broadcastWasPublic) return PostLiveVisibilityAction.none;
  if (defaultPublic) return PostLiveVisibilityAction.none;
  return broadcasterActiveAtStop
      ? PostLiveVisibilityAction.prompt
      : PostLiveVisibilityAction.revertToDefault;
}

enum _IdleOption { workout, guided, clearGuided, strategy, clearStrategy, live }

