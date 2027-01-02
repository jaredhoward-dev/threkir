import 'dart:async';

import 'package:api_client/api_client.dart'
    hide SessionPlanBlockInput, SessionPlanItemInput;
import 'package:core_models/core_models.dart' hide Route;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ui_kit/ui_kit.dart';
import 'package:url_launcher/url_launcher.dart';

import '../column_limits.dart';
import '../exercise_demonstration.dart' show ExerciseHowToEntry;
import '../course_gates.dart'
    show CourseGate, PreflightCourse, SessionStartMode, racePreflight;
import '../a11y_announce.dart' show announceForAccessibility;
import '../activity_type_labels.dart';
import '../adaptive_width.dart';
import '../auth_error.dart';
import '../calendar_intent.dart';
import '../catalogue_browse.dart' show fold;
import '../change_reads.dart';
import '../event_category.dart';
import '../event_gym_template.dart';
import '../event_host_cancel.dart';
import '../event_occurrence.dart';
import '../event_course_run_offer.dart';
import '../event_park_course.dart';
import '../event_waitlist_offer.dart';
import '../finisher_certificate.dart';
import '../gym_routine.dart' show PlannedExercise, PlannedRoutine, PlannedSet;
import '../local_gym_store.dart';
import '../minor_units.dart';
import '../web_base_url.dart';
import 'checkpoint_checkin_screen.dart';
import 'session_detail_screen.dart';
import '../l10n/date_format.dart';
import '../l10n/sentence_join.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../preferences.dart';
import '../runner_handle.dart';
import '../recurrence.dart';
import '../session_step_label.dart';
import '../session_step_rounds.dart';
import '../session_steps.dart';
import '../race_results_poll.dart';
import '../race_start_modes.dart';
import '../social_service.dart';
import '../backend_timeout.dart';
import '../widgets/char_limit_counter.dart';
import '../widgets/course_lines_map.dart';
import '../widgets/error_state.dart';
import '../widgets/event_meet_point.dart';
import 'group_run_screen.dart';
import 'park_courses_screen.dart'
    show ParkCourseScreen, loadEventParkCourseIntoRecorder;
import '../widgets/option_dialog.dart';
import '../widgets/sign_in_required_state.dart';
import '../widgets/event_park_course_block.dart';
import '../widgets/event_photos.dart';
import '../widgets/event_refunds_section.dart';
import '../widgets/fundraiser_section.dart';
import '../widgets/finisher_certificate_card.dart';
import '../widgets/gym_compose_sheet.dart';
import '../widgets/gym_routine_picker.dart';
import '../widgets/event_form_sheet.dart';
import '../widgets/help_button.dart';
import 'help_screen.dart' show openGuide;
import '../widgets/session_plan_picker.dart';
import '../widgets/single_flight.dart';
import '../widgets/top_banner.dart';
import '../widgets/loading_skeletons.dart';
import '../widgets/race_preflight_dialog.dart';
import '../widgets/report_sheet.dart';
import '../widgets/section_scroll_view.dart';
import '../training_service.dart' show TrainingService;
import 'club_detail_screen.dart' show ClubDetailScreen;
import '../screen_names.dart';
import 'profile_screen.dart';
import 'public_run_screen.dart';
import '../widgets/confirm_destructive.dart';
import '../widgets/destructive_alert_dialog.dart';

/// Host-only attendance marking is offered iff the viewer organises the
/// event's club AND the event is a `class` (instructor_business.md M6).
/// Orthogonal to RSVP; non-hosts never see the marking controls.
@visibleForTesting
bool canMarkEventAttendance(ClubView? club, String category) =>
    club?.isEventOrganiser == true && category == 'class';

/// The event page on the web, where a held waitlist seat is paid for: the
/// phone has no checkout (club_events.md P3 is the web-checkout handoff). The
/// host comes from `WEB_BASE_URL`, falling back to production, as every other
/// web link does.
@visibleForTesting
String eventWebUrl(String clubSlug, String eventId, {String? webBase}) {
  final base = resolveWebBaseUrl(override: webBase);
  return '$base/clubs/${Uri.encodeComponent(clubSlug)}/events/${Uri.encodeComponent(eventId)}';
}

SessionItemKind _sessionKindFromString(String raw) {
  switch (raw) {
    case 'reps':
      return SessionItemKind.reps;
    case 'flow':
      return SessionItemKind.flow;
    case 'rest':
      return SessionItemKind.rest;
    default:
      return SessionItemKind.hold;
  }
}

/// The gym-composer seed for the event-detail "Log as workout" action,
/// mirroring web's `logWorkoutPrefill`. With an attached gym routine the seed
/// carries one set per planned set ([workoutDraftFromRoutine]) and a title of
/// the class discipline / routine title; with an attached, expanded session
/// plan it carries one set per expanded step (a per-side step stays two rows)
/// and a title of the class discipline / plan title. Either falls back to the
/// flat gym_template title; without content the seed is title-only (the flat
/// gym_template path, [sets] == null).
@visibleForTesting
({String? title, List<GymSetInput>? sets}) logWorkoutSeed({
  required EventGymTemplate? gymTemplate,
  required String eventTitle,
  required String? discipline,
  ExpandedSession? expansion,
  String? sessionPlanTitle,
  PlannedRoutine? routine,
}) {
  final base = workoutDraftFromTemplate(gymTemplate, eventTitle);
  if (routine != null) {
    final draft = workoutDraftFromRoutine(routine, discipline);
    return (
      title: draft.title ?? base.title,
      sets: [
        for (final s in draft.sets)
          (
            exerciseName: s.exerciseName,
            reps: s.reps,
            weightKg: s.weightKg,
            rpe: s.rpe,
            setType: null,
            durationS: null,
            exerciseId: null,
          ),
      ],
    );
  }
  if (expansion == null) return (title: base.title, sets: null);
  final draft = workoutDraftFromSession(expansion, sessionPlanTitle, discipline);
  return (
    title: draft.title ?? base.title,
    sets: [
      for (final s in draft.sets)
        (
          exerciseName: s.exerciseName,
          reps: s.reps,
          weightKg: null,
          rpe: null,
          setType: null,
          durationS: s.durationS,
          exerciseId: null,
        ),
    ],
  );
}

typedef _RaceSessionRead = ({RaceSessionRow? row, bool failed});

/// One read of the page for a date; [from] is the date on screen as it began.
typedef _PageRead = ({
  DateTime? from,
  DateTime at,
  DateTime now,
  int raceSeq,
  List<AttendeeView> attendees,
  List<EventResultView> results,

  /// Null when it had not answered in time; [raceLater] then brings it.
  _RaceSessionRead? race,
  Future<_RaceSessionRead> raceLater,
  ({double lat, double lng})? meetPoint,
  Set<DateTime>? cancelled,
});

/// How long creating a due race session is waited for before it is read.
const _kEnsureRaceWait = Duration(seconds: 5);

/// The race read's own limit. It outlives the page's wait for it, and asks
/// again for a session that was never created, so it must end as unread.
const _kRaceReadWait = Duration(seconds: 10);

/// How long a page that has read everything else waits for the race, and how
/// far into its 15 seconds it still waits at all.
const _kRaceGrace = Duration(seconds: 5);
const _kRaceDeadline = Duration(seconds: 10);

/// Whether an answer that leaves a date may be sent, and whether the runner
/// was asked and said yes.
enum _Leave { no, yes, confirmed }

/// The server gave no answer, so the write may have landed (decisions
/// § 3456).
class _NoAnswer implements Exception {
  const _NoAnswer();
}

/// Only for a write that is harmless to send twice: the wait ends, not the
/// request. A call that moves money is not one (decisions § 3456).
Future<T> _answered<T>(Future<T> write) async {
  try {
    return await write.timeout(kBackendLoadTimeout);
  } catch (e) {
    if (!writeMayHaveLanded(e)) rethrow;
    debugPrint('event write got no answer: ${safeErrorLabel(e)}');
    throw const _NoAnswer();
  }
}

EventView _eventWith(EventView e,
        {required EventRow row,
        String? viewerRsvp,
        required bool viewerRsvpKnown}) =>
    EventView(
      row: row,
      byday: e.byday,
      attendeeCount: e.attendeeCount,
      attendeeCountKnown: e.attendeeCountKnown,
      viewerRsvp: viewerRsvp,
      viewerRsvpKnown: viewerRsvpKnown,
      nextInstanceStart: e.nextInstanceStart,
      hasLiveOccurrence: e.hasLiveOccurrence,
      cancellationsKnown: e.cancellationsKnown,
      parkCourse: e.parkCourse,
    );

class EventDetailScreen extends StatefulWidget {
  final SocialService social;
  final String clubSlug;
  final String eventId;

  /// The class-content reads (attached gym routine, session plan). Null in
  /// production, which resolves `ApiClient()` lazily on first use.
  final ApiClient? api;
  const EventDetailScreen({
    super.key,
    required this.social,
    required this.clubSlug,
    required this.eventId,
    this.api,
  });

  @override
  State<EventDetailScreen> createState() => _EventDetailScreenState();
}

/// At most one read of the attendees in this long, however many answer. A race
/// is a few changes in a day, and GO should not wait.
const kPlacesReadGap = Duration(seconds: 5);
const kRaceReadGap = Duration(seconds: 1);

/// How long "Refund now" waits. The platform answers 504 for a function that has
/// sent nothing in 150 seconds, so nothing can answer later; the refunds list is
/// read again then. https://supabase.com/docs/guides/functions/limits
const kRefundAnswerLimit = Duration(seconds: 150);

enum _ContentRead { loading, loaded, missing, failed }

class _EventDetailScreenState extends State<EventDetailScreen>
    with WidgetsBindingObserver {
  EventView? _event;
  ReturnedPayment? _returnedPayment;
  String? _returnedPaymentFor;
  bool _hasPrice = false;
  bool _priceRead = false;
  int _paymentSeq = 0;
  int _paymentLandedSeq = 0;
  bool _returnedPaymentFailed = false;

  /// What the organiser's Refunds list is drawn from; null until it is read.
  List<RefundableOrder>? _refundOrders;
  bool _refundsFailed = false;
  int _refundsSeq = 0;
  Future<void>? _refundsRead;

  /// The date whose refunds are being sent again.
  DateTime? _refundingFor;
  ClubView? _club;
  List<AttendeeView> _attendees = const [];
  String? _markingAttendance;
  List<EventResultView> _results = const [];
  /// The courses a race offers (`event_courses`). Empty for a single-route
  /// event, which RSVPs and races exactly as before courses existed.
  List<EventCourseView> _courses = const [];
  bool _coursesRead = false;
  bool _coursesFailed = false;
  RaceSessionRow? _raceSession;

  /// The race of the date on screen could not be read, so the director is
  /// offered none of its controls (decisions § 3442).
  bool _raceSessionFailed = false;

  /// The same, while its read is still going.
  bool _raceReading = false;

  /// The occurrence the attendees, results and race on the page belong to;
  /// [_activeInstance] runs ahead of it while a picked date is being read.
  DateTime? _shownInstance;

  /// Until the picked date is read, the people, results and race on the page
  /// are another date's, so nothing is written about them.
  bool get _dateRead =>
      _shownInstance != null && _shownInstance == _activeInstance;

  /// The date on screen is gone; the next load that lands moves to the
  /// event's next one.
  bool _dateDropped = false;

  /// Reads in the order they started, and the newest that has landed: an
  /// older answer never replaces a newer one.
  int _readSeq = 0;
  int _landedSeq = 0;

  /// The same for what belongs to the event rather than to one date, which a
  /// picked date's own read does not bring.
  int _eventLandedSeq = 0;

  /// Which read's results are on the page, and which ask's failure is told
  /// (decisions § 3615).
  final ResultsTurns _resultsTurns = ResultsTurns();

  /// A page load numbered below this began before the attendees on screen were
  /// read behind realtime.
  int _placesSeq = 0;

  /// The same for the called-off dates, which that read may fail to bring.
  int _cancelledSeq = 0;

  /// Completes when the answer being given has been sent and the page read
  /// after it, or it was let go.
  Completer<void>? _answering;

  /// What this page wrote and the server took, numbered with the reads. A
  /// read that began before it does not undo it (decisions § 3456).
  ({String uid, DateTime at, String? status, String? courseId, int seq})?
      _myAnswer;
  final _callOffs = <DateTime, ({bool off, int seq})>{};

  /// Runs while the outcome of a write is on screen. A failed read waits in
  /// [_heldFailure] until it ends.
  Timer? _outcomeUp;
  VoidCallback? _heldFailure;

  /// Race reads and writes are numbered together as they start, and a write once
  /// more as it lands. A read older than the last one drawn or written is not
  /// drawn.
  int _raceSeq = 0;
  int _raceLandedSeq = 0;

  /// Moves on with each Arm and each race write that lands, so a failure held
  /// back from before it is not said after it.
  int _armSeq = 0;
  int _pickSeq = 0;

  /// The occurrence's courses as frozen when its race session was created
  /// (decisions § 2391), keyed by course id. Empty without a frozen copy, in
  /// which case the course map reads the live course row.
  Map<String, FrozenRaceCourse> _frozenCourses = const {};
  DateTime? _activeInstance;
  List<DateTime> _instances = const [];
  // Instance starts cancelled via `event_exceptions`. Filtered out of the
  // picker and banner-flagged when the active one is cancelled, so a member
  // can't RSVP to an occurrence that was called off.
  Set<DateTime> _cancelled = const {};
  bool _cancellationsKnown = true;
  bool _rereadingAnswer = false;
  /// The series as a platform recurrence rule, or null for a one-off event and
  /// for the rare recurring shape the rule grammar cannot state without
  /// diverging from the occurrences this screen lists.
  CalendarSeries? _calendarSeries;
  /// Members-only meetup coordinates via get_event_meet_point (null for
  /// non-members / no point set). Persona-hunt social-group #10.
  ({double lat, double lng})? _meetPoint;
  bool _loading = true;
  bool _busy = false;
  bool _submittingResult = false;
  /// Set while an arm/go/end mutation is in flight so the admin can't
  /// fire three buttons in quick succession. Separate from [_busy]
  /// (which gates RSVP writes) so a slow network on one doesn't block
  /// the other.
  bool _raceBusy = false;
  bool _autoApproveOnArm = true;
  /// Set while a director's approve / unverify / edit is in flight.
  bool _resultActionBusy = false;
  /// Set while a host cancel or reinstate is in flight, so a second press
  /// cannot start a second refund run.
  bool _cancelBusy = false;
  _EventLoadError? _loadError;

  /// The server answered that there is no such event for this viewer: it was
  /// deleted, or they can no longer see it, which look the same from here. The
  /// page stays up and its writes are off (decisions § 3474).
  bool _gone = false;
  bool _covered = false;

  RealtimeChannel? _channel;

  /// The reads behind realtime, each of what changed only (decisions § 3497).
  late final ChangeReads _pageReads = ChangeReads(read: _readPageAgain);
  late final ChangeReads _placesReads =
      ChangeReads(read: _readChangedPlaces, gap: kPlacesReadGap);
  late final ChangeReads _raceReads =
      ChangeReads(read: _readChangedRace, gap: kRaceReadGap);

  /// Rebuilds a scheduled or self-timed race's panel as the server clock
  /// passes its instants, so GO and the window's close show without a poll.
  Timer? _raceClock;

  /// Reads the race behind realtime around its start, and the results, which
  /// realtime does not carry here, while it runs and for a time after it
  /// finishes (decisions §§ 3459 and 3474).
  late final RaceResultsPoll _resultsPoll = RaceResultsPoll(
    ask: () => _raceBegun ? _askResults() : _askRace(),
    onNote: () {
      if (mounted) setState(() {});
    },
  );

  /// Asks now and then whether the event itself is still there, for any kind
  /// of event: realtime does not carry its deletion (decisions § 3770).
  late final RaceResultsPoll _eventCheck =
      RaceResultsPoll(ask: _askEvent, onNote: () {});

  /// The server clock minus this device's, sampled when the screen loads a
  /// scheduled or self-timed race (#1306 m3).
  Duration _serverOffset = Duration.zero;

  /// The class -> gym seam writes through this store (inform-tier: the composer
  /// is what saves). Created + initialised lazily on first use so a run/social
  /// event never touches the gym store; the write is offline-first and drains
  /// the next time a gym surface hydrates — no need to thread a shared store
  /// through every EventDetailScreen push site.
  LocalGymStore? _gymStore;

  /// Lazily-created API client for the class -> gym session-plan fetch. The
  /// production `ApiClient()` resolves through the global Supabase instance —
  /// same lazy pattern as [_gymStore].
  ApiClient? _api;

  /// The expanded attached session plan (session_planner.md P1), loaded
  /// best-effort when a `class` event carries a `session_plan_id`. Drives the
  /// session-derived Log-as-workout seed; null for a class with no plan.
  ExpandedSession? _sessionExpansion;
  String? _sessionPlanTitle;

  /// The class's attached gym routine (decisions § 1869), loaded best-effort
  /// when a `class` event carries a `gym_routine_id`. It is the club's
  /// template, read and never cloned: it only seeds the attendee's own log.
  PlannedRoutine? _gymRoutine;

  /// How the read of each attached item ended, so a failed one is told apart
  /// from nothing attached and from one the viewer cannot read (§ 3427).
  _ContentRead _sessionPlanRead = _ContentRead.loading;
  _ContentRead _gymRoutineRead = _ContentRead.loading;

  /// Set while an organiser's routine or session-plan attach / change / clear
  /// is in flight. One flag for both: each write clears the other column
  /// (decisions § 1884), so two in flight at once would race on the same row.
  bool _contentBusy = false;
  final _open = SingleFlight();

  /// The course block's times (issue #1627); null while they load.
  List<({EventCourseTime time, String? name, String? avatarUrl})>?
      _courseTimes;
  bool _courseTimesFailed = false;
  bool _loadingCourseRun = false;
  DateTime? _startedOccurrence;
  bool _goingStarted = false;
  bool _goingStartedFailed = false;
  int _courseTimesSeq = 0;

  @override
  void initState() {
    super.initState();
    _api = widget.api;
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final covered = ModalRoute.of(context)?.isCurrent == false;
    if (covered == _covered) return;
    _covered = covered;
    _resultsPoll.covered = covered;
    _eventCheck.covered = covered;
    _pageReads.covered = covered;
    _placesReads.covered = covered;
    _raceReads.covered = covered;
    if (!covered && !_pageReads.waiting) unawaited(_checkStillThere());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Supabase closes the realtime socket here and sends nothing it missed.
    if (state == AppLifecycleState.paused && _event != null) {
      _pageReads.changed();
    }
    if (state == AppLifecycleState.resumed &&
        !_covered &&
        !_pageReads.waiting) {
      unawaited(_checkStillThere());
    }
  }

  /// The class -> gym seam hint, parsed from the loose jsonb bag. Null for a
  /// non-class event or a class the host didn't template.
  EventGymTemplate? get _gymTemplate {
    final e = _event;
    if (e == null || e.row.category != 'class') return null;
    return parseGymTemplate(e.row.gymTemplate);
  }

  bool get _canLogAsWorkout {
    final e = _event;
    if (e == null || e.row.category != 'class') return false;
    return (_gymTemplate != null || e.row.gymRoutineId != null) &&
        Supabase.instance.client.auth.currentUser != null;
  }

  Future<void> _logAsWorkout() async {
    final e = _event;
    if (e == null) return;
    final seed = logWorkoutSeed(
      gymTemplate: _gymTemplate,
      eventTitle: e.row.title,
      discipline: e.row.discipline,
      expansion: _sessionExpansion,
      sessionPlanTitle: _sessionPlanTitle,
      routine: _gymRoutine,
    );
    final store = _gymStore ??= LocalGymStore();
    await store.init();
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    // With an attached session plan the attendee logs the class CONTENT (one
    // seeded set per expanded step); otherwise just the flat gym_template
    // title. seedTitle wins over prefillTitle in the composer, so the seed
    // path routes the title through seedTitle alongside seedSets.
    final saved = await showGymComposeSheet(
      context: context,
      store: store,
      prefillTitle: seed.sets == null ? seed.title : null,
      seedTitle: seed.sets == null ? null : seed.title,
      seedSets: seed.sets,
    );
    if (saved == true && mounted) {
      showTopBanner(context, l10n.clubEventLogAsWorkoutSaved);
    }
  }

  /// Best-effort load of the class's attached gym routine, the counterpart of
  /// [_maybeLoadSessionPlan] and of web's `loadGymRoutine`. A routine the
  /// viewer cannot read leaves the flat gym_template path intact (L4).
  Future<void> _maybeLoadGymRoutine(EventView event) async {
    final routineId =
        event.row.category == 'class' ? event.row.gymRoutineId : null;
    if (routineId == null) {
      if (mounted) _clearGymRoutine(_ContentRead.loading);
      return;
    }
    try {
      final data = await (_api ??= ApiClient()).fetchGymRoutineDetail(routineId);
      // An organiser may have changed the routine while this read was out.
      if (!mounted || _event?.row.gymRoutineId != routineId) return;
      if (data == null) {
        _clearGymRoutine(_ContentRead.missing);
        return;
      }
      setState(() {
        _gymRoutineRead = _ContentRead.loaded;
        _gymRoutine = PlannedRoutine(
          title: data.routine.title,
          exercises: [
            for (final e in data.exercises)
              PlannedExercise(
                exerciseName: e.exercise.exerciseName,
                position: e.exercise.position,
                supersetGroup: e.exercise.supersetGroup,
                supersetOrder: e.exercise.supersetOrder,
                sets: [
                  for (final st in e.sets)
                    PlannedSet(
                      setIndex: st.setIndex,
                      targetRepsMin: st.targetRepsMin,
                      targetRepsMax: st.targetRepsMax,
                      targetWeightKg: st.targetWeightKg,
                      targetRpe: st.targetRpe,
                      setType: st.setType,
                    ),
                ],
              ),
          ],
        );
      });
    } catch (e) {
      debugPrint('EventDetailScreen gym-routine load failed: $e');
      if (mounted && _event?.row.gymRoutineId == routineId) {
        _clearGymRoutine(_ContentRead.failed);
      }
    }
  }

  void _clearGymRoutine(_ContentRead read) => setState(() {
        _gymRoutine = null;
        _gymRoutineRead = read;
      });

  /// Best-effort load + expand the class's attached session plan so
  /// [_logAsWorkout] can seed the composer from the class content. Mirrors
  /// web's `loadSessionPlan` + `sessionExpansion`. A failure leaves the flat
  /// gym_template path intact (L4).
  Future<void> _maybeLoadSessionPlan(EventView event) async {
    final planId =
        event.row.category == 'class' ? event.row.sessionPlanId : null;
    if (planId == null) {
      // Attaching a routine detaches the plan (decisions § 1884), so a stale
      // expansion must not keep seeding Log-as-workout.
      if (mounted) _clearSessionPlan(_ContentRead.loading);
      return;
    }
    try {
      final data = await (_api ??= ApiClient()).fetchSessionPlan(planId);
      // An organiser may have changed the plan while this read was out.
      if (!mounted || _event?.row.sessionPlanId != planId) return;
      if (data == null) {
        _clearSessionPlan(_ContentRead.missing);
        return;
      }
      final input = SessionPlanInput(
        blocks: [
          for (final b in data.blocks)
            SessionPlanBlockInput(
              id: b.id,
              position: b.position,
              name: b.name,
              rounds: b.rounds,
              restBetweenS: b.restBetweenS,
              restBetweenRoundsS: b.restBetweenRoundsS,
            ),
        ],
        items: [
          for (final it in data.items)
            SessionPlanItemInput(
              id: it.id,
              blockId: it.blockId,
              position: it.position,
              movementName: it.movementName,
              kind: _sessionKindFromString(it.kind),
              durationS: it.durationS,
              reps: it.reps,
              perSide: it.perSide,
              tempo: it.tempo,
              cue: it.cue,
              repeats: it.repeats,
              restS: it.restS,
              sideOrder: sessionSideOrderFromString(it.sideOrder),
            ),
        ],
      );
      setState(() {
        _sessionPlanRead = _ContentRead.loaded;
        _sessionExpansion = expandSessionSteps(input);
        _sessionPlanTitle = data.plan.title;
      });
    } catch (e) {
      debugPrint('EventDetailScreen session-plan load failed: $e');
      if (mounted && _event?.row.sessionPlanId == planId) {
        _clearSessionPlan(_ContentRead.failed);
      }
    }
  }

  void _clearSessionPlan(_ContentRead read) => setState(() {
        _sessionExpansion = null;
        _sessionPlanTitle = null;
        _sessionPlanRead = read;
      });

  /// The attach sheet's options, or null after saying they could not be read.
  /// The sheet then stays shut: a list without the attached item would show
  /// "none", and saving that detaches it.
  Future<List<({String id, String title})>?> _readAttachOptions(
    Future<List<({String id, String title})>> Function() read, {
    required String? current,
    required String? currentTitle,
    required String failed,
    required void Function(EventView e) retry,
  }) async {
    setState(() => _contentBusy = true);
    try {
      final options = [...await read()];
      if (!mounted) return null;
      // The options are narrower than what may be attached, and the attached
      // item's own read may have failed; it stays selectable either way.
      if (current != null && !options.any((o) => o.id == current)) {
        options.insert(0, (
          id: current,
          title: currentTitle ??
              AppLocalizations.of(context).clubEventAttachedUnnamed,
        ));
      }
      return options;
    } catch (err) {
      debugPrint('EventDetailScreen attach options load failed: $err');
      if (mounted) {
        showTopBanner(
          context,
          failed,
          duration: const Duration(seconds: 6),
          actionLabel: AppLocalizations.of(context).errorStateRetry,
          onAction: () {
            final now = _event;
            if (mounted && now != null) retry(now);
          },
        );
      }
      return null;
    } finally {
      if (mounted) setState(() => _contentBusy = false);
    }
  }

  /// Attach, change or clear the class's gym routine after creation, web's
  /// `openRoutineAttach` + `saveRoutineAttach`. The picker lists the club's
  /// templates (decisions § 1884 (4)); attaching one detaches any session plan
  /// in the same write, which the sheet says before the organiser saves.
  Future<void> _editGymRoutine(EventView e) async {
    if (_contentBusy) return;
    final l10n = AppLocalizations.of(context);
    final current = e.row.gymRoutineId;
    final options = await _readAttachOptions(
      () => widget.social.fetchClubGymRoutineOptions(e.row.clubId),
      current: current,
      currentTitle: _gymRoutine?.title,
      failed: l10n.eventFormGymRoutinesLoadFailed,
      retry: _editGymRoutine,
    );
    if (options == null || !mounted) return;
    // single-flight: _contentBusy is set before the read and drops a second tap.
    final picked = await showModalBottomSheet<({String? id})>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => _GymRoutineAttachSheet(
        initial: current,
        routines: options,
        hasSessionPlan: e.row.sessionPlanId != null,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _contentBusy = true);
    try {
      await widget.social.setEventGymRoutine(e.row.id, picked.id);
    } catch (err) {
      debugPrint('EventDetailScreen setEventGymRoutine failed: $err');
      if (mounted) {
        setState(() => _contentBusy = false);
        showTopBanner(context, l10n.clubEventGymRoutineSaveFailed);
        unawaited(_checkStillThere());
      }
      return;
    }
    if (!mounted) return;
    showTopBanner(context, l10n.clubEventGymRoutineSaved);
    await _rereadClassContent(e.row.id);
  }

  /// After an organiser's routine or session-plan write lands: re-read the row
  /// so both cards and the Log-as-workout seed follow it — either write may
  /// have cleared the other column (decisions § 1884). A failed re-read leaves
  /// the old cards until the next load rather than reporting a save that
  /// happened as failed.
  Future<void> _rereadClassContent(String eventId) async {
    try {
      final fresh = await widget.social.fetchEventById(eventId);
      if (!mounted) return;
      if (fresh == null) {
        _markGone();
      } else {
        setState(() => _event = fresh);
        await Future.wait([
          _maybeLoadGymRoutine(fresh),
          _maybeLoadSessionPlan(fresh),
        ]);
      }
    } catch (err) {
      debugPrint('EventDetailScreen event re-read after class content save: $err');
    } finally {
      if (mounted) setState(() => _contentBusy = false);
    }
  }

  /// Attach, change or clear the class's session plan after creation, web's
  /// `openAttach` + `saveAttach`. The picker lists the organiser's own plans
  /// and their clubs' (the create form's list); attaching one detaches any gym
  /// routine in the same write, which the sheet says before the organiser
  /// saves.
  Future<void> _editSessionPlan(EventView e) async {
    if (_contentBusy) return;
    final l10n = AppLocalizations.of(context);
    final current = e.row.sessionPlanId;
    final options = await _readAttachOptions(
      widget.social.fetchSessionPlanOptions,
      current: current,
      currentTitle: _sessionPlanTitle,
      failed: l10n.eventFormSessionPlansLoadFailed,
      retry: _editSessionPlan,
    );
    if (options == null || !mounted) return;
    // single-flight: _contentBusy is set before the read and drops a second tap.
    final picked = await showModalBottomSheet<({String? id})>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => _SessionPlanAttachSheet(
        initial: current,
        plans: options,
        hasGymRoutine: e.row.gymRoutineId != null,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _contentBusy = true);
    try {
      await widget.social.setEventSessionPlan(e.row.id, picked.id);
    } catch (err) {
      debugPrint('EventDetailScreen setEventSessionPlan failed: $err');
      if (mounted) {
        setState(() => _contentBusy = false);
        showTopBanner(context, l10n.clubEventSessionPlanSaveFailed);
        unawaited(_checkStillThere());
      }
      return;
    }
    if (!mounted) return;
    showTopBanner(context, l10n.clubEventSessionPlanSaved);
    await _rereadClassContent(e.row.id);
  }

  /// The class's session-sequence card, web's `session-sequence` section: the
  /// plan's title (opening the plan) and its expanded steps with their cues
  /// for anyone who can read it, and for the organiser an attach / change
  /// control and a "none" line.
  Widget _buildSessionPlanCard(
    ThemeData theme,
    AppLocalizations l10n,
    EventView e, {
    required bool isOrganiser,
  }) {
    final expansion = _sessionExpansion;
    final planId = e.row.sessionPlanId;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return ListCard(
      key: const Key('session-sequence'),
      margin: EdgeInsets.zero,
      dense: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _contentHeader(
            theme,
            l10n.clubEventSessionPlanTitle,
            isOrganiser
                ? TextButton(
                    key: const Key('session-sequence-attach'),
                    onPressed: _contentBusy || _gone
                        ? null
                        : () => _editSessionPlan(e),
                    child: Text(l10n.clubEventSessionPlanAttach),
                  )
                : null,
          ),
          if (expansion != null && planId != null) ...[
            InkWell(
              onTap: () => _open.openOnce(() => _openSessionPlan(planId)),
              child: Text(
                _sessionPlanTitle ?? '',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: AppSemanticColors.ofTheme(theme).primaryText,
                ),
              ),
            ),
            const SizedBox(height: 4),
            for (final group in groupSessionStepsByRound(expansion.steps)) ...[
              if (group.showHeading)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    l10n.sessionRunRound(group.round, group.roundCount),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              for (final (i, step) in group.steps.indexed)
                Padding(
                  padding: const EdgeInsets.only(top: 4, right: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${i + 1}. ', style: theme.textTheme.bodyMedium),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              sessionStepLabel(l10n, step),
                              style: theme.textTheme.bodyMedium,
                            ),
                            if (step.cue != null && step.cue!.isNotEmpty)
                              Text(step.cue!, style: muted),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ] else if (planId == null)
            Text(l10n.eventFormSessionPlanNone, style: muted)
          else if (_sessionPlanRead == _ContentRead.failed)
            AppErrorState.inline(
              key: const Key('session-sequence-error'),
              message: l10n.sessionDetailLoadError,
              onRetry: () => _maybeLoadSessionPlan(e),
            )
          else
            Text(
              _sessionPlanRead == _ContentRead.missing
                  ? l10n.sessionNotFound
                  : l10n.commonLoading,
              style: muted,
            ),
        ],
      ),
    );
  }

  /// The attached plan's own screen, web's `/sessions/{id}` link: the full
  /// sequence and the follow-along runner, which logs into the viewer's gym
  /// history.
  Future<void> _openSessionPlan(String planId) async {
    final store = _gymStore ??= LocalGymStore();
    await store.init();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.sessionDetail.settings,
        builder: (_) => SessionDetailScreen(
          api: _api ??= ApiClient(),
          gymStore: store,
          planId: planId,
          titleHint: _sessionPlanTitle,
        ),
      ),
    );
  }

  /// The class's routine card, web's `class-routine` section: the routine's
  /// exercises with their planned set counts for anyone who can read it, and
  /// for the organiser an attach / change control and a "none" line.
  Widget _buildGymRoutineCard(
    ThemeData theme,
    AppLocalizations l10n,
    EventView e, {
    required bool isOrganiser,
  }) {
    final routine = _gymRoutine;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return ListCard(
      key: const Key('class-routine'),
      margin: EdgeInsets.zero,
      dense: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _contentHeader(
            theme,
            l10n.clubEventGymRoutineTitle,
            isOrganiser
                ? TextButton(
                    key: const Key('class-routine-attach'),
                    onPressed:
                        _contentBusy || _gone ? null : () => _editGymRoutine(e),
                    child: Text(l10n.clubEventGymRoutineAttach),
                  )
                : null,
          ),
          if (routine != null) ...[
            Text(routine.title, style: theme.textTheme.bodyLarge),
            const SizedBox(height: 4),
            for (final (i, ex) in routine.exercises.indexed)
              Padding(
                padding: const EdgeInsets.only(top: 4, right: 8),
                child: Row(
                  children: [
                    Text('${i + 1}. ', style: theme.textTheme.bodyMedium),
                    Expanded(
                      child: Text(
                        ex.exerciseName,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    ExerciseHowToEntry(name: ex.exerciseName),
                    const SizedBox(width: 8),
                    Text(
                      l10n.clubEventGymRoutineSets(ex.sets.length),
                      style: muted,
                    ),
                  ],
                ),
              ),
          ] else if (e.row.gymRoutineId == null)
            Text(l10n.clubEventGymRoutineNone, style: muted)
          else if (_gymRoutineRead == _ContentRead.failed)
            AppErrorState.inline(
              key: const Key('class-routine-error'),
              message: l10n.clubEventGymRoutineLoadFailed,
              onRetry: () => _maybeLoadGymRoutine(e),
            )
          else
            Text(
              _gymRoutineRead == _ContentRead.missing
                  ? l10n.gymRoutineNotFound
                  : l10n.commonLoading,
              style: muted,
            ),
        ],
      ),
    );
  }

  /// A class content card's title with the organiser's action beside it, or
  /// under it when the two do not fit one line.
  Widget _contentHeader(ThemeData theme, String title, Widget? action) =>
      SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text(title, style: theme.textTheme.titleSmall),
            ?action,
          ],
        ),
      );

  Future<void> _load() async {
    if (!mounted) return;
    final seq = ++_readSeq;
    final turn = _resultsTurns.begin();
    _eventCheck.askedElsewhere();
    setState(() {
      _loading = _event == null;
      _loadError = null;
    });
    try {
      final (club, event, read) =
          await _readPage().timeout(kBackendLoadTimeout);
      if (!mounted) return;
      if (event == null) {
        if (seq < _eventLandedSeq) return;
        _eventLandedSeq = seq;
        if (_event == null) {
          setState(() => _loading = false);
        } else {
          _markGone();
        }
        return;
      }
      if (club?.row.kind == 'host') {
        // A posted group run (decisions § 2982) has its own page, with none
        // of a club event's parts; an old link to it lands there.
        // single-flight: the page's own load replacing itself, not a tap
        await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
          settings: ScreenName.groupRun.settings,
          builder: (_) => GroupRunScreen(
              social: widget.social, eventId: event.row.id, api: widget.api),
        ));
        return;
      }
      if (read == null || seq < _eventLandedSeq) return;
      _eventLandedSeq = seq;
      var raceKept = false;
      setState(() {
        _event = event;
        _gone = false;
        _club = club;
        // Another date picked during these reads draws its own answers.
        if (seq >= _landedSeq && _activeInstance == read.from) {
          _landedSeq = seq;
          _activeInstance = read.at;
          _dateDropped = false;
          if (seq >= _placesSeq || read.at != _shownInstance) {
            _attendees = read.attendees;
          }
          if (read.at != _shownInstance) _resultsTurns.newDate();
          if (_resultsTurns.draws(turn)) _results = read.results;
          if (_resultsTurns.clears(turn)) _resultsPoll.readElsewhere();
          raceKept = _drawRace(read.race, read.raceLater, read.at, read.raceSeq);
          _shownInstance = read.at;
        }
        _meetPoint = read.meetPoint;
        if (seq >= _cancelledSeq) {
          _takeCancelled(event, read.cancelled, read.now, seq);
        } else {
          _drawDates(event, read.now);
        }
        _drawMyAnswer(seq);
        _loading = false;
      });
      if (raceKept) _sayRaceKept(read.raceSeq);
      unawaited(_maybeLoadSessionPlan(event));
      unawaited(_maybeLoadGymRoutine(event));
      unawaited(_loadFrozenCourses());
      unawaited(_loadCourseTimes());
      unawaited(_loadGoingStarted(event));
      unawaited(_loadReturnedPayment());
      unawaited(_loadRefunds());
      if (!_priceRead) unawaited(_readPrice(event.row.id));
      if (isAthleticEventCategory(event.row.category)) {
        unawaited(_loadCourses(event.row.id));
      }
      if (_channel == null && club != null) {
        _channel = widget.social.subscribeToEvent(
          event.row.id,
          _onRealtimeChange,
        );
      }
    } on TimeoutException catch (e) {
      debugPrint('EventDetailScreen._load timed out: $e');
      _loadFailed(seq, _EventLoadError.timeout);
    } catch (e, s) {
      debugPrint('EventDetailScreen._load failed: $e\n$s');
      _loadFailed(seq, _EventLoadError.generic);
    }
  }

  /// One time limit for all of it, so a page that cannot be read says so
  /// within it. The race has only what is left of it, down to nothing, and is
  /// drawn when it answers (decisions § 3456).
  Future<(ClubView?, EventView?, _PageRead?)> _readPage() async {
    final raceDeadline = Completer<void>();
    final timer = Timer(_kRaceDeadline, raceDeadline.complete);
    try {
      return await _readPageUntil(raceDeadline.future);
    } finally {
      timer.cancel();
    }
  }

  Future<(ClubView?, EventView?, _PageRead?)> _readPageUntil(
      Future<void> raceDeadline) async {
    final social = widget.social;
    final head = await Future.wait([
      social.fetchClubBySlug(widget.clubSlug),
      social.fetchEventById(widget.eventId),
    ]);
    final club = head[0] as ClubView?;
    final event = head[1] as EventView?;
    if (event == null || club?.row.kind == 'host') return (club, event, null);
    final from = _activeInstance;
    final at = from == null || _dateDropped ? event.nextInstanceStart : from;
    final now = DateTime.now();
    final id = event.row.id;
    final raceSeq = ++_raceSeq;
    final raceLater = _readDueRace(event, at);
    final body = await Future.wait([
      social.fetchAttendees(id, at),
      social.fetchEventResults(id, at),
      social.fetchEventMeetPoint(id),
      _cancelledInTime(social.fetchCancelledInstances(id), raceDeadline),
    ]);
    return (
      club,
      event,
      (
        from: from,
        at: at,
        now: now,
        raceSeq: raceSeq,
        attendees: body[0] as List<AttendeeView>,
        results: body[1] as List<EventResultView>,
        race: await _raceInTime(raceLater, raceDeadline),
        raceLater: raceLater,
        meetPoint: body[2] as ({double lat, double lng})?,
        cancelled: body[3] as Set<DateTime>?,
      ),
    );
  }

  /// The event's own read has already waited on these dates once, so a second
  /// read that stalls has only what is left of the side deadline and then
  /// counts as not read, instead of running the page into its limit.
  Future<Set<DateTime>?> _cancelledInTime(
          Future<Set<DateTime>?> cancelled, Future<void> deadline) =>
      Future.any<Set<DateTime>?>([cancelled, deadline.then((_) => null)]);

  /// The called-off dates as read, null when they could not be, under what this
  /// page has itself called off or put back since.
  void _takeCancelled(
      EventView event, Set<DateTime>? cancelled, DateTime now, int seq) {
    _cancelled = {...?cancelled};
    if (cancelled != null) {
      _callOffs.removeWhere((_, call) => seq > call.seq);
    }
    _callOffs.forEach((at, call) {
      call.off ? _cancelled.add(at) : _cancelled.remove(at);
    });
    _cancellationsKnown = cancelled != null;
    _drawDates(event, now);
  }

  /// The dates and the calendar series that follow from [_cancelled].
  void _drawDates(EventView event, DateTime now) {
    // Match web (persona #40): a full year of upcoming occurrences at the
    // default cap, so a weekly series' weeks 7+ are reachable in the picker
    // rather than truncated at 6. expandInstances still honours
    // recurrence_until / recurrence_count.
    // elapsed-time: a loose one-year expansion horizon, not a calendar date.
    final horizon = now.add(const Duration(days: 365));
    _instances = [
      for (final d in expandInstances(event.toRecurrence(), now, horizon))
        if (!_cancelled.contains(d.toUtc())) d,
    ];
    _calendarSeries = calendarSeriesFor(
      event.toRecurrence(),
      cancelled: _cancelled,
      now: now,
    );
  }

  /// The viewer's own answer over what a read begun before it brought.
  void _drawMyAnswer(int readSeq) {
    final a = _myAnswer;
    final e = _event;
    final uid = widget.social.currentUserId;
    if (a == null || e == null || uid != a.uid || readSeq > a.seq) return;
    if (a.at == e.nextInstanceStart) {
      _event = _eventWith(e,
          row: e.row, viewerRsvp: a.status, viewerRsvpKnown: true);
    }
    if (a.at != _shownInstance) return;
    AttendeeView? mine;
    for (final other in _attendees) {
      if (other.userId == uid) mine = other;
    }
    final status = a.status;
    final drawn = status == null
        ? null
        : AttendeeView(
            userId: a.uid,
            status: status,
            displayName: mine?.displayName,
            avatarUrl: mine?.avatarUrl,
            attendance: mine?.attendance,
            courseId: a.courseId ?? mine?.courseId,
            offerExpiresAt:
                mine?.status == status ? mine?.offerExpiresAt : null,
          );
    _attendees = [
      for (final other in _attendees)
        if (other.userId != uid) other else ?drawn,
      if (mine == null) ?drawn,
    ];
  }

  void _answerLanded(DateTime at, String? status, {String? courseId}) {
    final uid = widget.social.currentUserId;
    if (uid == null) return;
    final seq = ++_readSeq;
    _myAnswer = (
      uid: uid,
      at: at,
      status: status,
      courseId: courseId,
      seq: seq,
    );
    if (mounted) setState(() => _drawMyAnswer(seq));
  }

  /// [dates] were called off, or put back, and the server said so.
  void _callOffLanded(Iterable<DateTime> dates,
      {required bool off, bool series = false}) {
    final e = _event;
    if (!mounted || e == null) return;
    final now = DateTime.now();
    final seq = ++_readSeq;
    _refundsSeq++;
    setState(() {
      // Orders read before the date changed would be counted by the new state.
      if (dates.any((d) => _cancelled.contains(d.toUtc()) != off)) {
        _refundOrders = null;
      }
      _cancelled = {..._cancelled};
      for (final d in dates) {
        final at = d.toUtc();
        _callOffs[at] = (off: off, seq: seq);
        off ? _cancelled.add(at) : _cancelled.remove(at);
      }
      final event = series
          ? _eventWith(e,
              row: e.row.copyWith(recurrenceUntil: now.toUtc()),
              viewerRsvp: e.viewerRsvp,
              viewerRsvpKnown: e.viewerRsvpKnown)
          : e;
      _event = event;
      _drawDates(event, now);
    });
  }

  /// The outcome of a write. A read that fails while it is up waits for it,
  /// so a refund left incomplete stays readable (decisions § 3456).
  void _sayOutcome(
    String message, {
    Duration duration = const Duration(seconds: 3),
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    if (!mounted) return;
    showTopBanner(context, message,
        duration: duration, actionLabel: actionLabel, onAction: onAction);
    _outcomeUp?.cancel();
    _heldFailure = null;
    _outcomeUp = Timer(duration + const Duration(milliseconds: 200), () {
      final held = _heldFailure;
      _heldFailure = null;
      held?.call();
    });
  }

  /// A read the reader asked for failed. Said now, or after the outcome on
  /// screen.
  void _sayReadFailed(void Function() say) {
    if (_outcomeUp?.isActive ?? false) {
      _heldFailure = () {
        if (mounted && ModalRoute.of(context)?.isCurrent != false) say();
      };
      return;
    }
    if (mounted) say();
  }

  void _sayNoAnswer() => _sayOutcome(
        AppLocalizations.of(context).eventWriteNoAnswer,
        duration: const Duration(seconds: 6),
      );

  String _loadErrorCopy(AppLocalizations l10n, _EventLoadError error) =>
      error == _EventLoadError.timeout
          ? l10n.eventTimeoutError
          : l10n.eventLoadError;

  /// An event already on screen stays up with its controls, and the failure
  /// is said beside it (decisions § 3442). A newer read speaks for itself.
  /// Not over another page: the event is still what it was on the way back.
  void _loadFailed(int seq, _EventLoadError error) {
    if (!mounted || seq != _readSeq) return;
    if (_event == null) {
      setState(() {
        _loading = false;
        _loadError = error;
      });
      return;
    }
    unawaited(_loadRefunds());
    _sayLoadFailed(seq, error);
  }

  void _sayLoadFailed(int seq, _EventLoadError error) {
    if (!mounted || seq != _readSeq) return;
    if (_outcomeUp?.isActive ?? false) {
      _heldFailure = () => _sayLoadFailed(seq, error);
      return;
    }
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final l10n = AppLocalizations.of(context);
    showTopBanner(
      context,
      _loadErrorCopy(l10n, error),
      duration: const Duration(seconds: 6),
      actionLabel: l10n.errorStateRetry,
      onAction: _load,
    );
  }

  /// Whether the event can still be read. Null when that was not answered, or
  /// a page load has answered it since.
  Future<bool?> _look() async {
    final e = _event;
    if (!mounted || e == null) return null;
    _eventCheck.askedElsewhere();
    final landed = _eventLandedSeq;
    bool? there;
    try {
      there = await widget.social
          .canReadEvent(e.row.id)
          .timeout(kBackendLoadTimeout);
    } catch (err) {
      debugPrint('EventDetailScreen event check failed: ${safeErrorLabel(err)}');
    }
    if (!mounted || landed != _eventLandedSeq) return null;
    if (there == false) _markGone();
    return there;
  }

  /// False when this was not answered, by itself or by a page load since.
  Future<bool> _askEvent() async {
    final landed = _eventLandedSeq;
    return await _look() != null || !mounted || landed != _eventLandedSeq;
  }

  /// Asked on the way back to the page and after a refused write.
  Future<void> _checkStillThere() async {
    if (await _look() == true && mounted && _gone) await _load();
  }

  void _markGone() {
    if (_gone) return;
    setState(() => _gone = true);
    _sayGone();
  }

  void _sayGone() => _sayReadFailed(() {
        if (!_gone || ModalRoute.of(context)?.isCurrent == false) return;
        showTopBanner(context, AppLocalizations.of(context).eventGone,
            duration: const Duration(seconds: 6));
      });

  /// A check that fails says so itself; only an answer repeats the notice.
  Future<void> _checkGoneAgain() async {
    final landed = _eventLandedSeq;
    await _load();
    if (mounted && _gone && landed != _eventLandedSeq) _sayGone();
  }

  /// The race of [at], created first when it is a scheduled or self-timed one
  /// that is due (ensure_race_session). Never throws.
  Future<_RaceSessionRead> _readDueRace(EventView e, DateTime at) async {
    if (e.row.raceStartMode != 'host_go') {
      try {
        final (_, offset) = await (
          widget.social
              .ensureRaceSession(e.row.id, at)
              .timeout(_kEnsureRaceWait, onTimeout: () => false),
          widget.social
              .fetchServerClockOffset()
              .timeout(_kEnsureRaceWait, onTimeout: () => null),
        ).wait;
        if (offset != null) _serverOffset = offset;
      } catch (err) {
        debugPrint('EventDetailScreen race ask failed: $err');
      }
    }
    return _readRaceSession(e.row.id, at);
  }

  Future<_RaceSessionRead?> _raceInTime(
          Future<_RaceSessionRead> race, Future<void> deadline) =>
      Future.any<_RaceSessionRead?>([race, deadline.then((_) => null)])
          .timeout(_kRaceGrace, onTimeout: () => null);

  /// Draws [race], or while it is null what is known of it, and the answer
  /// when [later] brings it. True as [_takeRaceSession] is.
  bool _drawRace(_RaceSessionRead? race, Future<_RaceSessionRead> later,
      DateTime at, int seq) {
    if (race != null) return _takeRaceSession(race, at, seq);
    if (at != _shownInstance) {
      _raceLandedSeq = seq;
      _raceSession = null;
      _raceSessionFailed = _raceReading = true;
    }
    unawaited(later.then((read) {
      if (!mounted || _shownInstance != at) return;
      var kept = false;
      setState(() => kept = _takeRaceSession(read, at, seq));
      if (kept) _sayRaceKept(seq);
      unawaited(_loadFrozenCourses());
    }));
    return false;
  }

  /// Its own failure, so a race that cannot be read leaves the page up.
  Future<_RaceSessionRead> _readRaceSession(String eventId, DateTime at,
      {Duration wait = _kRaceReadWait}) async {
    try {
      return (
        row: await widget.social.fetchRaceSession(eventId, at).timeout(wait),
        failed: false,
      );
    } catch (e) {
      debugPrint('EventDetailScreen race read failed: ${safeErrorLabel(e)}');
      return (row: null, failed: true);
    }
  }

  /// A failed re-read of the same date keeps a race last seen armed or
  /// running, so End stays; the server refuses what no longer applies. Any
  /// other failed read is an error, so Arm is never offered on a guess.
  /// True when the race was kept. A read numbered [seq] that began before
  /// what is on screen for the same date says nothing at all.
  bool _takeRaceSession(_RaceSessionRead read, DateTime at, int seq) {
    if (at == _shownInstance && seq < _raceLandedSeq) return false;
    final held = _raceSession?.status;
    if (read.failed &&
        at == _shownInstance &&
        (held == 'armed' || held == 'running')) {
      return true;
    }
    _raceLandedSeq = seq;
    _raceSession = read.row;
    _raceSessionFailed = read.failed;
    _raceReading = false;
    return false;
  }

  void _sayRaceKept(int seq) {
    if (!mounted || seq < _raceLandedSeq || _club?.isRaceDirector != true) {
      return;
    }
    if (_outcomeUp?.isActive ?? false) {
      _heldFailure = () => _sayRaceKept(seq);
      return;
    }
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final l10n = AppLocalizations.of(context);
    showTopBanner(
      context,
      l10n.racesDetailLoadFailed,
      duration: const Duration(seconds: 6),
      actionLabel: l10n.errorStateRetry,
      onAction: _retryRaceSession,
    );
  }

  Future<void> _retryRaceSession({bool quiet = false}) async {
    final e = _event;
    final at = _shownInstance;
    if (!mounted || e == null || at == null) return;
    final raceSeq = ++_raceSeq;
    final read =
        await _readRaceSession(e.row.id, at, wait: kBackendLoadTimeout);
    if (!read.failed && read.row == null && await _look() == false) return;
    if (!mounted || _shownInstance != at) return;
    var kept = false;
    setState(() => kept = _takeRaceSession(read, at, raceSeq));
    if (kept && !quiet) _sayRaceKept(raceSeq);
    unawaited(_loadFrozenCourses());
  }

  /// Off the main load's critical path: a slow or failed course read must
  /// not hold up the page. False when they could not be read, which is not
  /// the same as a race with none (decisions § 3456).
  Future<bool> _loadCourses(String eventId) async {
    try {
      final courses = await widget.social
          .fetchEventCourses(eventId)
          .timeout(kBackendLoadTimeout);
      if (mounted) {
        setState(() {
          _courses = courses;
          _coursesRead = true;
          _coursesFailed = false;
        });
      }
      return true;
    } catch (e) {
      debugPrint('EventDetailScreen._loadCourses: ${safeErrorLabel(e)}');
      if (mounted) setState(() => _coursesFailed = !_coursesRead);
      return false;
    }
  }

  /// The frozen copy of the courses for the occurrence on screen, read only
  /// once its race session says one exists. Off the critical path, like the
  /// courses: a failed read leaves the map on the live course row.
  Future<void> _loadFrozenCourses() async {
    final e = _event;
    final inst = _shownInstance;
    final race = _raceSession;
    if (e == null || inst == null || race?.coursesFrozenAt == null) {
      if (_frozenCourses.isNotEmpty && mounted) {
        setState(() => _frozenCourses = const {});
      }
      return;
    }
    try {
      final frozen =
          await widget.social.fetchRaceSessionCourses(e.row.id, inst);
      if (mounted && identical(race, _raceSession)) {
        setState(() => _frozenCourses = frozen);
      }
    } catch (err) {
      debugPrint(
          'EventDetailScreen._loadFrozenCourses: ${safeErrorLabel(err)}');
    }
  }

  /// Arm, after the course preflight (#1305): warnings ask, errors block.
  /// The courses are read fresh, so a line edited on the web since the page
  /// loaded is what is checked; a failed read checks what the page holds, and
  /// when that was never read either nothing is armed (decisions § 3442).
  /// The phone never reads a course's route, so the far-from-route row
  /// (a warning the web editor shows inline) is not checked here.
  Future<void> _armWithPreflight() async {
    final e = _event;
    final inst = _activeInstance;
    if (e == null || inst == null || !_dateRead || _raceBusy) return;
    var courses = _courses;
    final armSeq = ++_armSeq;
    setState(() => _raceBusy = true);
    try {
      courses = await widget.social
          .fetchEventCourses(e.row.id)
          .timeout(kBackendLoadTimeout);
    } catch (err) {
      debugPrint(
          'EventDetailScreen._armWithPreflight: ${safeErrorLabel(err)}');
      if (!mounted) return;
      if (!_coursesRead) {
        final l10n = AppLocalizations.of(context);
        _sayReadFailed(() {
          if (armSeq != _armSeq) return;
          showTopBanner(
              context, l10n.eventRaceControlFailed(friendlyError(l10n, err)));
        });
        return;
      }
    } finally {
      if (mounted) setState(() => _raceBusy = false);
    }
    if (!mounted || inst != _shownInstance || !_dateRead) return;
    final issues = racePreflight([
      for (final c in courses)
        PreflightCourse(
          id: c.id,
          startGate: c.startGate,
          finishGate: c.finishGate,
          hasFinishPoint: c.finishLat != null && c.finishLng != null,
          selfCross: c.finishLineSelfCross,
          route: null,
        ),
    ], _raceMode);
    final names = {for (final c in courses) c.id: c.name};
    final go =
        await confirmRacePreflight(context, issues, (id) => names[id] ?? '');
    if (go && mounted) await _raceMutation(_RaceAction.arm, inst);
  }

  /// The course on the viewer's own RSVP for the occurrence on screen.
  String? get _myCourseId {
    final uid = widget.social.currentUserId;
    if (uid == null) return null;
    for (final a in _attendees) {
      if (a.userId == uid) return a.courseId;
    }
    return null;
  }

  bool get _viewerGoing {
    final uid = widget.social.currentUserId;
    return uid != null &&
        _attendees.any((a) => a.userId == uid && a.status == 'going');
  }

  /// Ask which course to run. Null when dismissed — the caller then writes
  /// nothing, so a runner never lands on a course they did not choose.
  Future<String?> _pickCourse() {
    final l10n = AppLocalizations.of(context);
    final current = _myCourseId;
    return showDialog<String>(
      context: context,
      builder: (ctx) => OptionDialog(
        title: l10n.eventCoursePickTitle,
        options: [
          for (final c in _courses)
            SimpleDialogOption(
              key: Key('course-option-${c.id}'),
              onPressed: () => Navigator.pop(ctx, c.id),
              child: Row(
                children: [
                  Icon(
                    c.id == current
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(c.name)),
                  if (c.distanceM != null)
                    Text(formatDistanceForPref(c.distanceM!)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _changeCourse() => _whileAnswering(_sendCourseChange);

  Future<void> _sendCourseChange() async {
    final e = _event;
    final inst = _activeInstance;
    if (e == null || inst == null || _busy) return;
    final picked = await _pickCourse();
    if (picked == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await _sendRsvp(e, inst, 'going', courseId: picked);
      await _load();
    } on _NoAnswer {
      if (!mounted) return;
      _sayNoAnswer();
      await _load();
    } catch (err) {
      if (mounted) {
        _sayOutcome(AppLocalizations.of(context).eventCourseChangeFailed);
        unawaited(_checkStillThere());
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _raceBegun => _raceStatus == 'running' || _raceStatus == 'finished';

  /// When a race that has not begun may be armed or started: the hours in
  /// which Arm is the director's next step. Null for a date with no race to
  /// wait for.
  RaceStartWindow? get _raceStartWindow {
    final e = _event;
    final at = _shownInstance;
    if (e == null ||
        at == null ||
        _raceBegun ||
        !isAthleticEventCategory(e.row.category) ||
        _cancelled.contains(at.toUtc())) {
      return null;
    }
    final start =
        _raceSession?.scheduledStartAt ?? _raceSession?.windowOpensAt ?? at;
    return (
      from: start.subtract(eventCourseRunIdleLead),
      until: start.add(eventCourseRunAfter),
    );
  }

  /// A polled answer with no race is also what a hidden event gives, so it
  /// counts only when the event itself could be read.
  Future<bool> _raceAnswered(_RaceSessionRead race) async =>
      race.row != null || await _look() == true;

  /// The race of the date on screen, before it begins. A failure leaves it as
  /// it was.
  Future<bool> _askRace() async {
    final e = _event;
    final at = _shownInstance;
    if (!mounted || e == null || at == null) return true;
    final raceSeq = ++_raceSeq;
    final race = await _readRaceSession(e.row.id, at);
    if (race.failed) return false;
    if (!await _raceAnswered(race)) return _gone;
    if (!mounted || _shownInstance != at) return true;
    final frozenAt = _raceSession?.coursesFrozenAt;
    setState(() => _takeRaceSession(race, at, raceSeq));
    if (_raceSession?.coursesFrozenAt != frozenAt) {
      unawaited(_loadFrozenCourses());
    }
    return true;
  }

  /// The results of the date on screen, and the race row, which realtime may
  /// have missed. A race that cannot be read stays as it was. False when the
  /// results were not read.
  Future<bool> _askResults() async {
    final e = _event;
    final at = _shownInstance;
    if (!mounted || e == null || at == null) return true;
    final turn = _resultsTurns.begin();
    final raceSeq = ++_raceSeq;
    try {
      final raceLater = _readRaceSession(e.row.id, at);
      final results = await widget.social
          .fetchEventResults(e.row.id, at)
          .timeout(kBackendLoadTimeout);
      final race = await raceLater;
      if (!race.failed && !await _raceAnswered(race)) {
        return _gone ||
            !mounted ||
            _shownInstance != at ||
            !_resultsTurns.fails(turn);
      }
      if (!mounted || _shownInstance != at) return true;
      setState(() {
        if (_resultsTurns.draws(turn)) _results = results;
        _resultsTurns.clears(turn);
        if (!race.failed) _takeRaceSession(race, at, raceSeq);
      });
      return true;
    } catch (err) {
      debugPrint('EventDetailScreen results poll failed: ${safeErrorLabel(err)}');
      // A read begun since that has been drawn speaks for itself.
      return !mounted || _shownInstance != at || !_resultsTurns.fails(turn);
    }
  }

  void _checkResultsAgain() {
    setState(_resultsPoll.restart);
    unawaited(_load());
  }

  void _onRealtimeChange(EventPageChange change) => switch (change.part) {
        EventPagePart.ownPlace => unawaited(_ownPlaceChanged(change.place)),
        EventPagePart.places => _placesReads.changed(),
        EventPagePart.race => _raceReads.changed(),
      };

  /// An answer given here comes back as a change, and the page is read after
  /// it anyway. That read is enough when it shows the place just as the change
  /// left it; anything else was changed by somebody, or not read (decisions
  /// § 3502).
  Future<void> _ownPlaceChanged(ViewerPlace? place) async {
    final answering = _answering;
    if (answering != null) await answering.future;
    if (!mounted || (place != null && _answerShown(place))) return;
    _pageReads.changed();
  }

  /// Whether [place] is the last answer given here, and a page load begun after
  /// the server took it shows it.
  bool _answerShown(ViewerPlace place) {
    final a = _myAnswer;
    final e = _event;
    final uid = widget.social.currentUserId;
    if (a == null ||
        e == null ||
        a.uid != uid ||
        a.status != place.status ||
        !a.at.isAtSameMomentAs(place.at) ||
        a.at != _shownInstance ||
        _eventLandedSeq <= a.seq ||
        _landedSeq <= a.seq) {
      return false;
    }
    if (a.at == e.nextInstanceStart && e.viewerRsvp != place.status) {
      return false;
    }
    AttendeeView? mine;
    for (final other in _attendees) {
      if (other.userId == uid) mine = other;
    }
    if (mine == null) return place.status == null;
    final offer = mine.offerExpiresAt;
    final placeOffer = place.offerExpiresAt;
    return mine.status == place.status &&
        mine.courseId == place.courseId &&
        mine.attendance == place.attendance &&
        (offer == null || placeOffer == null
            ? offer == placeOffer
            : offer.isAtSameMomentAs(placeOffer));
  }

  Future<void> _whileAnswering(Future<void> Function() answer) async {
    if (_answering != null) return answer();
    final done = _answering = Completer<void>();
    try {
      await answer();
    } finally {
      _answering = null;
      done.complete();
    }
  }

  /// Not waited for: page loads are numbered, so a slow one holds up nothing.
  Future<void> _readPageAgain() async {
    final landed = _eventLandedSeq;
    unawaited(_load().then((_) {
      if (mounted && _covered && landed == _eventLandedSeq) {
        _pageReads.changed();
      }
    }));
  }

  /// A read behind realtime was not answered. Over another page it is asked
  /// again on the way back, and said now otherwise.
  void _changeUnread(ChangeReads reads) {
    if (!mounted) return;
    if (_covered) {
      reads.changed();
    } else {
      _sayLoadFailed(_readSeq, _EventLoadError.generic);
    }
  }

  /// Who is going, and the called-off dates, which realtime does not carry.
  /// Everything else on the page stays as it was read.
  Future<void> _readChangedPlaces() async {
    final e = _event;
    final at = _shownInstance;
    if (!mounted || e == null || at == null) return;
    if (_gone) return _checkStillThere();
    if (!_dateRead) {
      _placesReads.changed();
      return;
    }
    // Later than every read begun so far, and not itself a page load, whose
    // failure it would otherwise silence.
    final seq = _readSeq + 1;
    unawaited(_loadRefunds());
    final List<AttendeeView> attendees;
    final Set<DateTime>? cancelled;
    try {
      // Each under its own limit: dates that stall or fail are dates not
      // read, and the places that did answer are still drawn.
      (attendees, cancelled) = await (
        widget.social.fetchAttendees(e.row.id, at).timeout(kBackendLoadTimeout),
        _cancelledOrUnread(e.row.id),
      ).wait;
    } catch (err) {
      debugPrint('EventDetailScreen attendees read failed: '
          '${safeErrorLabel(err)}');
      if (_readSeq < seq) _changeUnread(_placesReads);
      return;
    }
    if (!mounted) return;
    // A deleted, hidden or moved event answers with nobody too, and only the
    // whole page tells them apart.
    if (attendees.isEmpty) {
      _pageReads.changed();
      return;
    }
    if (_shownInstance != at) {
      _placesReads.changed();
      return;
    }
    final event = _event;
    if (event == null || _landedSeq >= seq || _eventLandedSeq >= seq) return;
    setState(() {
      _placesSeq = seq;
      _attendees = attendees;
      if (cancelled != null) {
        _cancelledSeq = seq;
        _takeCancelled(event, cancelled, DateTime.now(), seq);
      } else {
        // The dates last read stay drawn; an older page read that did read
        // them may still land, so the sequence is not taken.
        _cancellationsKnown = false;
      }
      _drawMyAnswer(seq);
    });
    unawaited(_loadCourseTimes());
  }

  Future<Set<DateTime>?> _cancelledOrUnread(String eventId) async {
    try {
      return await widget.social
          .fetchCancelledInstances(eventId)
          .timeout(kBackendLoadTimeout);
    } catch (err) {
      debugPrint('EventDetailScreen called-off dates read failed: '
          '${safeErrorLabel(err)}');
      return null;
    }
  }

  /// The race of the date on screen, and its results once it has begun.
  Future<void> _readChangedRace() async {
    final e = _event;
    final at = _shownInstance;
    if (!mounted || e == null || at == null) return;
    if (_gone) return _checkStillThere();
    if (!_dateRead) {
      _raceReads.changed();
      return;
    }
    final eventLanded = _eventLandedSeq;
    final raceSeq = ++_raceSeq;
    final race = await _readRaceSession(e.row.id, at);
    if (!race.failed && !await _raceAnswered(race)) {
      if (!mounted || _gone) return;
      eventLanded == _eventLandedSeq
          ? _changeUnread(_raceReads)
          : _raceReads.changed();
      return;
    }
    if (!mounted) return;
    if (_shownInstance != at || (race.failed && _covered)) {
      _raceReads.changed();
      return;
    }
    final frozenAt = _raceSession?.coursesFrozenAt;
    var kept = false;
    setState(() => kept = _takeRaceSession(race, at, raceSeq));
    if (kept) _sayRaceKept(raceSeq);
    if (_raceSession?.coursesFrozenAt != frozenAt) {
      unawaited(_loadFrozenCourses());
    }
    if (race.failed || !_raceBegun) return;
    final landed = _landedSeq;
    final turn = _resultsTurns.begin();
    try {
      final results = await widget.social
          .fetchEventResults(e.row.id, at)
          .timeout(kBackendLoadTimeout);
      if (!mounted || _shownInstance != at || _landedSeq != landed) return;
      setState(() {
        if (_resultsTurns.draws(turn)) _results = results;
        if (_resultsTurns.clears(turn)) _resultsPoll.readElsewhere();
      });
    } catch (err) {
      debugPrint('EventDetailScreen results read failed: '
          '${safeErrorLabel(err)}');
      if (_landedSeq == landed) _changeUnread(_raceReads);
    }
  }

  /// The public `/share/event/{id}` page the calendar entry links back to,
  /// matching web's canonical for the same event.
  String _eventShareUrl(String eventId) =>
      '${resolveWebBaseUrl()}/share/event/$eventId';

  /// L4: a calendar hand-off that can't open says so and leaves the page as it
  /// was. Nothing on this screen depends on it.
  Future<void> _addToCalendar(EventView e, {CalendarSeries? series}) async {
    final opened = await addToDeviceCalendar(
      title: e.row.title,
      start: series?.anchor ?? _activeInstance ?? e.row.startsAt,
      durationMin: e.row.durationMin,
      description: e.row.description,
      location: e.row.meetLabel,
      url: _eventShareUrl(e.row.id),
      rrule: series?.rrule,
      timeZone: series?.timeZone,
    );
    if (!opened && mounted) {
      showTopBanner(
        context,
        AppLocalizations.of(context).clubEventCalendarUnavailable,
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _raceClock?.cancel();
    _resultsPoll.dispose();
    _eventCheck.dispose();
    _pageReads.dispose();
    _placesReads.dispose();
    _raceReads.dispose();
    _outcomeUp?.cancel();
    final channel = _channel;
    if (channel != null) {
      widget.social.unsubscribe(channel);
    }
    _gymStore?.dispose();
    super.dispose();
  }

  /// The picked [dt] could not be read, so the page goes back to the date its
  /// rows belong to, not this one's name over them (decisions § 3442).
  void _dateUnread(int seq, DateTime dt) {
    if (!mounted || seq != _pickSeq) return;
    // A load begun since may have read this date already.
    if (_dateRead && _landedSeq > seq) return;
    setState(() => _activeInstance = _shownInstance);
    unawaited(_loadReturnedPayment());
    final l10n = AppLocalizations.of(context);
    _sayReadFailed(() {
      if (seq != _pickSeq) return;
      showTopBanner(
        context,
        l10n.eventDateLoadError,
        duration: const Duration(seconds: 6),
        actionLabel: l10n.errorStateRetry,
        onAction: () => _pickInstance(dt),
      );
    });
  }

  Future<void> _pickInstance(DateTime dt) async {
    if (!mounted) return;
    final seq = _pickSeq = ++_readSeq;
    final turn = _resultsTurns.begin();
    setState(() {
      _activeInstance = dt;
      _dateDropped = false;
      _returnedPayment = null;
      _returnedPaymentFailed = false;
    });
    final e = _event;
    if (e == null) return;
    final raceSeq = ++_raceSeq;
    final List<AttendeeView> attendees;
    final List<EventResultView> results;
    final _RaceSessionRead? race;
    final raceLater = _readDueRace(e, dt);
    // A hidden event answers every read below with nothing.
    final eventLanded = _eventLandedSeq;
    final looking = _look();
    final looked =
        looking.timeout(const Duration(seconds: 2), onTimeout: () => null);
    final raceDeadline = Completer<void>();
    final timer = Timer(_kRaceDeadline, raceDeadline.complete);
    try {
      (attendees, results, race) = await () async {
        final attendees = await widget.social.fetchAttendees(e.row.id, dt);
        final results = await widget.social.fetchEventResults(e.row.id, dt);
        return (
          attendees,
          results,
          await _raceInTime(raceLater, raceDeadline.future),
        );
      }()
          .timeout(kBackendLoadTimeout);
    } catch (err) {
      debugPrint('EventDetailScreen date read failed: ${safeErrorLabel(err)}');
      _dateUnread(seq, dt);
      return;
    } finally {
      timer.cancel();
    }
    final nothing =
        attendees.isEmpty && results.isEmpty && race?.row == null;
    final there = await (nothing ? looking : looked);
    if (there == null && nothing && !_gone && eventLanded == _eventLandedSeq) {
      _dateUnread(seq, dt);
      return;
    }
    if (there == false || (nothing && _gone)) {
      if (mounted && seq == _pickSeq) {
        setState(() => _activeInstance = _shownInstance);
        unawaited(_loadReturnedPayment());
      }
      return;
    }
    if (!mounted || _activeInstance != dt || seq < _landedSeq) return;
    _landedSeq = seq;
    var raceKept = false;
    setState(() {
      _attendees = attendees;
      if (dt != _shownInstance) _resultsTurns.newDate();
      if (_resultsTurns.draws(turn)) _results = results;
      raceKept = _drawRace(race, raceLater, dt, raceSeq);
      _shownInstance = dt;
      _drawMyAnswer(seq);
    });
    if (raceKept) _sayRaceKept(raceSeq);
    unawaited(_loadFrozenCourses());
    unawaited(_loadCourseTimes());
    unawaited(_loadReturnedPayment());
  }

  /// The going attendees' course times for the occurrence on screen (issue
  /// #1627): this morning's run until the reader picks another, as web's
  /// `courseTimesPickedOccurrence`. An auxiliary read: a failure is a
  /// line with Retry inside the course block, never the screen's error.
  Future<void> _loadCourseTimes() async {
    final e = _event;
    if (e == null || e.parkCourse == null) return;
    final instance = courseTimesPickedOccurrence(
      e.toRecurrence(),
      e.hasLiveOccurrence ? e.nextInstanceStart : null,
      _activeInstance,
      DateTime.now(),
    );
    final seq = ++_courseTimesSeq;
    setState(() {
      _courseTimes = null;
      _courseTimesFailed = false;
    });
    try {
      final times = await widget.social
          .fetchEventCourseTimes(e.row.id, instance)
          .timeout(kBackendLoadTimeout);
      final names = times.isEmpty
          ? const <String, ({String? name, String? avatarUrl})>{}
          : await (_api ??= ApiClient())
              .fetchGroupProfiles([for (final t in times) t.userId])
              .timeout(kBackendLoadTimeout);
      if (!mounted || seq != _courseTimesSeq) return;
      setState(() => _courseTimes = [
            for (final t in times) (
              time: t,
              name: names[t.userId]?.name,
              avatarUrl: names[t.userId]?.avatarUrl,
            ),
          ]);
    } catch (err) {
      debugPrint('event course times: read failed: $err');
      if (!mounted || seq != _courseTimesSeq) return;
      setState(() => _courseTimesFailed = true);
    }
  }

  /// Why the viewer's payment came back. A failed re-read keeps a note that is
  /// already up, for the same person. A failure is only said for an event known
  /// to have a price (decisions § 3456).
  Future<void> _loadReturnedPayment() async {
    final e = _event;
    final at = _activeInstance;
    if (e == null || at == null) return;
    final uid = widget.social.currentUserId;
    final seq = ++_paymentSeq;
    ReturnedPayment? returned;
    var failed = false;
    try {
      returned = await widget.social
          .fetchMyReturnedPayment(e.row.id, at)
          .timeout(kBackendLoadTimeout);
    } catch (err) {
      debugPrint('EventDetailScreen returned payment read failed: $err');
      failed = true;
    }
    if (returned != null) _hasPrice = true;
    if (!mounted || _activeInstance != at || seq < _paymentLandedSeq) return;
    _paymentLandedSeq = seq;
    setState(() {
      if (!failed || uid != _returnedPaymentFor) _returnedPayment = returned;
      _returnedPaymentFor = uid;
      _returnedPaymentFailed = failed && uid != null;
    });
    if (failed && !_hasPrice) await _readPrice(e.row.id);
  }

  /// The refunds of every date of the event, for its organisers. Read whether
  /// or not it has a price: one removed after people paid is still money owed.
  Future<void> _loadRefunds() => _refundsRead = _readRefunds();

  Future<void> _readRefunds() async {
    final e = _event;
    final seq = ++_refundsSeq;
    if (e == null || _club?.isEventOrganiser != true) {
      if (mounted) {
        setState(() {
          _refundOrders = null;
          _refundsFailed = false;
        });
      }
      return;
    }
    List<RefundableOrder>? orders;
    try {
      orders = await widget.social
          .fetchRefundOrders(e.row.id)
          .timeout(kBackendLoadTimeout);
    } catch (err) {
      debugPrint('EventDetailScreen refunds read failed: $err');
    }
    if (!mounted || seq != _refundsSeq) return;
    setState(() {
      if (orders != null) _refundOrders = orders;
      _refundsFailed = orders == null;
    });
  }

  /// Whether the event has a price, read once as the page opens so it is known
  /// if the connection goes, and again when a payment check fails before any
  /// price was seen. Unread, it leaves that failure unsaid.
  Future<void> _readPrice(String eventId) async {
    if (widget.social.currentUserId == null) return;
    try {
      final priced = await widget.social
          .eventHasPrice(eventId)
          .timeout(kBackendLoadTimeout);
      _priceRead = true;
      if (priced && !_hasPrice && mounted) setState(() => _hasPrice = true);
    } catch (err) {
      debugPrint('EventDetailScreen price read failed: $err');
    }
  }

  /// Whether the runner is going to the occurrence that has already started
  /// (issue #1627), for Run this course. A failure says so where the button
  /// would be, and keeps an answer already read for the same occurrence.
  Future<void> _loadGoingStarted(EventView e) async {
    if (e.parkCourse == null) return;
    final started =
        eventCourseStartedOccurrence(e.toRecurrence(), DateTime.now());
    var going = false;
    var failed = false;
    if (started != null) {
      try {
        going = await widget.social
            .fetchViewerGoingTo(e.row.id, started)
            .timeout(kBackendLoadTimeout);
      } catch (err) {
        debugPrint('event course run: going read failed: $err');
        failed = true;
      }
    }
    if (!mounted) return;
    setState(() {
      _goingStarted =
          failed ? _goingStarted && _startedOccurrence == started : going;
      _startedOccurrence = started;
      _goingStartedFailed = failed;
    });
  }

  Future<void> _submitMyTime() async {
    final e = _event;
    final inst = _activeInstance;
    if (e == null || inst == null || !_dateRead || _submittingResult) return;
    if (!await ensureSignedIn(context,
        viewerId: widget.social.currentUserId, onSignedIn: _load)) {
      return;
    }
    if (!mounted) return;
    final picked = await showModalBottomSheet<_SubmitResultChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => _SubmitTimeSheet(social: widget.social),
    );
    if (picked == null || !mounted) return;
    await _submitPickedResult(picked, inst);
  }

  /// The submit half of [_submitMyTime], split out so the failure
  /// banner's Retry can re-send the already-picked result without
  /// re-opening the sheet.
  /// [inst] is the date it was picked for, whatever the page shows by then.
  Future<void> _submitPickedResult(
      _SubmitResultChoice picked, DateTime inst) async {
    final e = _event;
    if (!mounted || e == null || _submittingResult) return;
    setState(() => _submittingResult = true);
    try {
      await _answered(widget.social.submitEventResult(
        eventId: e.row.id,
        instance: inst,
        durationS: picked.durationS,
        distanceM: picked.distanceM,
        runId: picked.runId,
        finisherStatus: picked.finisherStatus,
      ));
      if (mounted) {
        _sayOutcome(AppLocalizations.of(context).eventResultSubmitted);
      }
      await _load();
    } on _NoAnswer {
      if (!mounted) return;
      _sayNoAnswer();
      await _load();
    } catch (err) {
      debugPrint('event submit failed: $err');
      if (mounted) {
        final l10n = AppLocalizations.of(context);
        _sayOutcome(
          l10n.eventSubmitFailed(friendlyError(l10n, err)),
          duration: const Duration(seconds: 6),
          actionLabel: l10n.errorStateRetry,
          onAction: () => _submitPickedResult(picked, inst),
        );
        unawaited(_checkStillThere());
      }
    } finally {
      if (mounted) setState(() => _submittingResult = false);
    }
  }

  Future<void> _removeMyResult() async {
    final e = _event;
    final inst = _activeInstance;
    if (e == null || inst == null || !_dateRead || _submittingResult) return;
    setState(() => _submittingResult = true);
    try {
      await _answered(widget.social.removeEventResult(e.row.id, inst));
      await _load();
    } on _NoAnswer {
      if (!mounted) return;
      _sayNoAnswer();
      await _load();
    } catch (err) {
      debugPrint('event remove result failed: $err');
      if (mounted) {
        final l10n = AppLocalizations.of(context);
        _sayOutcome(l10n.eventRemoveResultFailed(friendlyError(l10n, err)));
        unawaited(_checkStillThere());
      }
    } finally {
      if (mounted) setState(() => _submittingResult = false);
    }
  }

  /// A race director's approve or unverify. An account row goes through the
  /// `approve_event_result` RPC; a bib-only row has no account to key on and
  /// is updated by its id, as on web.
  Future<void> _approveResult(EventResultView r, bool approve) async {
    final e = _event;
    final inst = _activeInstance;
    if (e == null || inst == null || !_dateRead || _resultActionBusy) return;
    final uid = r.userId;
    await _resultAction(() => uid != null
        ? widget.social.approveEventResult(
            eventId: e.row.id, instance: inst, userId: uid, approve: approve)
        : widget.social.approveEventResultById(r.id, approve));
  }

  Future<void> _editResult(EventResultView r) async {
    if (!_dateRead || _resultActionBusy) return;
    final l10n = AppLocalizations.of(context);
    final edit = await showDialog<ResultEdit>(
      context: context,
      builder: (_) => ResultEditDialog(
        result: r,
        name: r.displayName ?? l10n.eventResultRunner,
      ),
    );
    if (edit == null || !mounted) return;
    await _resultAction(() => widget.social.editEventResultAsHost(
          resultId: r.id,
          durationS: edit.durationS,
          priorGunTimeS: r.gunTimeS,
          finisherStatus: edit.finisherStatus,
        ));
  }

  Future<void> _resultAction(Future<void> Function() write) async {
    setState(() => _resultActionBusy = true);
    try {
      await _answered(write());
      await _load();
    } on _NoAnswer {
      if (!mounted) return;
      _sayNoAnswer();
      await _load();
    } catch (err) {
      debugPrint('event result action failed: ${safeErrorLabel(err)}');
      if (mounted) {
        final l10n = AppLocalizations.of(context);
        _sayOutcome(l10n.eventResultActionFailed(friendlyError(l10n, err)));
        unawaited(_checkStillThere());
      }
    } finally {
      if (mounted) setState(() => _resultActionBusy = false);
    }
  }

  /// Arm / GO / End dispatcher. Uses the current `_raceSession`
  /// state to decide which mutation to run. Errors surface as a
  /// snackbar; successful writes leave the realtime channel to push
  /// the UI back into sync (belt-and-suspenders: we also reload on
  /// return in case realtime is slow).
  /// [inst] is the date the button was pressed on.
  Future<void> _raceMutation(_RaceAction action, DateTime inst) async {
    final e = _event;
    if (e == null || !_dateRead || inst != _shownInstance || _raceBusy) return;
    setState(() => _raceBusy = true);
    _raceLandedSeq = ++_raceSeq;
    try {
      final social = widget.social;
      final row = await _answered(switch (action) {
        _RaceAction.arm => social.armRace(
            eventId: e.row.id,
            instance: inst,
            isAutoApprove: _autoApproveOnArm,
          ),
        _RaceAction.go => social.startRace(
            eventId: e.row.id,
            instance: inst,
          ),
        _RaceAction.end => social.endRace(
            eventId: e.row.id,
            instance: inst,
            status: 'finished',
          ),
        _RaceAction.cancel => social.endRace(
            eventId: e.row.id,
            instance: inst,
            status: 'cancelled',
          ),
      });
      if (mounted) {
        _takeRaceWrite(row, inst);
        unawaited(_loadFrozenCourses());
      }
    } catch (err) {
      debugPrint('event race control failed: $err');
      _raceWriteFailed(err);
    } finally {
      if (mounted) setState(() => _raceBusy = false);
    }
  }

  /// It may have landed, or been refused for a race that has moved on, so the
  /// race is read again either way.
  void _raceWriteFailed(Object err) {
    if (!mounted) return;
    if (err is _NoAnswer) {
      _sayNoAnswer();
      unawaited(_retryRaceSession());
      return;
    }
    final l10n = AppLocalizations.of(context);
    _sayOutcome(l10n.eventRaceControlFailed(friendlyError(l10n, err)));
    unawaited(_checkStillThere());
    unawaited(_retryRaceSession(quiet: true));
  }

  void _takeRaceWrite(RaceSessionRow row, DateTime inst) {
    if (!mounted || inst != _shownInstance) return;
    _raceLandedSeq = ++_raceSeq;
    setState(() {
      _raceSession = row;
      _raceSessionFailed = _raceReading = false;
      _armSeq++;
    });
  }

  /// End / Cancel are irreversible and affect every participant, so they
  /// confirm before firing (mirrors the web ConfirmDialog gate). Arm and
  /// GO stay one-tap.
  Future<void> _confirmRaceAction(_RaceAction action) async {
    final isCancel = action == _RaceAction.cancel;
    final e = _event;
    final inst = _activeInstance;
    // End states how many racers it will mark DNF, as web's End does; a
    // count that cannot be read is omitted rather than guessed.
    if (e == null || inst == null || !_dateRead) return;
    final dnf = isCancel
        ? null
        : await widget.social
            .fetchRaceDnfPreview(e.row.id, inst)
            .timeout(const Duration(seconds: 3), onTimeout: () => null);
    if (!mounted || !_dateRead || inst != _shownInstance) return;
    final l10n = AppLocalizations.of(context);
    final ok = await confirmDestructive(
      context,
      title: isCancel ? l10n.eventRaceCancelRace : l10n.eventRaceEnd,
      body: isCancel
          ? l10n.eventRaceCancelConfirmBody
          : dnf != null && dnf > 0
          ? l10n.eventRaceEndConfirmBodyDnf(dnf)
          : l10n.eventRaceEndConfirmBody,
      confirmLabel: isCancel ? l10n.eventRaceCancelRace : l10n.eventRaceEnd,
    );
    if (ok) await _raceMutation(action, inst);
  }

  /// The organiser's edit form (issue #1627), the same one Create opens on
  /// the club page, filled from this event. Mirrors web's Edit event modal.
  Future<void> _openEdit(EventView e, ClubView club) async {
    final saved = await showEventFormSheet(
      context,
      social: widget.social,
      clubId: e.row.clubId,
      clubIsPublic: club.row.isPublic ?? true,
      existing: e.row,
    );
    if (saved == null || !mounted) return;
    _sayOutcome(AppLocalizations.of(context).eventEditUpdated);
    await _load();
  }

  /// Every answer this page writes goes through here. A called-off occurrence
  /// is said to be so and nothing but a decline is sent (decisions § 3173).
  /// The page's own cancellations answer, read at the send because a reload
  /// can land while the course picker is open; when they could not be read it
  /// asks again, and a check that fails throws like a failed write. The server
  /// refuses it too, for a run called off since (decisions § 3176).
  Future<void> _sendRsvp(EventView e, DateTime inst, String status,
      {String? courseId}) async {
    var calledOff = status != 'declined' &&
        (_cancellationsKnown
            ? _cancelled.contains(inst.toUtc())
            : await widget.social
                .isOccurrenceCalledOff(e.row.id, inst)
                .timeout(kBackendLoadTimeout));
    if (!calledOff) {
      try {
        final stored = await _answered(widget.social
            .rsvpEvent(e.row.id, status, inst, courseId: courseId));
        _answerLanded(inst, stored ?? status, courseId: courseId);
      } catch (err) {
        if (isDateGoneRefusal(err)) {
          // Dropped, so the caller's reload lands on the event's next date.
          _dateDropped = true;
          if (mounted) {
            _sayOutcome(
              AppLocalizations.of(context).eventOccurrenceMoved,
              duration: const Duration(seconds: 6),
            );
          }
          return;
        }
        if (!isCalledOffRefusal(err)) rethrow;
        calledOff = true;
      }
    }
    if (calledOff && mounted) {
      _sayOutcome(
        AppLocalizations.of(context).eventOccurrenceCancelled,
        duration: const Duration(seconds: 6),
      );
    }
  }

  /// Whether an answer that leaves [inst] may be sent. On an event with a
  /// price, one with an order behind it is refused here and sent to the web,
  /// where cancelling handles the money. A free place taken before the event
  /// had a price is asked about, since coming back would cost (decisions
  /// § 3480), unless [confirmed] says the runner already said yes. A date the
  /// page has not read may have such a place. Throws when the orders cannot be
  /// read.
  Future<_Leave> _mayLeave(EventView e, DateTime inst,
      {required bool confirmed}) async {
    final kept = confirmed ? _Leave.confirmed : _Leave.yes;
    if (!_priceRead) await _readPrice(e.row.id);
    if (_priceRead && !_hasPrice) return kept;
    final held = await widget.social
        .holdsEventOrder(e.row.id, inst)
        .timeout(kBackendLoadTimeout);
    if (!mounted) return _Leave.no;
    final l10n = AppLocalizations.of(context);
    if (held) {
      _sayPaidPlace(e);
      return _Leave.no;
    }
    final next = inst == e.nextInstanceStart;
    final going = inst == _shownInstance
        ? _viewerGoing || (next && e.viewerRsvp == 'going')
        : !next || e.viewerRsvp == 'going';
    if (confirmed || !_hasPrice || !going) return kept;
    final yes = await confirmDestructive(
      context,
      title: l10n.eventGiveUpPlaceTitle,
      body: l10n.eventGiveUpPlaceBody,
      confirmLabel: l10n.eventGiveUpPlaceConfirm,
    );
    return yes ? _Leave.confirmed : _Leave.no;
  }

  void _sayPaidPlace(EventView e) {
    final l10n = AppLocalizations.of(context);
    _sayOutcome(
      l10n.eventPaidCancelOnWeb,
      duration: const Duration(seconds: 8),
      actionLabel: l10n.eventPaidCancelOnWebOpen,
      onAction: () => _claimOnWeb(e),
    );
  }

  /// [again] is what a failed press meant, for its Retry: the page may show
  /// another date or answer by then. Its `confirmed` is that the runner said
  /// yes to giving the place up.
  Future<void> _rsvp(String status,
          {({DateTime at, bool clear, bool confirmed})? again}) =>
      _whileAnswering(() => _sendAnswer(status, again));

  Future<void> _sendAnswer(String status,
      ({DateTime at, bool clear, bool confirmed})? again) async {
    final e = _event;
    final inst = again?.at ?? _activeInstance;
    if (!mounted || e == null || inst == null || _busy) return;
    // A press is "take it back" or "send it" by the answer on screen, so one
    // that was not read sends nothing (decisions § 3634).
    if (again == null && _answerUnread(e)) return;
    if (!await ensureSignedIn(context,
        viewerId: widget.social.currentUserId, onSignedIn: _load)) {
      return;
    }
    if (!mounted) return;
    // If user taps the same status they already have for the NEXT instance,
    // clear it. Otherwise (or for non-next instances) write the RSVP.
    final isSameNext = again?.clear ??
        (inst == e.nextInstanceStart && e.viewerRsvp == status);
    // Going to a race means going on a course: with several, the runner
    // picks one here, so the start line knows which finish to watch for.
    String? courseId;
    if (status == 'going' &&
        !isSameNext &&
        !_coursesRead &&
        isAthleticEventCategory(e.row.category)) {
      setState(() => _busy = true);
      final read = await _loadCourses(e.row.id);
      if (!mounted) return;
      setState(() => _busy = false);
      if (!read) {
        final l10n = AppLocalizations.of(context);
        _sayOutcome(
          l10n.eventRsvpFailed(l10n.eventCoursesLoadFailed),
          duration: const Duration(seconds: 6),
          actionLabel: l10n.errorStateRetry,
          onAction: () => _rsvp(status,
              again: (at: inst, clear: false, confirmed: false)),
        );
        return;
      }
    }
    if (status == 'going' &&
        !isSameNext &&
        isAthleticEventCategory(e.row.category) &&
        _courses.isNotEmpty) {
      if (_courses.length == 1) {
        courseId = _courses.single.id;
      } else {
        courseId = await _pickCourse();
        if (courseId == null || !mounted) return;
      }
    }
    var confirmed = again?.confirmed ?? false;
    setState(() => _busy = true);
    try {
      if (isSameNext || status != 'going') {
        final leave = await _mayLeave(e, inst, confirmed: confirmed);
        if (leave == _Leave.no) {
          if (mounted) setState(() => _busy = false);
          return;
        }
        confirmed = leave == _Leave.confirmed;
      }
      if (!mounted) return;
      if (isSameNext) {
        await _answered(widget.social.clearRsvp(e.row.id, inst));
        _answerLanded(inst, null);
      } else {
        await _sendRsvp(e, inst, status, courseId: courseId);
      }
    } on _NoAnswer {
      if (!mounted) return;
      _sayNoAnswer();
      // Held until the check answers, so a second press cannot take back an
      // answer that landed.
      await _load();
      if (mounted) setState(() => _busy = false);
      return;
    } catch (err) {
      // Paid for before the price came off, so the check above let it through
      // (decisions § 3488).
      if (isPaidPlaceRefusal(err)) {
        if (!mounted) return;
        _sayPaidPlace(e);
        await _load();
        if (mounted) setState(() => _busy = false);
        return;
      }
      // RSVP is the primary action, so its failure says why (offline, signed
      // out, refused) and offers Retry only where a retry can succeed — not a
      // blanket "Please try again" (issue #1374 FS-9).
      debugPrint('EventDetail._rsvp failed: $err');
      if (mounted) {
        setState(() => _busy = false);
        final l10n = AppLocalizations.of(context);
        final retryable = switch (classifyAuthError(err)) {
          AuthErrorKind.offline || AuthErrorKind.generic => true,
          _ => false,
        };
        _sayOutcome(
          l10n.eventRsvpFailed(friendlyError(l10n, err)),
          duration: const Duration(seconds: 6),
          actionLabel: retryable ? l10n.errorStateRetry : null,
          onAction: retryable
              ? () => _rsvp(status,
                  again: (at: inst, clear: isSameNext, confirmed: confirmed))
              : null,
        );
        unawaited(_checkStillThere());
      }
      return;
    }
    // The RSVP landed, or was refused and said so; a failed reload after it is not a
    // failed RSVP.
    try {
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _markAttendance(
      String userId, String? current, String value) async {
    final e = _event;
    final inst = _activeInstance;
    if (e == null ||
        inst == null ||
        !_dateRead ||
        _markingAttendance != null) {
      return;
    }
    // Toggle off when the host taps the already-set state.
    final next = current == value ? null : value;
    setState(() => _markingAttendance = userId);
    try {
      // Scope the mark to the occurrence in view — a recurring event keeps a
      // distinct attendee row per instance_start.
      await _answered(
          widget.social.markAttendance(e.row.id, userId, inst, next));
      if (mounted && inst == _shownInstance) {
        setState(() {
          _attendees = [
            for (final a in _attendees)
              if (a.userId == userId)
                AttendeeView(
                  userId: a.userId,
                  status: a.status,
                  displayName: a.displayName,
                  avatarUrl: a.avatarUrl,
                  attendance: next,
                )
              else
                a,
          ];
        });
      }
    } on _NoAnswer {
      if (!mounted) return;
      _sayNoAnswer();
      await _load();
    } catch (_) {
      if (mounted) {
        _sayOutcome(AppLocalizations.of(context).eventAttendanceFailed);
        unawaited(_checkStillThere());
      }
    } finally {
      if (mounted) setState(() => _markingAttendance = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    // An idempotent start or stop of the panel's clock tick; no rebuild.
    _syncRaceClock();
    final startWindow = _raceStartWindow;
    _resultsPoll.follow(
      _dateRead && !_gone && (_raceBegun || startWindow != null)
          ? _shownInstance!.toIso8601String()
          : null,
      finished: _raceStatus == 'finished',
      startWindow: startWindow,
    );
    _eventCheck.follow(_gone ? null : _event?.row.id, finished: false);
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    if (_loading) {
      return DetailPage.placeholder(
        child: contentColumn(
          context,
          SectionedDetailSkeleton(
            label: l10n.commonLoading,
            hasAction: true,
            hasLeading: true,
          ),
        ),
      );
    }
    if (_loadError != null) {
      return DetailPage.placeholder(
        child: AppErrorState(
          message: _loadErrorCopy(l10n, _loadError!),
          onRetry: _load,
        ),
      );
    }
    final e = _event;
    if (e == null) {
      return DetailPage.placeholder(
        child: EmptyState(
          icon: Icons.event_busy,
          title: l10n.eventNotFound,
        ),
      );
    }
    final desc = describeRecurrence(e.freq, e.byday, l10n, activeLocaleTag);
    final active = _activeInstance!;
    final isMember = _club?.isMember == true;
    // Slice E: class / social events are attendance-only — no course, no race,
    // no leaderboard. isAthleticEventCategory is the single source of truth.
    final athletic = isAthleticEventCategory(e.row.category);
    // Host-only attendance marking (instructor_business.md M6): the organiser
    // of a `class` event records who showed up. Non-hosts see it read-only.
    final canMarkAttendance = canMarkEventAttendance(_club, e.row.category);

    final clubName = _club?.row.name;
    final locale = localeToTag(Localizations.localeOf(context));
    final viewerId = widget.social.currentUserId;
    final hostCancel = _hostCancelOffers(e, active);
    return DetailPage(
      title: e.row.title,
      moreTooltip: l10n.commonMore,
      pinned: const [
        HelpButton(routes: ['/clubs/[slug]/events/[id]']),
      ],
      actions: [
        if (_club case final club? when club.isEventOrganiser)
          AppBarAction(
            key: const Key('event-edit'),
            icon: const Icon(Icons.edit_outlined),
            label: l10n.eventEditTitle,
            onPressed: _gone ? null : () => _openEdit(e, club),
          ),
        if (hostCancel.active)
          AppBarAction(
            key: const Key('cancel-occurrence'),
            icon: const Icon(Icons.event_busy),
            label: e.freq != null
                ? l10n.eventCancelOccurrence
                : l10n.eventCancelEvent,
            destructive: true,
            onPressed:
                _cancelBusy || _gone ? null : () => _cancelActive(e, active),
          ),
        if (hostCancel.series)
          AppBarAction(
            key: const Key('cancel-series'),
            icon: const Icon(Icons.event_repeat),
            label: l10n.eventCancelSeries,
            destructive: true,
            onPressed: _cancelBusy || _gone ? null : () => _cancelSeries(e),
          ),
        if (viewerId != null && e.row.authorId != viewerId)
          AppBarAction(
            icon: const Icon(Icons.flag_outlined),
            label: l10n.reportTitleEvent,
            destructive: true,
            onPressed: () => showReportSheet(
              context,
              api: _api ??= ApiClient(),
              targetKind: 'event',
              targetId: e.row.id,
            ),
          ),
      ],
      body: contentColumn(
        context,
        SectionScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
          children: [
            if (_gone) ...[
              const SizedBox(height: 12),
              AppErrorState.inline(
                key: const Key('event-gone'),
                icon: Icons.event_busy,
                message: l10n.eventGone,
                onRetry: _checkGoneAgain,
              ),
            ],
            DetailHero(
              key: const Key('event-hero'),
              title: e.row.title,
              padding: const EdgeInsets.only(top: 12, bottom: 4),
              parent: clubName == null
                  ? null
                  : DetailParentChip(
                      key: const Key('event-club-link'),
                      icon: Icons.groups_outlined,
                      label: clubName,
                      onPressed: _openClub,
                    ),
              badges: [
                if (e.row.isPublic == false)
                  StatusPill(
                    label: l10n.clubEventMembersOnly,
                    foreground: theme.colorScheme.onSurfaceVariant,
                    fill: theme.colorScheme.surfaceContainerHighest,
                    icon: Icons.lock_outline,
                  ),
              ],
              meta: [
                if (e.freq != null)
                  DetailMeta(icon: Icons.autorenew, text: desc),
                DetailMeta(
                  icon: Icons.calendar_today,
                  text: e.row.durationMin == null
                      ? fmtEventDate(active, locale)
                      : '${fmtEventDate(active, locale)} · '
                          '${l10n.eventDurationMin(e.row.durationMin!)}',
                ),
                if (e.row.meetLabel != null)
                  DetailMeta(icon: Icons.place, text: e.row.meetLabel!),
              ],
              status: !_canRsvp
                  ? null
                  : _answerUnread(e)
                      ? AppErrorState.inline(
                          key: const Key('event-answer-unread'),
                          message: l10n.clubDetailGoingUnread,
                          onRetry: _rereadAnswer,
                        )
                      : _currentRsvp(e) == 'waitlisted'
                          ? _waitlistedStatus(theme, l10n)
                          : null,
              cta: _canRsvp ? _rsvpCta(l10n, e) : null,
            ),
            if (!_cancellationsKnown && !_gone) ...[
              const SizedBox(height: 8),
              AppErrorState.inline(
                key: const Key('event-dates-unread'),
                message: l10n.clubDetailCancellationsUnread,
                onRetry: _load,
              ),
            ],
            if (_meetPoint case final mp?) ...[
              const SizedBox(height: 10),
              EventMeetPoint(lat: mp.lat, lng: mp.lng, label: e.row.meetLabel),
            ],
            if (!athletic &&
                e.row.category == 'class' &&
                (e.row.discipline?.trim().isNotEmpty ?? false)) ...[
              const SizedBox(height: 12),
              EventDisciplineLabel(discipline: e.row.discipline!.trim()),
            ],
            if (_canLogAsWorkout) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: ElevatedButton.icon(
                  key: const Key('log-as-workout'),
                  onPressed: _logAsWorkout,
                  icon: const Icon(Icons.fitness_center, size: 18),
                  label: Text(l10n.clubEventLogAsWorkout),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.clubEventLogAsWorkoutHint,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (e.row.category == 'class' &&
                (_gymRoutine != null ||
                    _gymRoutineRead == _ContentRead.failed ||
                    _club?.isEventOrganiser == true)) ...[
              const SizedBox(height: 12),
              _buildGymRoutineCard(
                theme,
                l10n,
                e,
                isOrganiser: _club?.isEventOrganiser == true,
              ),
            ],
            if (e.row.category == 'class' &&
                (_sessionExpansion != null ||
                    _sessionPlanRead == _ContentRead.failed ||
                    _club?.isEventOrganiser == true)) ...[
              const SizedBox(height: 12),
              _buildSessionPlanCard(
                theme,
                l10n,
                e,
                isOrganiser: _club?.isEventOrganiser == true,
              ),
            ],
            if (e.row.description != null && e.row.description!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(e.row.description!, style: theme.textTheme.bodyMedium),
            ],
            const SizedBox(height: 16),
            if (_instances.length > 1) ...[
              Text(
                l10n.eventPickOccurrence,
                style: theme.textTheme.labelSmall?.copyWith(
                  letterSpacing: 0.8,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final dt in _instances)
                    wrappingChoiceChip(
                      checkmark: false,
                      label: formatDateShort(
                          dt, localeToTag(Localizations.localeOf(context))),
                      selected: dt == _activeInstance,
                      onSelected: (_) => _pickInstance(dt),
                    ),
                ],
              ),
              const SizedBox(height: 16),
            ],
            if (_instances.isEmpty &&
                isSeriesCancelled(e.toRecurrence(), _cancelled) &&
                !_cancelled.contains(active.toUtc())) ...[
              _cancelledBanner(theme, l10n.eventSeriesWasCancelled,
                  key: const Key('series-cancelled')),
              const SizedBox(height: 12),
            ],
            if (_returnedPayment case final returned?) ...[
              _returnedPaymentNote(theme, l10n, returned),
              const SizedBox(height: 12),
            ] else if (_returnedPaymentFailed && _hasPrice) ...[
              AppErrorState.inline(
                key: const Key('returned-payment-error'),
                message: l10n.eventPaymentCheckFailed,
                onRetry: _loadReturnedPayment,
              ),
              const SizedBox(height: 12),
            ],
            if (_activeInstance != null &&
                _cancelled.contains(_activeInstance!.toUtc()))
              // A cancelled occurrence reached by a direct link (the picker
              // already hides it): say so and withhold the RSVP controls rather
              // than letting a member sign up for a run that isn't happening.
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(Icons.event_busy,
                        size: 18, color: theme.colorScheme.onErrorContainer),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        e.freq == null
                            ? l10n.eventEventCancelled
                            : l10n.eventOccurrenceCancelled,
                        style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onErrorContainer),
                      ),
                    ),
                  ],
                ),
              ),
            if (athletic && _courses.isNotEmpty) ...[
              const SizedBox(height: 16),
              _buildCourses(theme),
            ] else if (athletic && _coursesFailed) ...[
              const SizedBox(height: 16),
              AppErrorState.inline(
                key: const Key('event-courses-error'),
                message: l10n.eventCoursesLoadFailed,
                onRetry: () => _loadCourses(e.row.id),
              ),
            ],
            ..._buildWaitlistOffer(theme, e),
            ..._buildCalendarActions(theme, e),
            ..._buildHostReinstate(e),
            ..._buildRefunds(e),
            if (athletic && e.parkCourse != null) ...[
              const SizedBox(height: 16),
              EventParkCourseBlock(
                course: e.parkCourse!,
                ownDistanceM: e.row.distanceM,
                onOpen: () => _open
                    .openOnce(() => _openParkCourse(e.parkCourse!)),
                onRun: _courseRunOffered(e)
                    ? () => loadEventParkCourseIntoRecorder(
                          context,
                          api: _api ??= ApiClient(),
                          courseId: e.parkCourse!.id,
                          busy: (v) {
                            if (mounted) setState(() => _loadingCourseRun = v);
                          },
                        )
                    : null,
                runBusy: _loadingCourseRun,
                runFilled: _racePrimary == null,
                times: _courseTimes,
                timesFailed: _courseTimesFailed,
                onRetryTimes: _loadCourseTimes,
                onOpenRun: (runId) => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    settings: ScreenName.publicRun.settings,
                    builder: (_) => PublicRunScreen(
                        api: _api ??= ApiClient(), runId: runId),
                  ),
                ),
              ),
            ],
            if (athletic &&
                _goingStartedFailed &&
                e.parkCourse != null &&
                eventCourseClosure(e.parkCourse!) == null &&
                !_courseRunOffered(e)) ...[
              const SizedBox(height: 8),
              AppErrorState.inline(
                key: const Key('going-started-error'),
                message: l10n.eventGoingCheckFailed,
                onRetry: () => _loadGoingStarted(e),
              ),
            ],
            if (athletic &&
                (e.row.distanceM != null || e.row.paceTargetSec != null)) ...[
              const SizedBox(height: 16),
              Wrap(
                spacing: 24,
                runSpacing: 8,
                children: [
                  if (e.row.distanceM != null)
                    _metric(theme, l10n.runStatDistance,
                        formatDistanceForPref(e.row.distanceM!)),
                  if (e.row.paceTargetSec != null)
                    _metric(theme, l10n.eventTargetPace,
                        formatPaceForPref(e.row.paceTargetSec!)),
                ],
              ),
            ],
            if (athletic &&
                _dateRead &&
                _club?.isRaceDirector != true &&
                _raceMode == SessionStartMode.selfTimed &&
                _raceStatus == 'running') ...[
              const SizedBox(height: 24),
              _buildSelfTimedParticipant(theme),
            ],
            if (athletic && _club?.isRaceDirector == true) ...[
              const SizedBox(height: 24),
              if (_dateRead) ...[
                _buildRaceControl(theme, active),
                const SizedBox(height: 12),
              ],
              OutlinedButton.icon(
                onPressed: _gone
                    ? null
                    : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            settings: ScreenName.checkpointCheckin.settings,
                            builder: (_) => CheckpointCheckinScreen(
                              eventId: e.row.id,
                              instanceStart: active,
                            ),
                          ),
                        ),
                icon: const Icon(Icons.where_to_vote_outlined),
                label: Text(l10n.checkpointCheckinAction),
              ),
            ],
            EventPhotos(
              api: ApiClient(),
              eventId: e.row.id,
              instanceStart: active,
              canAdd: widget.social.currentUserId != null,
              readOnly: _gone,
              currentUserId: widget.social.currentUserId,
              myEventRunId: _myEventRunId(),
              fetchWindowRuns: () =>
                  widget.social.fetchRunsForEventPhoto(active),
            ),
            const SizedBox(height: 24),
            FundraiserSection(social: widget.social, eventId: e.row.id),
            Text(
              l10n.eventAttendees(_attendees.length),
              style: theme.textTheme.labelSmall?.copyWith(
                letterSpacing: 0.8,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            if (_attendees.isEmpty)
              Text(
                l10n.eventNoRsvps,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              for (final a in _attendees)
                _attendeeRow(theme, l10n, a, canMarkAttendance),
            if (athletic) ...[
              const SizedBox(height: 24),
              if (_resultsPoll.note case final note?)
                AppErrorState.inline(
                  key: const Key('event-results-stale'),
                  message: switch (note) {
                    RaceResultsNote.failed => l10n.eventResultsLoadFailed,
                    RaceResultsNote.ended => l10n.eventResultsCheckEnded,
                    RaceResultsNote.endedFailed => l10n.commonSentencePair(
                        withoutFinalStop(l10n.eventResultsLoadFailed),
                        l10n.eventResultsCheckEnded),
                  },
                  onRetry: _checkResultsAgain,
                ),
              EventResultsSection(
                results: _results,
                myUserId: widget.social.currentUserId,
                submitting: _submittingResult,
                onSubmit: _dateRead && !_gone ? _submitMyTime : null,
                onRemove: _dateRead && !_gone ? _removeMyResult : null,
                eventTitle: e.row.title,
                clubName: _club?.row.name,
                certificateDate: _activeInstance ?? e.row.startsAt,
                courses: _courses,
                moderation: _club?.isRaceDirector == true
                    ? ResultModeration(
                        busy: _resultActionBusy || !_dateRead || _gone,
                        onApprove: _approveResult,
                        onEdit: _editResult,
                      )
                    : null,
              ),
            ],
            if (isMember) ...[
              const SizedBox(height: 24),
              _AdminUpdateComposer(
                enabled: !_gone,
                onSubmit: (body) async {
                  try {
                    await widget.social.createPost(
                      clubId: _club!.row.id,
                      eventId: e.row.id,
                      eventInstanceStart: e.freq != null ? active : null,
                      body: body,
                    );
                  } catch (_) {
                    unawaited(_checkStillThere());
                    rethrow;
                  }
                  if (!mounted) return;
                  showTopBanner(
                      context, AppLocalizations.of(context).eventUpdatePosted);
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// "Add to calendar" for the occurrence on screen, plus "Add whole series"
  /// when the series has an expressible recurrence rule. Withheld for a past or
  /// called-off occurrence — a calendar entry for either is noise — and when
  /// the cancellations could not be read or the event is gone, since the entry
  /// outlives the page.
  List<Widget> _buildCalendarActions(ThemeData theme, EventView e) {
    final active = _activeInstance;
    if (active == null ||
        !_cancellationsKnown ||
        _gone ||
        active.isBefore(DateTime.now()) ||
        _cancelled.contains(active.toUtc())) {
      return const [];
    }
    final l10n = AppLocalizations.of(context);
    final series = _calendarSeries;
    return [
      const SizedBox(height: 16),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            key: const Key('add-to-calendar'),
            onPressed: () => _addToCalendar(e),
            icon: const Icon(Icons.event_available, size: 18),
            label: Text(e.freq == null
                ? l10n.clubEventAddToCalendar
                : l10n.clubEventAddOccurrenceToCalendar),
          ),
          if (series != null)
            OutlinedButton.icon(
              key: const Key('add-series-to-calendar'),
              onPressed: () => _addToCalendar(e, series: series),
              icon: const Icon(Icons.event_repeat, size: 18),
              label: Text(l10n.clubEventAddSeriesToCalendar),
            ),
        ],
      ),
      if (series != null && series.unsubtractedCancellations.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            l10n.clubEventCalendarCancelledNote(
              series.unsubtractedCancellations.length,
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
    ];
  }

  Widget _returnedPaymentNote(
    ThemeData theme,
    AppLocalizations l10n,
    ReturnedPayment returned,
  ) {
    final price = NumberFormat.simpleCurrency(
      locale: Localizations.localeOf(context).toString(),
      name: returned.currency.toUpperCase(),
    ).format(fromMinorUnits(returned.amountCents, returned.currency));
    return Container(
      key: const Key('returned-payment'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(Icons.payments_outlined,
              size: 18, color: theme.colorScheme.onSecondaryContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              switch (returned.reason) {
                'full' => l10n.eventPaymentReturnedFull(price),
                'already_paid' => l10n.eventPaymentReturnedAlreadyPaid(price),
                _ => l10n.eventPaymentReturnedCalledOff(price),
              },
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSecondaryContainer),
            ),
          ),
        ],
      ),
    );
  }

  Widget _cancelledBanner(ThemeData theme, String text, {Key? key}) {
    return Container(
      key: key,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(Icons.event_busy,
              size: 18, color: theme.colorScheme.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }

  /// The viewer's held waitlist seat on a paid occurrence, with its deadline
  /// and the way to claim it (decisions § 1840). Mirrors web's register box:
  /// a waiting place is already shown by the RSVP row, and a lapsed offer
  /// promises nothing.
  List<Widget> _buildWaitlistOffer(ThemeData theme, EventView e) {
    final me = widget.social.currentUserId;
    final active = _activeInstance;
    if (me == null ||
        active == null ||
        !_dateRead ||
        _cancelled.contains(active.toUtc())) {
      return const [];
    }
    AttendeeView? mine;
    for (final a in _attendees) {
      if (a.userId == me) mine = a;
    }
    final state = waitlistOfferState(
      status: mine?.status,
      offerExpiresAt: mine?.offerExpiresAt,
      now: DateTime.now(),
    );
    if (state is! WaitlistOffered) return const [];
    final l10n = AppLocalizations.of(context);
    final locale = localeToTag(Localizations.localeOf(context));
    return [
      const SizedBox(height: 12),
      Container(
        key: const Key('waitlist-offer'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: theme.colorScheme.tertiaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.hourglass_top,
                    size: 18, color: theme.colorScheme.onTertiaryContainer),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.eventWaitlistOfferHeld(
                        formatDateTime(state.deadline.toLocal(), locale)),
                    style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onTertiaryContainer),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              l10n.eventWaitlistOfferClaimHint,
              style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onTertiaryContainer),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              key: const Key('waitlist-claim'),
              onPressed: _gone ? null : () => _claimOnWeb(e),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text(l10n.eventWaitlistOfferClaim),
            ),
          ],
        ),
      ),
    ];
  }

  final _claim = SingleFlight();

  Future<void> _claimOnWeb(EventView e) => _claim.openOnce(() => _openClaim(e));

  Future<void> _openClaim(EventView e) async {
    final slug = _club?.row.slug ?? widget.clubSlug;
    final url = eventWebUrl(slug, e.row.id);
    try {
      final ok = await launchUrl(Uri.parse(url),
          mode: LaunchMode.externalApplication);
      if (!ok && mounted) {
        showTopBanner(
            context, AppLocalizations.of(context).legalCouldNotOpen(url));
      }
    } catch (err) {
      debugPrint('EventDetailScreen claim link failed: $err');
      if (mounted) {
        showTopBanner(
            context, AppLocalizations.of(context).legalCouldNotOpen(url));
      }
    }
  }

  /// What the organiser may do to the occurrence on screen, mirroring web:
  /// call it off (a one-off event is its own single occurrence), cancel the
  /// whole series, or reinstate what was called off. A paid occurrence is
  /// refunded by the server in the same request.
  ({bool reinstate, bool active, bool series}) _hostCancelOffers(
      EventView e, DateTime active) {
    if (_club?.isEventOrganiser != true) {
      return (reinstate: false, active: false, series: false);
    }
    final recurring = e.freq != null;
    final activeCancelled = _cancelled.contains(active.toUtc());
    // An occurrence past the end of a series no longer exists, so reinstating
    // its cancel would bring nothing back (web hides it the same way).
    final until = e.row.recurrenceUntil;
    final pastSeriesEnd = recurring && until != null && active.isAfter(until);
    return (
      reinstate: activeCancelled && !pastSeriesEnd,
      active: !activeCancelled &&
          (recurring ? _instances.isNotEmpty : active.isAfter(DateTime.now())),
      series: recurring && _instances.isNotEmpty,
    );
  }

  /// Reinstate stays on the page beside the cancelled banner it answers; the
  /// two cancels are rows of the app bar menu.
  List<Widget> _buildHostReinstate(EventView e) {
    final active = _activeInstance;
    if (active == null || !_hostCancelOffers(e, active).reinstate) {
      return const [];
    }
    final l10n = AppLocalizations.of(context);
    return [
      const SizedBox(height: 16),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          key: const Key('reinstate-occurrence'),
          onPressed: _cancelBusy || _gone ? null : () => _reinstate(e, active),
          icon: const Icon(Icons.event_available, size: 18),
          label: Text(e.freq != null
              ? l10n.eventReinstateOccurrence
              : l10n.eventReinstateEvent),
        ),
      ),
    ];
  }

  /// Web's Refunds section, to the same people. Which dates are off decides
  /// what is owed, so without them nothing is counted.
  List<Widget> _buildRefunds(EventView e) {
    if (_club?.isEventOrganiser != true) return const [];
    final orders = _refundOrders ?? const <RefundableOrder>[];
    final datesUnread = !_cancellationsKnown && orders.isNotEmpty;
    final rows = datesUnread
        ? const <OccurrenceRefunds>[]
        : occurrenceRefunds(orders, _cancelled);
    final failed = datesUnread || _refundsFailed;
    if (rows.isEmpty && !failed) return const [];
    return [
      const SizedBox(height: 16),
      EventRefundsSection(
        rows: rows,
        failed: failed,
        onReload: datesUnread ? _load : _loadRefunds,
        refundingFor: _refundingFor,
        onRefund:
            _cancelBusy || _gone ? null : (row) => _refundNow(e, row),
      ),
    ];
  }

  /// A cancelled date was confirmed when it was cancelled. A dropped one was
  /// not, and its host may have agreed another date with the people who paid.
  Future<void> _refundNow(EventView e, OccurrenceRefunds row) async {
    if (!row.cancelled) {
      final l10n = AppLocalizations.of(context);
      var ok = false;
      await _open.openOnce(() async {
        ok = await confirmDestructive(
          context,
          title: l10n.eventRefundsConfirmTitle(
            row.state.dropped + row.state.owed,
            formatDowDateShort(row.instanceStart,
                localeToTag(Localizations.localeOf(context))),
          ),
          body: l10n.eventRefundsConfirmBody,
          confirmLabel: l10n.eventRefundsRetry,
        );
      });
      if (!ok || !mounted || _gone) return;
    }
    await _refundAgain(e, row.instanceStart);
  }

  Future<void> _refundAgain(EventView e, DateTime at) async {
    if (_cancelBusy) return;
    setState(() {
      _cancelBusy = true;
      _refundingFor = at;
    });
    try {
      final refunds = await widget.social
          .retryOccurrenceRefunds(e.row.id, at)
          .timeout(kRefundAnswerLimit);
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      if (!refunds.complete) {
        _sayOutcome(
            refunds.dateBackOn
                ? l10n.eventRefundsStopped(refunds.failed)
                : l10n.eventRefundsIncomplete(refunds.failed),
            duration: const Duration(seconds: 6));
      } else if (refunds.refunded > 0) {
        _sayWithReturnedByHand(
            l10n.eventRefundsStarted(refunds.refunded), refunds);
      } else if (refunds.returnedByHand > 0) {
        _sayOutcome(l10n.eventRefundsReturnedByHand(refunds.returnedByHand));
      }
      await _load();
      await _refundsRead;
    } catch (err) {
      debugPrint('EventDetailScreen refund retry failed: $err');
      if (!mounted) return;
      if (err is EventCancelRefused && err.code == dateStillOnRefusal) {
        _sayOutcome(AppLocalizations.of(context).eventRefundsDateBackOn);
        _callOffLanded([at], off: false);
        await _load();
      } else {
        await _cancelFailed(err, message: _refundErrorMessage);
      }
      await _refundsRead;
    } finally {
      if (mounted) {
        setState(() {
          _cancelBusy = false;
          _refundingFor = null;
        });
      }
    }
  }

  /// Asks for confirmation and an optional reason. Null when the organiser
  /// backs out; the (possibly empty) reason otherwise.
  Future<String?> _confirmCancel({
    required String title,
    required String body,
    required String confirmLabel,
  }) async {
    final l10n = AppLocalizations.of(context);
    final reason = TextEditingController();
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => DestructiveAlertDialog(
          scrollable: true,
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(body),
              const SizedBox(height: 8),
              Text(l10n.eventCancelPaidNote,
                  key: const Key('cancel-paid-note')),
              const SizedBox(height: 12),
              TextField(
                controller: reason,
                buildCounter: charLimitCounter(reason, 300),
                maxLines: 2,
                decoration:
                    InputDecoration(labelText: l10n.eventCancelReasonLabel),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(l10n.eventCancelKeep),
            ),
            TextButton(
              key: const Key('cancel-confirm'),
              style: AppButtonStyles.danger(ctx),
              onPressed: () {
                if (refuseTooLong(ctx, [reason])) return;
                Navigator.of(ctx).pop(true);
              },
              child: Text(confirmLabel),
            ),
          ],
        ),
      );
      return ok == true ? reason.text : null;
    } finally {
      reason.dispose();
    }
  }

  Future<void> _cancelActive(EventView e, DateTime active) async {
    final l10n = AppLocalizations.of(context);
    final recurring = e.freq != null;
    final reason = await _confirmCancel(
      title: recurring ? l10n.eventCancelOccurrence : l10n.eventCancelEvent,
      body: recurring
          ? l10n.eventCancelOccurrenceBody
          : l10n.eventCancelEventBody,
      confirmLabel:
          recurring ? l10n.eventCancelOccurrence : l10n.eventCancelEvent,
    );
    if (reason == null || !mounted) return;
    setState(() => _cancelBusy = true);
    try {
      final refunds = await widget.social
          .cancelEventOccurrence(e.row.id, active, reason: reason);
      if (!mounted) return;
      _reportCancel(refunds, series: false);
      _callOffLanded([active], off: true);
      await _load();
    } catch (err) {
      debugPrint('EventDetailScreen cancel failed: $err');
      await _cancelFailed(err);
    } finally {
      if (mounted) setState(() => _cancelBusy = false);
    }
  }

  Future<void> _cancelSeries(EventView e) async {
    final l10n = AppLocalizations.of(context);
    final reason = await _confirmCancel(
      title: l10n.eventCancelSeries,
      body: l10n.eventCancelSeriesBody,
      confirmLabel: l10n.eventCancelSeries,
    );
    if (reason == null || !mounted) return;
    setState(() => _cancelBusy = true);
    try {
      final refunds =
          await widget.social.cancelEventSeries(e.row.id, reason: reason);
      if (!mounted) return;
      _reportCancel(refunds, series: true);
      _callOffLanded(_instances, off: true, series: true);
      _dateDropped = true;
      await _load();
    } catch (err) {
      debugPrint('EventDetailScreen series cancel failed: $err');
      await _cancelFailed(err);
    } finally {
      if (mounted) setState(() => _cancelBusy = false);
    }
  }

  Future<void> _cancelFailed(Object err,
      {String Function(Object err)? message}) async {
    if (!mounted) return;
    final inDoubt =
        err is EventCancelRefused ? err.mayHaveLanded : writeMayHaveLanded(err);
    if (!inDoubt) {
      _sayOutcome((message ?? _cancelErrorMessage)(err));
      unawaited(_checkStillThere());
      return;
    }
    _sayNoAnswer();
    await _load();
  }

  Future<void> _reinstate(EventView e, DateTime active) async {
    setState(() => _cancelBusy = true);
    try {
      await _answered(
          widget.social.reinstateEventOccurrence(e.row.id, active));
      if (!mounted) return;
      _callOffLanded([active], off: false);
      await _load();
    } on _NoAnswer {
      if (!mounted) return;
      _sayNoAnswer();
      await _load();
    } catch (err) {
      debugPrint('EventDetailScreen reinstate failed: $err');
      if (mounted) {
        _sayOutcome(AppLocalizations.of(context).eventReinstateFailed);
        unawaited(_checkStillThere());
      }
    } finally {
      if (mounted) setState(() => _cancelBusy = false);
    }
  }

  /// A failed refund is reported as such, never folded into a success.
  void _reportCancel(OccurrenceRefundSummary? refunds, {required bool series}) {
    final l10n = AppLocalizations.of(context);
    if (refunds != null && !refunds.complete) {
      _sayOutcome(l10n.eventCancelRefundsIncomplete(refunds.failed),
          duration: const Duration(seconds: 6));
      return;
    }
    if (refunds != null && refunds.refunded > 0) {
      _sayWithReturnedByHand(
          l10n.eventCancelRefundsStarted(refunds.refunded), refunds);
      return;
    }
    _sayWithReturnedByHand(
        series ? l10n.eventSeriesCancelledToast : l10n.eventCancelledToast,
        refunds);
  }

  /// Someone paid back by hand is not being refunded now, so they get their own
  /// sentence after the one about those who are (decisions § 3491).
  void _sayWithReturnedByHand(String first, OccurrenceRefundSummary? refunds) {
    final n = refunds?.returnedByHand ?? 0;
    if (n == 0) return _sayOutcome(first);
    final l10n = AppLocalizations.of(context);
    _sayOutcome(
        l10n.commonSentencePair(
            withoutFinalStop(first), l10n.eventRefundsReturnedByHand(n)),
        duration: const Duration(seconds: 6));
  }

  String _cancelErrorMessage(Object err) {
    final l10n = AppLocalizations.of(context);
    final code = err is EventCancelRefused ? err.code : null;
    switch (code) {
      case 'stripe_not_configured':
        return l10n.eventCancelNotConfigured;
      case 'not_event_organiser':
        return l10n.eventCancelNotOrganiser;
      default:
        return l10n.eventCancelFailed;
    }
  }

  String _refundErrorMessage(Object err) {
    final l10n = AppLocalizations.of(context);
    return switch (err is EventCancelRefused ? err.code : null) {
      'stripe_not_configured' => l10n.eventRefundsUnavailable,
      'not_event_organiser' => l10n.eventRefundsNotOrganiser,
      'event_not_found' => l10n.eventRefundsEventGone,
      _ => l10n.eventRefundsFailed,
    };
  }

  /// One attendee, as a club's member list draws a member: photo, name, what
  /// they answered, and a tap to their profile.
  Widget _attendeeRow(ThemeData theme, AppLocalizations l10n, AttendeeView a,
      bool canMarkAttendance) {
    final name = _shownName(l10n, a.displayName, a.userId);
    final attendance = a.attendance;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: widget.api == null ? null : () => _openProfile(a.userId),
      leading: IdentityAvatar(
          seed: a.userId, name: name, imageUrl: a.avatarUrl, size: 40),
      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: attendance != null && !canMarkAttendance
          ? Text(
              attendance == 'attended'
                  ? l10n.eventAttendanceAttended
                  : l10n.eventAttendanceNoShow,
              style: theme.textTheme.bodySmall?.copyWith(
                color: attendance == 'attended'
                    ? AppSemanticColors.of(context).success
                    : theme.colorScheme.error,
              ),
            )
          : a.status == 'going'
              ? null
              : Text(l10n.eventAttendeeStatus(a.status)),
      trailing: canMarkAttendance
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: l10n.eventMarkAttended,
                  color: attendance == 'attended'
                      ? AppSemanticColors.of(context).success
                      : theme.colorScheme.outline,
                  icon: const Icon(Icons.check_circle_outline),
                  onPressed: _markingAttendance != null || !_dateRead || _gone
                      ? null
                      : () =>
                          _markAttendance(a.userId, attendance, 'attended'),
                ),
                IconButton(
                  tooltip: l10n.eventMarkNoShow,
                  color: attendance == 'no_show'
                      ? theme.colorScheme.error
                      : theme.colorScheme.outline,
                  icon: const Icon(Icons.cancel_outlined),
                  onPressed: _markingAttendance != null || !_dateRead || _gone
                      ? null
                      : () => _markAttendance(a.userId, attendance, 'no_show'),
                ),
              ],
            )
          : null,
    );
  }

  void _openProfile(String userId) {
    final api = widget.api;
    if (api == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      settings: ScreenName.profile.settings,
      builder: (_) => ProfileScreen(api: api, userId: userId),
    ));
  }

  /// The event's club, from the hero's parent chip.
  void _openClub() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      settings: ScreenName.clubDetail.settings,
      builder: (_) => ClubDetailScreen(
        social: widget.social,
        training: TrainingService(),
        apiClient: widget.api,
        slug: _club?.row.slug ?? widget.clubSlug,
      ),
    ));
  }

  /// The viewer's answer for the occurrence on screen; only the next one's is
  /// known.
  String? _currentRsvp(EventView e) =>
      _activeInstance == e.nextInstanceStart ? e.viewerRsvp : null;

  /// Whether the viewer's answer for the occurrence on screen could not be
  /// read: no answer is then not "has not answered".
  bool _answerUnread(EventView e) =>
      _activeInstance == e.nextInstanceStart && !e.viewerRsvpKnown;

  /// The rule the three answer buttons follow, so Join is off only while the
  /// Retry row for that unread answer is on screen.
  bool get _selfTimedJoinUnread {
    final e = _event;
    return e != null && _answerUnread(e);
  }

  /// Reads the viewer's answer again and nothing else. An answer given here
  /// since, or a page read that brought one, is kept over it.
  Future<void> _rereadAnswer() async {
    final e = _event;
    if (e == null || _rereadingAnswer) return;
    _rereadingAnswer = true;
    try {
      final fresh = await widget.social.rereadEventAnswers(e);
      final now = _event;
      if (!mounted ||
          now == null ||
          now.viewerRsvpKnown ||
          now.nextInstanceStart != e.nextInstanceStart) {
        return;
      }
      setState(() => _event = _eventWith(now,
          row: now.row,
          viewerRsvp: fresh.viewerRsvp,
          viewerRsvpKnown: fresh.viewerRsvpKnown));
    } catch (err) {
      debugPrint('EventDetail answer reread failed: $err');
    } finally {
      _rereadingAnswer = false;
    }
  }

  /// Whether the occurrence on screen can be answered: a cancelled one says so
  /// instead.
  bool get _canRsvp {
    final active = _activeInstance;
    return active != null && !_cancelled.contains(active.toUtc());
  }

  bool _courseRunOffered(EventView e) =>
      eventCourseRunOffered(
        nextLive: e.confirmedNextStart,
        goingNext: e.viewerRsvp == 'going',
        started: _startedOccurrence,
        goingStarted: _goingStarted,
        now: DateTime.now(),
      );

  /// Whether the course block draws its filled Run this course.
  bool _courseRunShown(EventView e) => switch (e.parkCourse) {
        final course? =>
          isAthleticEventCategory(e.row.category) &&
              eventCourseClosure(course) == null &&
              _courseRunOffered(e),
        null => false,
      };

  /// The race director's next control, while it is the thing to do and so
  /// the page's one filled button (issue #1631 rule 6): Fire GO while a
  /// host-started race is armed, and Arm race around the start of the
  /// occurrence on screen. Null for everyone else and at any other time. End
  /// race is never it: it ends the race and asks first.
  _RaceAction? get _racePrimary {
    final e = _event;
    if (e == null ||
        !_dateRead ||
        _raceSessionFailed ||
        _club?.isRaceDirector != true ||
        !isAthleticEventCategory(e.row.category) ||
        _raceMode != SessionStartMode.hostGo) {
      return null;
    }
    final status = _raceSession?.status ?? 'idle';
    if (status == 'armed') return _RaceAction.go;
    final active = _activeInstance;
    if (active == null ||
        !_canRsvp ||
        (status != 'idle' && status != 'cancelled')) {
      return null;
    }
    final now = DateTime.now();
    final dueToArm = !now.isBefore(active.subtract(eventCourseRunIdleLead)) &&
        now.isBefore(active.add(eventCourseRunAfter));
    return dueToArm ? _RaceAction.arm : null;
  }

  /// "I'm in", the page's one filled button until it is answered, and
  /// outlined while Run this course or the race director's next control is
  /// the filled one.
  HeroCta _rsvpCta(AppLocalizations l10n, EventView e) {
    final current = _currentRsvp(e);
    final off = _busy || _gone || _answerUnread(e);
    return HeroCta(
      key: const Key('event-rsvp-going'),
      label: l10n.eventRsvpGoing,
      icon: current == 'going' ? Icons.check_circle : null,
      outlined:
          current != null || _courseRunShown(e) || _racePrimary != null,
      // Off rather than spinning: the answer being sent may be Maybe or no.
      onPressed: off ? null : () => _rsvp('going'),
      secondary: _rsvpOthers(l10n, current, off: off),
    );
  }

  /// Maybe and no, quieter under it; the one chosen is filled and ticked.
  Widget _rsvpOthers(AppLocalizations l10n, String? current,
      {required bool off}) {
    Widget choice(String value, String label) => current == value
        ? FilledButton.tonalIcon(
            onPressed: off ? null : () => _rsvp(value),
            icon: const Icon(Icons.check, size: 18),
            label: Text(label),
          )
        : TextButton(
            onPressed: off ? null : () => _rsvp(value),
            child: Text(label),
          );
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: AppSpace.sm,
      children: [
        choice('maybe', l10n.eventRsvpMaybe),
        choice('declined', l10n.eventRsvpDeclined),
      ],
    );
  }

  /// `enforce_event_capacity` (20261018_001) silently demotes a `going` RSVP
  /// to `waitlisted` when the event is full. Matching that against the three
  /// answers selects none of them, so a waitlisted runner saw exactly what a
  /// runner who never responded sees — surface the real status instead.
  Widget _waitlistedStatus(ThemeData theme, AppLocalizations l10n) => Row(
        children: [
          Icon(Icons.hourglass_bottom,
              size: 16, color: theme.colorScheme.tertiary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              l10n.eventRsvpWaitlisted,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.tertiary),
            ),
          ),
        ],
      );

  /// A course's lines: the frozen copy while the occurrence has one, else
  /// the live course row.
  (CourseGate?, CourseGate?) _courseLines(EventCourseView c) {
    final frozen = _frozenCourses[c.id];
    if (frozen != null) return (frozen.startGate, frozen.finishGate);
    return (c.startGate, c.finishGate);
  }

  Widget _buildCourses(ThemeData theme) {
    final l10n = AppLocalizations.of(context);
    final mine = _myCourseId;
    final canPick =
        _canRsvp && _dateRead && _viewerGoing && _courses.length > 1;
    return Column(
      key: const Key('event-courses'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(label: l10n.eventCoursesTitle),
        const SizedBox(height: 6),
        for (final c in _courses) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Icon(Icons.route, size: 18, color: theme.colorScheme.outline),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(c.name,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight:
                            c.id == mine ? FontWeight.w700 : FontWeight.w500,
                      )),
                ),
                if (c.id == mine) ...[
                  StatusPill(
                    label: l10n.eventYourCourse,
                    foreground: theme.colorScheme.onPrimaryContainer,
                    fill: theme.colorScheme.primaryContainer,
                    icon: Icons.check,
                  ),
                  const SizedBox(width: 8),
                ],
                if (c.distanceM != null)
                  Text(formatDistanceForPref(c.distanceM!),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      )),
              ],
            ),
          ),
          if (_courseLines(c) case (final start, final finish)
              when start != null || finish != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: CourseLinesMap(
                key: Key('course-lines-map-${c.id}'),
                title: c.name,
                start: start,
                finish: finish,
              ),
            ),
        ],
        if (canPick)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('change-course'),
              onPressed: _busy || _gone ? null : _changeCourse,
              icon: const Icon(Icons.swap_horiz, size: 18),
              label: Text(mine == null
                  ? l10n.eventCoursePickTitle
                  : l10n.eventChangeCourse),
            ),
          ),
      ],
    );
  }

  /// The viewer's own finished run for this event instance, if any — a
  /// finisher's photo attaches straight to it (web's `myEventRunId`).
  String? _myEventRunId() {
    final uid = widget.social.currentUserId;
    if (uid == null) return null;
    for (final r in _results) {
      if (r.userId == uid && r.runId != null) return r.runId;
    }
    return null;
  }

  Future<void> _openParkCourse(EventParkCourse course) async {
    final l10n = AppLocalizations.of(context);
    final navigator = Navigator.of(context);
    final api = _api ??= ApiClient();
    ({ParkListing park, ParkCourseListing course})? found;
    try {
      found = await api.fetchParkCourseById(course.id).timeout(kBackendLoadTimeout);
    } catch (e) {
      debugPrint('event park course: open failed: $e');
    }
    if (!mounted) return;
    final hit = found;
    if (hit == null) {
      showTopBanner(context, l10n.runDetailParkCourseOpenFailed);
      return;
    }
    await navigator.push(MaterialPageRoute<void>(
      settings: ScreenName.parkCourse.settings,
      builder: (_) => ParkCourseScreen(
        api: api,
        listing: hit.park,
        course: hit.course,
      ),
    ));
  }

  Widget _metric(ThemeData theme, String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            letterSpacing: 0.6,
          ),
        ),
        Text(value, style: theme.textTheme.titleMedium),
      ],
    );
  }


  /// Admin-only "Race control" panel. Visible to owners / admins /
  /// race directors. Renders the state machine as a single status line
  /// + primary CTA; secondary destructive actions (cancel / reset)
  /// sit below at reduced visual weight.
  /// How this occurrence's race starts (#1306): the session's copy once it
  /// exists, the event's setting before.
  SessionStartMode get _raceMode => sessionStartModeFromWire(
      _raceSession?.startMode ?? _event?.row.raceStartMode);

  /// The session's status on the server clock: a scheduled race whose GO has
  /// passed is running before the per-minute job moves it.
  String? get _raceStatus {
    final race = _startModeSession;
    return race == null ? null : effectiveRaceStatus(race, _serverNow).name;
  }

  DateTime get _serverNow => DateTime.now().add(_serverOffset).toUtc();

  StartModeSession? get _startModeSession {
    final race = _raceSession;
    if (race == null) return null;
    return StartModeSession(
      status: raceStatusFromWire(race.status) ?? RaceStatus.armed,
      startMode: sessionStartModeFromWire(race.startMode),
      scheduledStartAt: race.scheduledStartAt,
      windowOpensAt: race.windowOpensAt,
      windowClosesAt: race.windowClosesAt,
    );
  }

  bool get _raceCanBeArmed => raceCanBeArmed(
        _startModeSession,
        startedAt: _raceSession?.startedAt,
        serverNow: _serverNow,
      );

  void _syncRaceClock() {
    final needed = _raceMode != SessionStartMode.hostGo &&
        (_raceStatus == 'armed' || _raceStatus == 'running');
    if (needed && _raceClock == null) {
      _raceClock = Timer.periodic(const Duration(seconds: 5), (_) {
        if (mounted) setState(() {});
      });
    } else if (!needed) {
      _raceClock?.cancel();
      _raceClock = null;
    }
  }

  String _clock(DateTime? t) => t == null
      ? ''
      : MaterialLocalizations.of(context)
          .formatTimeOfDay(TimeOfDay.fromDateTime(t.toLocal()));

  /// Delay a scheduled GO or a window's opening by a few minutes. Reversible
  /// (it can be delayed again), so no confirm; the server refuses once the
  /// start has passed and the snackbar says so.
  Future<void> _delayRace() async {
    final e = _event;
    final inst = _activeInstance;
    final race = _raceSession;
    if (e == null ||
        inst == null ||
        race == null ||
        !_dateRead ||
        _raceBusy) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    final minutes = await showDialog<int>(
      context: context,
      builder: (ctx) => OptionDialog(
        title: l10n.eventRaceDelay,
        options: [
          for (final m in const [5, 10, 15, 30, 60])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, m),
              child: Text(l10n.eventRaceDelayBy('$m')),
            ),
        ],
      ),
    );
    if (minutes == null || !mounted) return;
    final selfTimed = _raceMode == SessionStartMode.selfTimed;
    final current = selfTimed ? race.windowOpensAt : race.scheduledStartAt;
    if (current == null) return;
    final serverNow = DateTime.now().add(_serverOffset);
    final base = current.isAfter(serverNow) ? current : serverNow;
    await _raceWrite(() => widget.social.delayRaceStart(
          eventId: e.row.id,
          instance: inst,
          selfTimed: selfTimed,
          start: base.add(Duration(minutes: minutes)),
        ), inst);
  }

  /// Keep a self-timed window open longer, capped at 7 days from its opening.
  Future<void> _extendRace() async {
    final e = _event;
    final inst = _activeInstance;
    final race = _raceSession;
    final opens = race?.windowOpensAt;
    final closes = race?.windowClosesAt;
    if (e == null ||
        inst == null ||
        opens == null ||
        closes == null ||
        !_dateRead ||
        _raceBusy) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    final hours = await showDialog<int>(
      context: context,
      builder: (ctx) => OptionDialog(
        title: l10n.eventRaceExtend,
        options: [
          for (final h in const [1, 6, 24])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, h),
              child: Text(l10n.eventRaceExtendBy('$h')),
            ),
        ],
      ),
    );
    if (hours == null || !mounted) return;
    final cap = opens.add(const Duration(seconds: kRaceWindowMaxS));
    var next = closes.add(Duration(hours: hours));
    if (next.isAfter(cap)) next = cap;
    await _raceWrite(() => widget.social
        .setRaceWindowClose(eventId: e.row.id, instance: inst, closes: next), inst);
  }

  Future<void> _raceWrite(
      Future<RaceSessionRow> Function() write, DateTime inst) async {
    if (inst != _shownInstance) return;
    setState(() => _raceBusy = true);
    _raceLandedSeq = ++_raceSeq;
    try {
      final row = await _answered(write());
      _takeRaceWrite(row, inst);
    } catch (err) {
      debugPrint('event race control failed: ${safeErrorLabel(err)}');
      _raceWriteFailed(err);
    } finally {
      if (mounted) setState(() => _raceBusy = false);
    }
  }

  /// A runner's view of an open self-timed race (#1306 m16): a runner who is
  /// not going can join from here (course first on a multi-course race), and
  /// the attempt itself is the run screen's "This run is my attempt".
  Widget _buildSelfTimedParticipant(ThemeData theme) {
    final l10n = AppLocalizations.of(context);
    return ListCard(
      key: const ValueKey('self-timed-participant'),
      margin: EdgeInsets.zero,
      dense: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.eventRaceSelfTimedParticipant(
                _clock(_raceSession?.windowClosesAt)),
            style: theme.textTheme.bodyMedium,
          ),
          if (_canRsvp && !_viewerGoing) ...[
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              key: const ValueKey('self-timed-join'),
              onPressed: _busy || _gone || _selfTimedJoinUnread
                  ? null
                  : () => _rsvp('going'),
              icon: const Icon(Icons.flag_outlined),
              label: Text(l10n.eventRaceJoinAttempt),
            ),
          ],
          TextButton(
            key: const ValueKey('self-timed-guide'),
            onPressed: () => openGuide(context, 'run-a-self-timed-race'),
            child: Text(l10n.infoTipReadGuide),
          ),
        ],
      ),
    );
  }

  bool get _raceOff => _raceBusy || _gone;

  Widget _buildRaceControl(ThemeData theme, DateTime active) {
    final l10n = AppLocalizations.of(context);
    final race = _raceSession;
    final mode = _raceMode;
    if (_raceSessionFailed && _raceReading) {
      return Text(l10n.commonLoading, key: const Key('race-session-loading'));
    }
    if (_raceSessionFailed) {
      return AppErrorState.inline(
        key: const Key('race-session-error'),
        message: l10n.racesDetailLoadFailed,
        onRetry: _retryRaceSession,
      );
    }
    if (mode != SessionStartMode.hostGo) {
      return _buildModeRaceControl(theme, mode);
    }
    final status = race?.status ?? 'idle';
    final banner = switch (status) {
      'armed' => l10n.eventRaceArmed,
      'running' => l10n.eventRaceRunning,
      'finished' => l10n.eventRaceFinished,
      'cancelled' => l10n.eventRaceCancelled,
      _ => l10n.eventRaceNotArmed,
    };
    final bannerColour = switch (status) {
      'armed' => theme.colorScheme.tertiary,
      'running' => AppSemanticColors.ofTheme(theme).primaryText,
      'finished' => theme.colorScheme.onSurfaceVariant,
      'cancelled' => theme.colorScheme.error,
      _ => theme.colorScheme.onSurfaceVariant,
    };

    return ListCard(
      margin: EdgeInsets.zero,
      dense: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.sports_score, size: 18, color: bannerColour),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  l10n.eventRaceControlLabel,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            banner,
            style: theme.textTheme.titleMedium?.copyWith(color: bannerColour),
          ),
          const SizedBox(height: 8),
          if (_raceCanBeArmed) ...[
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(
                l10n.eventRaceAutoApprove,
                style: theme.textTheme.bodySmall,
              ),
              value: _autoApproveOnArm,
              onChanged: (v) => setState(() => _autoApproveOnArm = v ?? true),
            ),
            if (_racePrimary == _RaceAction.arm)
              FilledButton.icon(
                key: const ValueKey('race-arm'),
                onPressed: _raceOff ? null : _armWithPreflight,
                icon: const Icon(Icons.bolt),
                label: Text(l10n.eventRaceArm),
              )
            else
              FilledButton.tonalIcon(
                key: const ValueKey('race-arm'),
                onPressed: _raceOff ? null : _armWithPreflight,
                icon: const Icon(Icons.bolt),
                label: Text(l10n.eventRaceArm),
              ),
          ] else if (status == 'armed') ...[
            Text(
              l10n.eventRaceArmedHint,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            OverflowBar(
              alignment: MainAxisAlignment.start,
              overflowAlignment: OverflowBarAlignment.start,
              spacing: 8,
              children: [
                FilledButton.icon(
                  key: const ValueKey('race-go'),
                  onPressed: _raceOff
                      ? null
                      : () => _raceMutation(_RaceAction.go, active),
                  icon: const Icon(Icons.flag_outlined),
                  label: Text(l10n.eventRaceFireGo),
                ),
                TextButton(
                  onPressed: _raceOff
                      ? null
                      : () => _open.openOnce(() => _confirmRaceAction(_RaceAction.cancel)),
                  child: Text(l10n.eventRaceCancel),
                ),
              ],
            ),
          ] else if (status == 'running') ...[
            if (race?.startedAt != null)
              Text(
                l10n.eventRaceStartedAt(fmtEventDate(
                    race!.startedAt!.toLocal(),
                    localeToTag(Localizations.localeOf(context)))),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            const SizedBox(height: 8),
            // No Cancel once running: the server refuses running ->
            // cancelled, and web offers only End here.
            FilledButton.tonalIcon(
              onPressed: _raceOff
                  ? null
                  : () => _open.openOnce(() => _confirmRaceAction(_RaceAction.end)),
              icon: const Icon(Icons.stop_circle),
              label: Text(l10n.eventRaceEnd),
            ),
          ],
        ],
      ),
    );
  }

  /// The race director's panel for a Scheduled GO or Self-timed race: the
  /// server fires GO and opens the window, so there is no GO button; Delay
  /// and Cancel until the start passes, Extend and End while a window is
  /// open, End while a scheduled race runs.
  Widget _buildModeRaceControl(ThemeData theme, SessionStartMode mode) {
    final l10n = AppLocalizations.of(context);
    final race = _raceSession;
    final status = _raceStatus ?? 'idle';
    final selfTimed = mode == SessionStartMode.selfTimed;
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return ListCard(
      key: const ValueKey('race-mode-control'),
      margin: EdgeInsets.zero,
      dense: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  l10n.eventRaceControlLabel,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    letterSpacing: 0.8,
                  ),
                ),
                TextButton(
                  key: const ValueKey('race-mode-guide'),
                  onPressed: () =>
                      openGuide(context, 'choose-how-your-race-starts'),
                  child: Text(l10n.infoTipReadGuide),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          if (race == null || status == 'idle') ...[
            Text(
              selfTimed ? l10n.eventRaceSelfTimedNotYet : l10n.eventRaceScheduledNotYet,
              style: muted,
            ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              key: const ValueKey('race-arm-early'),
              onPressed: _raceOff ? null : _armWithPreflight,
              icon: const Icon(Icons.bolt),
              label: Text(l10n.eventRaceArmEarly),
            ),
          ] else if (status == 'armed') ...[
            Text(
              selfTimed
                  ? l10n.eventRaceOpensAt(_clock(race.windowOpensAt))
                  : l10n.eventRaceGoAt(_clock(race.scheduledStartAt)),
              key: const ValueKey('race-mode-start'),
              style: theme.textTheme.titleMedium
                  ?.copyWith(color: theme.colorScheme.tertiary),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('race-delay'),
                  onPressed: _raceOff ? null : _delayRace,
                  icon: const Icon(Icons.schedule),
                  label: Text(l10n.eventRaceDelay),
                ),
                TextButton(
                  key: const ValueKey('race-cancel'),
                  onPressed: _raceOff
                      ? null
                      : () => _open.openOnce(() => _confirmRaceAction(_RaceAction.cancel)),
                  child: Text(l10n.eventRaceCancel),
                ),
              ],
            ),
          ] else if (status == 'running') ...[
            Text(
              selfTimed
                  ? l10n.eventRaceOpenUntil(_clock(race.windowClosesAt))
                  : l10n.eventRaceRunning,
              key: const ValueKey('race-mode-live'),
              style: theme.textTheme.titleMedium
                  ?.copyWith(color: AppSemanticColors.ofTheme(theme).primaryText),
            ),
            if (!selfTimed)
              Text(l10n.eventRaceAutoEnds(_clock(race.windowClosesAt)),
                  style: muted),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (selfTimed)
                  OutlinedButton.icon(
                    key: const ValueKey('race-extend'),
                    onPressed: _raceOff ? null : _extendRace,
                    icon: const Icon(Icons.more_time),
                    label: Text(l10n.eventRaceExtend),
                  ),
                FilledButton.tonalIcon(
                  key: const ValueKey('race-end'),
                  onPressed: _raceOff
                      ? null
                      : () => _open.openOnce(() => _confirmRaceAction(_RaceAction.end)),
                  icon: const Icon(Icons.stop_circle),
                  label: Text(selfTimed ? l10n.eventRaceEndEarly : l10n.eventRaceEnd),
                ),
              ],
            ),
          ] else ...[
            Text(
              status == 'cancelled' ? l10n.eventRaceCancelled : l10n.eventRaceFinished,
              style: muted,
            ),
            if (_raceCanBeArmed) ...[
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                key: const ValueKey('race-arm-again'),
                onPressed: _raceOff ? null : _armWithPreflight,
                icon: const Icon(Icons.bolt),
                label: Text(l10n.eventRaceArm),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

enum _RaceAction { arm, go, end, cancel }

enum _EventLoadError { timeout, generic }

class _AdminUpdateComposer extends StatefulWidget {
  final Future<void> Function(String body) onSubmit;
  final bool enabled;
  const _AdminUpdateComposer({required this.onSubmit, required this.enabled});

  @override
  State<_AdminUpdateComposer> createState() => _AdminUpdateComposerState();
}

class _AdminUpdateComposerState extends State<_AdminUpdateComposer> {
  final _ctrl = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (refuseTooLong(context, [_ctrl])) return;
    final body = _ctrl.text.trim();
    if (body.isEmpty) return;
    setState(() => _busy = true);
    try {
      await widget.onSubmit(body);
      _ctrl.clear();
    } catch (e) {
      debugPrint('event post update failed: $e');
      // Without the explicit catch this was `try/finally` — the
      // onSubmit failure propagated up as an uncaught Future error,
      // logged silently by Flutter, and the user saw no banner. The
      // composer text stays in `_ctrl` because the `_ctrl.clear()`
      // above only fires on success.
      if (mounted) {
        showTopBanner(
            context, AppLocalizations.of(context).eventPostUpdateFailed(friendlyError(AppLocalizations.of(context), e)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListCard(
      margin: EdgeInsets.zero,
      dense: true,
      color: theme.colorScheme.surfaceContainerHighest,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppLocalizations.of(context).eventPostUpdateLabel,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 4),
          TextField(
            controller: _ctrl,
            maxLines: 3,
            buildCounter: charLimitCounter(
                _ctrl, columnLength('club_posts.body'), onlyOver: true),
            decoration: InputDecoration(
              hintText: AppLocalizations.of(context).eventUpdateHint,
              border: InputBorder.none,
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonal(
              onPressed: _busy || !widget.enabled ? null : _submit,
              child: Text(AppLocalizations.of(context).eventPostUpdate),
            ),
          ),
        ],
      ),
    );
  }
}

/// A choice returned from the submit-time bottom sheet. Captures both the
/// "pick an existing run" path (with [runId]) and the "record a DNF/DNS"
/// path (no run, manual finisher_status).
class _SubmitResultChoice {
  final String? runId;
  final int durationS;
  final double distanceM;
  final String finisherStatus;
  const _SubmitResultChoice({
    required this.runId,
    required this.durationS,
    required this.distanceM,
    required this.finisherStatus,
  });
}

/// Prominent free-text discipline label for a non-athletic class (yoga,
/// pilates, …). Shown in place of the athletic course / race surface so a
/// class reads as an instructor-led session, not a timed effort.
@visibleForTesting
class EventDisciplineLabel extends StatelessWidget {
  final String discipline;
  const EventDisciplineLabel({super.key, required this.discipline});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.self_improvement,
              size: 20, color: theme.colorScheme.onSecondaryContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.eventClassSessionEyebrow,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSecondaryContainer,
                    letterSpacing: 0.8,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  discipline,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.onSecondaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Results past which the list has a search and the viewer's own row is also
/// drawn above it, as far down as web's `LONG_LIST_FIRST` stops.
@visibleForTesting
const longResultsPast = 100;

/// The rows are built as they near the viewport: a race can file thousands
/// (decisions § 3521).
@visibleForTesting
class EventResultsSection extends StatefulWidget implements SliverSection {
  final List<EventResultView> results;
  final String? myUserId;
  final bool submitting;
  /// Null while the results are another date's.
  final VoidCallback? onSubmit;
  final VoidCallback? onRemove;
  final String eventTitle;
  final String? clubName;
  final DateTime certificateDate;
  /// With more than one course, results are listed per course.
  final List<EventCourseView> courses;
  /// Present for a race director: each row then offers approve / unverify
  /// and edit, as the web results card does.
  final ResultModeration? moderation;
  const EventResultsSection({
    super.key,
    required this.results,
    required this.myUserId,
    required this.submitting,
    required this.onSubmit,
    required this.onRemove,
    required this.eventTitle,
    required this.clubName,
    required this.certificateDate,
    this.courses = const [],
    this.moderation,
  });

  @override
  State<EventResultsSection> createState() => _EventResultsSectionState();
}

class _EventResultsSectionState extends State<EventResultsSection> {
  final _query = TextEditingController();
  Timer? _announce;

  @override
  void dispose() {
    _announce?.cancel();
    _query.dispose();
    super.dispose();
  }

  /// The results whose shown name holds the query, all of them without one.
  /// Only the name is read: finding a runner by something the row does not
  /// show would give it away.
  List<EventResultView> _matches(AppLocalizations l10n) {
    final needle = fold(_query.text.trim());
    if (needle.isEmpty) return widget.results;
    return [
      for (final r in widget.results)
        if (fold(r.displayName ?? l10n.eventResultRunner).contains(needle)) r
    ];
  }

  /// Says what the search left once the typing stops, never for a refresh: a
  /// live board's total moves all day.
  void _onQuery(String _) {
    setState(() {});
    _announce?.cancel();
    _announce = Timer(const Duration(milliseconds: 500), () {
      if (!mounted || widget.results.isEmpty) return;
      final l10n = AppLocalizations.of(context);
      final found = _matches(l10n).length;
      announceForAccessibility(
          context,
          found == 0
              ? l10n.peopleEmptySearchTitle(_query.text.trim())
              : l10n.eventResultsSearchFound(found));
    });
  }

  // The result removal is destructive (it deletes the runner's
  // submitted finish time), so it asks to confirm before invoking
  // onRemove. The host owns the actual deletion + error banner.
  Future<void> _confirmRemove(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirmDestructive(
      context,
      title: l10n.eventRemoveResultTitle,
      body: l10n.eventRemoveResultBody,
      confirmLabel: l10n.eventRemoveResultConfirm,
    );
    if (ok) widget.onRemove?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final results = widget.results;
    final courses = widget.courses;
    final myUserId = widget.myUserId;
    final hasMine = myUserId != null && results.any((r) => r.userId == myUserId);
    final matches = _matches(l10n);
    final List<({EventCourseView? course, List<EventResultView> results})>
        groups = courses.length > 1
            ? groupResultsByCourse(matches, courses)
            : [(course: null, results: matches)];
    final mineFarDown = _mineFarDown(groups);
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader.title(
                label: l10n.eventResultsTitle,
                icon: Icons.emoji_events,
                iconColor: theme.colorScheme.primary,
                trailing: hasMine
                    ? TextButton(
                        onPressed: widget.submitting || widget.onRemove == null
                            ? null
                            : () => _confirmRemove(context),
                        child: Text(l10n.eventRemoveMine),
                      )
                    : FilledButton.tonalIcon(
                        onPressed: widget.submitting ? null : widget.onSubmit,
                        icon: const Icon(Icons.timer, size: 16),
                        label: Text(widget.submitting
                            ? l10n.eventSubmitting
                            : l10n.eventSubmitMyTime),
                      ),
              ),
              const SizedBox(height: 8),
              if (results.isEmpty)
                Text(
                  l10n.eventNoResults,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              if (results.length > longResultsPast || _query.text.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: AppSearchField(
                    key: const Key('event-results-search'),
                    controller: _query,
                    hint: l10n.peopleSearchHint,
                    clearTooltip: l10n.peopleClearSearchTooltip,
                    onChanged: _onQuery,
                  ),
                ),
              if (matches.isEmpty && results.isNotEmpty)
                Text(
                  l10n.peopleEmptySearchTitle(_query.text.trim()),
                  key: const Key('event-results-no-match'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              if (mineFarDown != null)
                KeyedSubtree(
                  key: const Key('event-own-result'),
                  child: _row(mineFarDown),
                ),
            ],
          ),
        ),
        for (final group in groups) ...[
          if (courses.length > 1)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 2),
                child: Text(
                  group.course?.name ?? l10n.eventResultsOtherCourse,
                  style: theme.textTheme.labelLarge,
                ),
              ),
            ),
          SliverList.builder(
            itemCount: group.results.length,
            itemBuilder: (_, i) => _row(group.results[i]),
          ),
        ],
      ],
    );
  }

  /// The viewer's result when it stands past [longResultsPast] rows.
  EventResultView? _mineFarDown(
      List<({EventCourseView? course, List<EventResultView> results})> groups) {
    final myUserId = widget.myUserId;
    if (myUserId == null) return null;
    var above = 0;
    for (final group in groups) {
      final at = group.results.indexWhere((r) => r.userId == myUserId);
      if (at >= 0) {
        return above + at >= longResultsPast ? group.results[at] : null;
      }
      above += group.results.length;
    }
    return null;
  }

  Widget _row(EventResultView r) => _ResultRow(
        row: r,
        isMe: r.userId == widget.myUserId,
        eventTitle: widget.eventTitle,
        clubName: widget.clubName,
        certificateDate: widget.certificateDate,
        moderation: widget.moderation,
      );
}

/// What a race director can do to a result row, and whether a write is in
/// flight.
@visibleForTesting
class ResultModeration {
  final bool busy;
  final void Function(EventResultView result, bool approve) onApprove;
  final void Function(EventResultView result) onEdit;
  const ResultModeration({
    required this.busy,
    required this.onApprove,
    required this.onEdit,
  });
}

/// The approval a director is offered on [r], as the web results card offers
/// it: true (Approve) on a pending row, false (Unverify) on an approved one,
/// and null on the director's own approved row, which they do not unverify.
@visibleForTesting
bool? resultApprovalAction(EventResultView r, {required String? myUserId}) {
  if (!r.organiserApproved) return true;
  if (r.userId != null && r.userId == myUserId) return null;
  return false;
}

/// A director's edit: the new ranked time and status.
typedef ResultEdit = ({int durationS, String finisherStatus});

/// Seconds in an organiser-typed finish time: `h:mm:ss`, `m:ss` or plain
/// seconds, every field a plain decimal count and minutes / seconds below
/// 60 — web's `parseDurationToSeconds`. Null when malformed.
@visibleForTesting
int? parseResultTimeS(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return null;
  final field = RegExp(r'^\d+(?:\.\d+)?$');
  final parts = s.split(':');
  if (parts.length > 3) return null;
  var total = 0.0;
  for (var i = 0; i < parts.length; i++) {
    final p = parts[i].trim();
    if (!field.hasMatch(p)) return null;
    final n = double.parse(p);
    if (i > 0 && n >= 60) return null;
    total = total * 60 + n;
  }
  return total.round();
}

/// The organiser's edit of one result: a time and a status. A finished
/// result needs a time; a DNF or DNS keeps the row's time when none is typed.
@visibleForTesting
class ResultEditDialog extends StatefulWidget {
  final EventResultView result;
  final String name;
  const ResultEditDialog({super.key, required this.result, required this.name});

  @override
  State<ResultEditDialog> createState() => _ResultEditDialogState();
}

class _ResultEditDialogState extends State<ResultEditDialog> {
  late final TextEditingController _time = TextEditingController(
    text: widget.result.durationS > 0
        ? _ResultRow._formatDuration(widget.result.durationS)
        : '',
  );
  late String _status = widget.result.finisherStatus;
  bool _invalid = false;

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  void _save() {
    final parsed = parseResultTimeS(_time.text);
    if (_status == 'finished' && (parsed == null || parsed <= 0)) {
      setState(() => _invalid = true);
      return;
    }
    Navigator.pop<ResultEdit>(context, (
      durationS: parsed ?? widget.result.durationS,
      finisherStatus: _status,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.eventResultEditTitle(widget.name)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.eventResultEditHelp,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          FieldColumn(children: [
            TextField(
              controller: _time,
              keyboardType: TextInputType.datetime,
              decoration: InputDecoration(
                labelText: l10n.eventResultEditTime,
                hintText: '1:02:03',
                errorText: _invalid ? l10n.eventResultEditTimeInvalid : null,
              ),
              onChanged: (_) {
                if (_invalid) setState(() => _invalid = false);
              },
            ),
            DropdownButtonFormField<String>(
              initialValue: _status,
              isExpanded: true,
              decoration:
                  InputDecoration(labelText: l10n.eventResultEditStatus),
              items: [
                DropdownMenuItem(
                    value: 'finished',
                    child: Text(l10n.eventResultStatusFinished)),
                DropdownMenuItem(
                    value: 'dnf', child: Text(l10n.eventResultStatusDnf)),
                DropdownMenuItem(
                    value: 'dns', child: Text(l10n.eventResultStatusDns)),
              ],
              onChanged: (v) => setState(() {
                _status = v ?? _status;
                _invalid = false;
              }),
            ),
          ]),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.eventSubmitCancel),
        ),
        TextButton(
          onPressed: _save,
          child: Text(l10n.eventResultEditSave),
        ),
      ],
    );
  }
}

/// [results] split by course in the host's course order, server order kept
/// within each; results on no listed course trail as one group with a null
/// course. Empty groups are dropped.
@visibleForTesting
List<({EventCourseView? course, List<EventResultView> results})>
    groupResultsByCourse(
        List<EventResultView> results, List<EventCourseView> courses) {
  final known = {for (final c in courses) c.id};
  final groups = [
    for (final c in courses)
      (
        course: c,
        results: [
          for (final r in results)
            if (r.courseId == c.id) r
        ],
      ),
    (
      course: null,
      results: [
        for (final r in results)
          if (!known.contains(r.courseId)) r
      ],
    ),
  ];
  return [
    for (final g in groups)
      if (g.results.isNotEmpty) g
  ];
}

class _ResultRow extends StatelessWidget {
  final EventResultView row;
  final bool isMe;
  final String eventTitle;
  final String? clubName;
  final DateTime certificateDate;
  final ResultModeration? moderation;
  const _ResultRow({
    required this.row,
    required this.isMe,
    required this.eventTitle,
    required this.clubName,
    required this.certificateDate,
    this.moderation,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    // A pending result holds no place yet, as on web.
    final rank =
        row.organiserApproved ? (row.rank?.toString() ?? '—') : '…';
    final time = _formatDuration(row.durationS);
    final distance = formatDistanceForPref(row.distanceM);
    final tags = <Widget>[
      if (isMe)
        Text(l10n.eventResultYou,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            )),
      if (!row.organiserApproved)
        StatusPill(
          label: l10n.eventResultPending,
          foreground: theme.colorScheme.onTertiaryContainer,
          fill: theme.colorScheme.tertiaryContainer,
          size: StatusPillSize.compact,
        ),
      if (_finishMethodLabel(context, row.finishMethod) case final method?)
        StatusPill(
          label: method,
          foreground: theme.colorScheme.onSurfaceVariant,
          fill: theme.colorScheme.surfaceContainerHighest,
          size: StatusPillSize.compact,
        ),
      // The catalogue's label, not the stored value uppercased.
      if (row.finisherStatus != 'finished')
        StatusPill(
          label: row.finisherStatus == 'dns'
              ? l10n.eventResultStatusDns
              : l10n.eventResultStatusDnf,
          foreground: theme.colorScheme.error,
          outline: theme.colorScheme.error,
          size: StatusPillSize.compact,
        ),
    ];
    // At large text a time and a name do not share a phone's width.
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final times = row.finisherStatus != 'finished'
        ? null
        : Column(
            crossAxisAlignment:
                stacked ? CrossAxisAlignment.start : CrossAxisAlignment.end,
            children: [
              Text(time,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  )),
              if (row.chipTimeS case final chip?
                  when row.gunTimeS != null && chip != row.durationS)
                Text(
                  l10n.eventResultChipTime(_formatDuration(chip)),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              Text(distance,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  )),
            ],
          );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          TextLane(
            width: 28,
            child: Text(
              rank,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: row.finisherStatus == 'finished'
                    ? AppSemanticColors.ofTheme(theme).primaryText
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 8),
          // The name has the line to itself: beside its tags an organiser saw
          // 57 dp of it, and none of it in French.
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.displayName ?? l10n.eventResultRunner,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: isMe ? FontWeight.w700 : FontWeight.w500,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (tags.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: tags,
                    ),
                  ),
                if (stacked) ?times,
              ],
            ),
          ),
          if (times != null && !stacked) ...[
            const SizedBox(width: 8),
            times,
          ],
          if (isCertificateEligible(
            finisherStatus: row.finisherStatus,
            organiserApproved: row.organiserApproved,
          )) ...[
            const SizedBox(width: 4),
            IconButton(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              tooltip: AppLocalizations.of(context).clubEventDownloadCertificate,
              icon: const Icon(Icons.workspace_premium_outlined, size: 20),
              onPressed: () => showFinisherCertificateSheet(
                context,
                eventTitle: eventTitle,
                finisherName: row.displayName ??
                    AppLocalizations.of(context).eventResultRunner,
                durationS: row.durationS,
                distanceM: row.distanceM,
                rank: row.rank,
                date: certificateDate,
                clubName: clubName,
              ),
            ),
          ],
          if (moderation case final mod?) _actions(context, mod),
        ],
      ),
    );
  }

  Widget _actions(BuildContext context, ResultModeration mod) {
    final l10n = AppLocalizations.of(context);
    final approve =
        resultApprovalAction(row, myUserId: isMe ? row.userId : null);
    return AppMenuButton(
      enabled: !mod.busy,
      tooltip: l10n.eventResultActions(
          row.displayName ?? l10n.eventResultRunner),
      icon: const Icon(Icons.more_vert, size: 20),
      actions: [
        if (approve == true)
          AppBarAction(
            icon: const Icon(Icons.verified_outlined),
            label: l10n.eventResultApprove,
            description: l10n.eventResultApproveDescription,
            onPressed: () => mod.onApprove(row, true),
          ),
        if (approve == false)
          AppBarAction(
            icon: const Icon(Icons.remove_done),
            label: l10n.eventResultUnverify,
            description: l10n.eventResultUnverifyDescription,
            onPressed: () => mod.onApprove(row, false),
          ),
        AppBarAction(
          icon: const Icon(Icons.edit_outlined),
          label: l10n.eventResultEdit,
          description: l10n.eventResultEditDescription,
          onPressed: () => mod.onEdit(row),
        ),
      ],
    );
  }

  /// The badge flags a time the finish rule did NOT measure, so a device's
  /// automatic finish wears none, as on web (decisions § 1862).
  static String? _finishMethodLabel(BuildContext context, String? method) {
    final l10n = AppLocalizations.of(context);
    return switch (method) {
      'manual' => l10n.eventFinishMethodManual,
      'host' => l10n.eventFinishMethodHost,
      _ => null,
    };
  }

  static String _formatDuration(int s) {
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = s % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
    }
    return '$m:${sec.toString().padLeft(2, '0')}';
  }
}

/// Bottom sheet that lets a user attach one of their recent runs, or
/// record a DNF/DNS without a run.
class _SubmitTimeSheet extends StatefulWidget {
  final SocialService social;
  const _SubmitTimeSheet({required this.social});

  @override
  State<_SubmitTimeSheet> createState() => _SubmitTimeSheetState();
}

class _SubmitTimeSheetState extends State<_SubmitTimeSheet> {
  List<RecentRunRow> _runs = const [];
  bool _loading = true;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final runs = await widget.social.fetchRecentRuns(limit: 20);
      if (mounted)
        setState(() {
          _runs = runs;
          _loading = false;
        });
    } catch (_) {
      if (mounted)
        setState(() {
          _loading = false;
          _error = true;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return SheetScaffold(
      title: Text(l10n.eventSubmitTimeTitle),
      actions: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 4,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(
                    const _SubmitResultChoice(
                      runId: null,
                      durationS: 0,
                      distanceM: 0,
                      finisherStatus: 'dnf',
                    ),
                  ),
                  child: Text(l10n.eventRecordDnf),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(
                    const _SubmitResultChoice(
                      runId: null,
                      durationS: 0,
                      distanceM: 0,
                      finisherStatus: 'dns',
                    ),
                  ),
                  child: Text(l10n.eventRecordDns),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.eventSubmitCancel),
          ),
        ],
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.eventSubmitTimeSubtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          if (_loading)
            ListSkeleton.section(label: l10n.commonLoading, rows: 3)
          else if (_error)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.eventSubmitRunsLoadError,
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: _load,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: Text(l10n.errorStateRetry),
                  ),
                ],
              ),
            )
          else if (_runs.isEmpty)
            Text(l10n.eventNoRecentRuns, style: theme.textTheme.bodySmall)
          else
            for (final (i, r) in _runs.indexed) ...[
              if (i > 0) const Divider(height: 1),
              ListTile(
                dense: true,
                title: Text(
                  '${_dateLabel(r.startedAt, localeToTag(Localizations.localeOf(context)))} · ${formatDistanceForPref(r.distanceM)}',
                ),
                subtitle: Text(
                  '${_ResultRow._formatDuration(r.durationS)} · ${activityTypeLabelFor(l10n, r.activityType)}',
                ),
                trailing: const Icon(Icons.arrow_forward_ios, size: 14),
                onTap: () => Navigator.of(context).pop(
                  _SubmitResultChoice(
                    runId: r.id,
                    durationS: r.durationS,
                    distanceM: r.distanceM,
                    finisherStatus: 'finished',
                  ),
                ),
              ),
            ],
        ],
      ),
    );
  }

  static String _dateLabel(DateTime dt, String localeTag) =>
      formatDateMed(dt.toLocal(), localeTag);
}

/// The organiser's routine attach sheet: the shared [GymRoutinePicker], the
/// note that a routine replaces the session plan, and Cancel / Save. Pops
/// `(id: <choice>)`, where a null id clears the routine; dismissing pops null.
class _GymRoutineAttachSheet extends StatefulWidget {
  final String? initial;
  final List<({String id, String title})> routines;
  final bool hasSessionPlan;
  const _GymRoutineAttachSheet({
    required this.initial,
    required this.routines,
    required this.hasSessionPlan,
  });

  @override
  State<_GymRoutineAttachSheet> createState() => _GymRoutineAttachSheetState();
}

class _GymRoutineAttachSheetState extends State<_GymRoutineAttachSheet> {
  late String? _choice = widget.routines.any((r) => r.id == widget.initial)
      ? widget.initial
      : null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return SheetScaffold(
      title: Text(l10n.clubEventGymRoutineAttach),
      actions: OverflowBar(
        alignment: MainAxisAlignment.end,
        overflowAlignment: OverflowBarAlignment.end,
        spacing: 8,
        children: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            key: const Key('class-routine-save'),
            onPressed: () => Navigator.of(context).pop((id: _choice)),
            child: Text(l10n.clubEventGymRoutineSave),
          ),
        ],
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GymRoutinePicker(
            fieldKey: const Key('class-routine-picker'),
            value: _choice,
            routines: widget.routines,
            onChanged: (v) => setState(() => _choice = v),
          ),
          if (widget.hasSessionPlan && _choice != null) ...[
            const SizedBox(height: 8),
            Text(
              l10n.clubEventGymRoutineReplacesPlan,
              key: const Key('class-routine-replaces-plan'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The organiser's session-plan attach sheet: the shared [SessionPlanPicker],
/// the note that a plan replaces the gym routine, and Cancel / Save. Pops
/// `(id: <choice>)`, where a null id clears the plan; dismissing pops null.
class _SessionPlanAttachSheet extends StatefulWidget {
  final String? initial;
  final List<({String id, String title})> plans;
  final bool hasGymRoutine;
  const _SessionPlanAttachSheet({
    required this.initial,
    required this.plans,
    required this.hasGymRoutine,
  });

  @override
  State<_SessionPlanAttachSheet> createState() =>
      _SessionPlanAttachSheetState();
}

class _SessionPlanAttachSheetState extends State<_SessionPlanAttachSheet> {
  late String? _choice = widget.plans.any((p) => p.id == widget.initial)
      ? widget.initial
      : null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return SheetScaffold(
      title: Text(l10n.clubEventSessionPlanAttach),
      actions: OverflowBar(
        alignment: MainAxisAlignment.end,
        overflowAlignment: OverflowBarAlignment.end,
        spacing: 8,
        children: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            key: const Key('session-sequence-save'),
            onPressed: () => Navigator.of(context).pop((id: _choice)),
            child: Text(l10n.clubEventSessionPlanSave),
          ),
        ],
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SessionPlanPicker(
            fieldKey: const Key('session-sequence-picker'),
            value: _choice,
            plans: widget.plans,
            onChanged: (v) => setState(() => _choice = v),
          ),
          if (widget.hasGymRoutine && _choice != null) ...[
            const SizedBox(height: 8),
            Text(
              l10n.clubEventSessionPlanReplacesRoutine,
              key: const Key('session-sequence-replaces-routine'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// An attendee with no display name is shown as their runner handle rather
/// than an indistinguishable "Member" (decisions § 2365).
String _shownName(AppLocalizations l10n, String? name, String userId) =>
    name ??
    runnerHandle(
      userId,
      handle: (slug) => l10n.liveRunnerHandle(slug),
      anonymous: l10n.liveRunnerAnonymous,
    );
