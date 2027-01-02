import 'dart:async';
import 'dart:io';
import 'package:api_client/api_client.dart' show ApiClient;
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show ClientException;
import 'package:ui_kit/ui_kit.dart' show TextLane;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ui_kit/ui_kit.dart';
import '../lib/backend_timeout.dart' show kBackendLoadTimeout;
import '../lib/course_gates.dart' show CourseGate, GateSource;
import '../lib/event_category.dart';
import '../lib/event_gym_template.dart';
import '../lib/event_host_cancel.dart' show RefundableOrder;
import '../lib/event_park_course.dart';
import '../lib/gym_routine.dart' show PlannedExercise, PlannedRoutine, PlannedSet;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';
import '../lib/race_results_poll.dart' show RaceResultsPoll;
import '../lib/screens/event_detail_screen.dart';
import '../lib/session_steps.dart';
import '../lib/social_service.dart';
import '../lib/widgets/course_lines_map.dart';
import '../lib/widgets/loading_skeletons.dart';
import '../lib/widgets/option_dialog.dart';
import '../lib/widgets/section_scroll_view.dart';
import 'exercise_demo_gate_on.dart';
import 'pump_until.dart';
import 'realtime_drain.dart';
import 'screen_rules.dart';
import 'worst_case_layout.dart';
import 'supabase_test_init.dart';

ClubView _club(String? viewerRole) => ClubView(
  row: ClubRow(kind: 'club', 
    shadowHidden: false,
    id: 'club-1',
    slug: 'club-1',
    name: 'Club',
    description: null,
    locationLabel: null,
    isPublic: true,
    joinPolicy: 'open',
    ownerId: 'owner-1',
    createdAt: DateTime(2026, 1, 1),
    memberCount: 1,
    isVerified: false,
    requiresActivityWaiver: false,
  ),
  memberCount: 1,
  viewerRole: viewerRole,
  viewerStatus: viewerRole == null ? null : 'active',
  joinPolicy: 'open',
);

/// Renders one upcoming athletic event (so the RSVP row shows) and throws
/// on the RSVP write to drive the swallowed-failure banner.
class _RsvpFailSocial extends SocialService {
  _RsvpFailSocial([this.failure]);
  int rsvpCalls = 0;

  /// What the RSVP write throws; a generic failure by default.
  final Object? failure;

  @override
  Future<FundraiserView?> fetchFundraiserForEvent(String eventId) async =>
      null;

  /// The screen gates on the viewer id, so a fake must declare who is
  /// looking rather than falling through to a real Supabase read.
  @override
  String? get currentUserId => 'u-viewer';
  @override
  Future<ReturnedPayment?> fetchMyReturnedPayment(
    String eventId,
    DateTime instance,
  ) async => null;
  @override
  Future<ClubView?> fetchClubBySlug(String slug) async => null;
  @override
  Future<bool> canReadEvent(String eventId) async => true;

  @override
  Future<EventView?> fetchEventById(String eventId) async => EventView(
    row: EventRow(
      raceStartMode: 'host_go',
      id: 'e1',
      clubId: 'club-1',
      title: 'Saturday Long Run',
      startsAt: DateTime.utc(2026, 6, 20, 8),
      authorId: 'host',
      category: 'run',
      isPublic: true,
    ),
    byday: null,
    attendeeCount: 0,
    viewerRsvp: null,
    nextInstanceStart: DateTime.utc(2026, 6, 20, 8),
  );
  @override
  Future<List<AttendeeView>> fetchAttendees(
    String eventId,
    DateTime instance,
  ) async => const [];
  @override
  Future<List<EventResultView>> fetchEventResults(
    String eventId,
    DateTime instance,
  ) async => const [];
  @override
  Future<RaceSessionRow?> fetchRaceSession(
    String eventId,
    DateTime instance,
  ) async => null;
  @override
  Future<({double lat, double lng})?> fetchEventMeetPoint(
    String eventId,
  ) async => null;
  @override
  Future<Set<DateTime>> fetchCancelledInstances(String eventId) async =>
      const {};
  @override
  Future<String?> rsvpEvent(
    String eventId,
    String status,
    DateTime instance, {
    String? courseId,
  }) async {
    rsvpCalls++;
    throw failure ?? Exception('network down');
  }

  @override
  Future<List<EventCourseView>> fetchEventCourses(String eventId) async =>
      const [];
}

/// Configurable fake that drives the happy paths: a club (role configurable),
/// an athletic event, a canned attendee list, and a recording RSVP write.
class _EventSocial extends SocialService {
  @override
  Future<FundraiserView?> fetchFundraiserForEvent(String eventId) async =>
      null;

  /// The screen gates on the viewer id, so a fake must declare who is
  /// looking rather than falling through to a real Supabase read.
  @override
  String? get currentUserId => viewer;

  _EventSocial({
    this.club,
    this.category = 'run',
    this.attendees = const [],
    this.viewerRsvp,
    this.cancelled = const {},
    this.paceTargetSec,
    this.courses = const [],
    this.raceStatus,
    this.dnfCount,
    this.frozen = const {},
    this.startMode = 'host_go',
    this.parkCourse,
  });
  /// The park course the event names (#1627), as the read parses it.
  EventParkCourse? parkCourse;

  /// The one-off's start, and whether it is still ahead and not called off.
  DateTime? startsAt;
  bool live = true;

  /// What the read of the already-started occurrence answers.
  bool goingStarted = false;
  bool goingStartedFails = false;
  final goingStartedAsked = <DateTime>[];

  @override
  Future<bool> fetchViewerGoingTo(String eventId, DateTime instance) async {
    goingStartedAsked.add(instance);
    if (goingStartedFails) throw StateError('cancellations unreadable');
    return goingStarted;
  }
  final courseTimesAsked = <DateTime>[];

  @override
  Future<List<EventCourseTime>> fetchEventCourseTimes(
    String eventId,
    DateTime instance,
  ) async {
    courseTimesAsked.add(instance);
    if (courseTimesFail) throw StateError('times unreadable');
    return courseTimes;
  }

  bool courseTimesFail = false;
  List<EventCourseTime> courseTimes = const [];
  /// The event's race start mode (#1306), copied onto its session.
  String startMode;
  int delayCalls = 0;
  List<EventCourseView> courses;
  /// The occurrence's frozen courses; a non-empty map also stamps the race
  /// session's courses_frozen_at.
  Map<String, FrozenRaceCourse> frozen;
  int armCalls = 0;
  /// The occurrence's race session status, or null for none.
  String? raceStatus;
  bool raceReadFails = false;
  int raceReads = 0;
  bool coursesReadFails = false;
  int coursesReads = 0;

  /// The returned payment, whether its read fails, and who is looking.
  ReturnedPayment? returned;
  bool returnedFails = false;
  String viewer = 'u-viewer';

  @override
  Future<ReturnedPayment?> fetchMyReturnedPayment(
    String eventId,
    DateTime instance,
  ) async {
    if (payGates.isNotEmpty) await payGates.removeAt(0).future;
    return returnedFails ? throw const SocketException('offline') : returned;
  }

  @override
  Future<List<RefundableOrder>> fetchRefundOrders(String eventId) async =>
      const [];

  /// The next payment checks wait here, in turn.
  final payGates = <Completer<void>>[];

  bool priced = false;

  @override
  Future<bool> eventHasPrice(String eventId) async =>
      priceFails ? throw const SocketException('offline') : priced;
  bool priceFails = false;

  /// Every write waits here, having reached the server.
  Completer<void>? holdWrites;
  final writes = <String>[];

  /// What the server stores for a `going`.
  String? storedStatus;

  /// The connection drops once a write is on its way.
  bool dropWrites = false;

  Future<void> _write(String name) async {
    writes.add(name);
    if (dropWrites) {
      throw ClientException(
          'Connection closed before full header was received');
    }
    await holdWrites?.future;
  }

  @override
  Future<void> markAttendance(String eventId, String userId, DateTime instance,
          String? attendance) =>
      _write('attendance $attendance');

  @override
  Future<void> removeEventResult(String eventId, DateTime instance) =>
      _write('remove');

  @override
  Future<void> approveEventResult({
    required String eventId,
    required DateTime instance,
    required String userId,
    required bool approve,
  }) =>
      _write('approve $approve');

  @override
  Future<void> submitEventResult({
    required String eventId,
    required DateTime instance,
    required int durationS,
    required double distanceM,
    String? runId,
    String finisherStatus = 'finished',
    double? ageGradePct,
    String? note,
    String? courseId,
    int? gunTimeS,
    int? chipTimeS,
    String? finishMethod,
    RaceCrossings crossings = RaceCrossings.none,
  }) =>
      _write('submit');

  /// Every read the page opens with fails.
  bool offline = false;

  /// The next page load waits here before it reads anything.
  Completer<void>? holdLoad;

  /// The occurrences whose race read waits.
  final raceHolds = <DateTime, Completer<void>>{};
  Completer<void>? holdCourses;
  Completer<void>? holdEnd;
  Completer<bool>? holdEnsure;
  final ended = <DateTime>[];

  @override
  Future<RaceSessionRow> endRace({
    required String eventId,
    required DateTime instance,
    String status = 'finished',
  }) async {
    ended.add(instance);
    await holdEnd?.future;
    final at = DateTime.utc(2026, 6, 20, 8);
    return RaceSessionRow(
      startMode: startMode,
      eventId: eventId,
      instanceStart: instance,
      status: status,
      startedAt: at,
      finishedAt: at,
      createdAt: at,
      updatedAt: at,
      isAutoApprove: true,
    );
  }

  /// The occurrences whose attendees cannot be read.
  final attendeesFailAt = <DateTime>{};
  String? recurrenceFreq;
  /// What `race_pending_dnf_count` answers; null when it cannot be read.
  int? dnfCount;
  int dnfPreviewCalls = 0;
  String? lastRsvpCourseId;
  ClubView? club;
  String category;
  List<AttendeeView> attendees;
  String? viewerRsvp;
  Set<DateTime> cancelled;

  /// False when the event read could not check for cancellations.
  bool cancellationsKnown = true;

  /// The page's own cancellation read fails.
  bool cancelledReadFails = false;
  Duration? raceStartsIn;

  /// What the check at the RSVP press answers; null makes it throw.
  bool? calledOffAtPress = false;
  int pressChecks = 0;

  /// What the server answers an RSVP with; null accepts it.
  Object? rsvpRefusal;
  final rsvpInstances = <DateTime>[];
  bool eventGone = false;

  @override
  Future<bool> isOccurrenceCalledOff(String eventId, DateTime instance) async {
    pressChecks++;
    return calledOffAtPress ?? (throw const SocketException('offline'));
  }

  double? paceTargetSec;
  int rsvpCalls = 0;
  int clearCalls = 0;
  String? lastRsvpStatus;

  @override
  Future<ClubView?> fetchClubBySlug(String slug) async {
    final hold = holdLoad;
    holdLoad = null;
    pageReads++;
    await hold?.future;
    if (offline) throw const SocketException('offline');
    return club;
  }

  @override
  Future<EventView?> fetchEventById(String eventId) async => eventGone ? null : EventView(
    row: EventRow(
      raceStartMode: startMode,
      id: 'e1',
      clubId: 'club-1',
      title: 'Saturday Long Run',
      startsAt: startsAt ?? DateTime.utc(2026, 6, 20, 8),
      authorId: 'host',
      category: category,
      distanceM: 21097,
      recurrenceFreq: recurrenceFreq,
      paceTargetSec: paceTargetSec,
      isPublic: true,
    ),
    byday: null,
    attendeeCount: attendees.length,
    viewerRsvp: viewerRsvp,
    nextInstanceStart: startsAt ?? DateTime.utc(2026, 6, 20, 8),
    hasLiveOccurrence: live,
    cancellationsKnown: cancellationsKnown,
    parkCourse: parkCourse,
  );
  @override
  Future<Set<DateTime>?> fetchCancelledInstances(String eventId) async =>
      cancelledReadFails ? null : cancelled;

  @override
  Future<List<AttendeeView>> fetchAttendees(
    String eventId,
    DateTime instance,
  ) async {
    attendeeReads++;
    await holdAttendees?.future;
    return attendeesFailAt.contains(instance)
        ? throw const SocketException('offline')
        : attendees;
  }

  Completer<void>? holdAttendees;
  @override
  Future<List<EventResultView>> fetchEventResults(
    String eventId,
    DateTime instance,
  ) async =>
      resultsFail ? throw const SocketException('offline') : results;
  bool resultsFail = false;
  List<EventResultView> results = const [];
  @override
  Future<RaceSessionRow?> fetchRaceSession(
    String eventId,
    DateTime instance,
  ) async {
    await raceHolds[instance]?.future;
    if (raceReadFails) throw const SocketException('offline');
    raceReads++;
    // As the service does: no row for a race it is owed asks for it again.
    if (raceStatus == null && startMode != 'host_go') await holdEnsure?.future;
    final status = raceStatus;
    if (status == null) return null;
    final at = DateTime.utc(2026, 6, 20, 8);
    // A scheduled or self-timed start an hour ahead while armed, an hour
    // behind while running, on the real clock the panel reads.
    final start = DateTime.now().toUtc().add(raceStartsIn ??
        Duration(hours: status == 'armed' ? 1 : -1));
    return RaceSessionRow(
      startMode: startMode,
      scheduledStartAt: startMode == 'scheduled' ? start : null,
      windowOpensAt: startMode == 'self_timed' ? start : null,
      windowClosesAt: startMode == 'host_go'
          ? null
          : start.add(const Duration(hours: 3)),
      eventId: eventId,
      instanceStart: instance,
      status: status,
      startedAt: status == 'armed' || status == 'cancelled' ? null : at,
      createdAt: at,
      updatedAt: at,
      isAutoApprove: true,
      coursesFrozenAt: frozen.isEmpty ? null : at,
    );
  }

  @override
  Future<Map<String, FrozenRaceCourse>> fetchRaceSessionCourses(
    String eventId,
    DateTime instance,
  ) async => frozen;

  @override
  Future<RaceSessionRow> armRace({
    required String eventId,
    required DateTime instance,
    bool isAutoApprove = true,
  }) async {
    armCalls++;
    final at = DateTime.utc(2026, 6, 20, 8);
    return RaceSessionRow(
      startMode: 'host_go',
      eventId: eventId,
      instanceStart: instance,
      status: 'armed',
      createdAt: at,
      updatedAt: at,
      isAutoApprove: isAutoApprove,
    );
  }

  @override
  Future<bool> ensureRaceSession(String eventId, DateTime instance) =>
      holdEnsure?.future ?? Future.value(true);

  @override
  Future<Duration?> fetchServerClockOffset() async => Duration.zero;

  @override
  Future<RaceSessionRow> delayRaceStart({
    required String eventId,
    required DateTime instance,
    required bool selfTimed,
    required DateTime start,
  }) async {
    delayCalls++;
    final at = DateTime.utc(2026, 6, 20, 8);
    return RaceSessionRow(
      startMode: startMode,
      scheduledStartAt: selfTimed ? null : start,
      windowOpensAt: selfTimed ? start : null,
      windowClosesAt: start.add(const Duration(hours: 3)),
      eventId: eventId,
      instanceStart: instance,
      status: 'armed',
      createdAt: at,
      updatedAt: at,
      isAutoApprove: true,
    );
  }

  @override
  Future<int?> fetchRaceDnfPreview(String eventId, DateTime instance) async {
    dnfPreviewCalls++;
    return dnfCount;
  }

  @override
  Future<({double lat, double lng})?> fetchEventMeetPoint(
    String eventId,
  ) async => null;
  @override
  Future<String?> rsvpEvent(
    String eventId,
    String status,
    DateTime instance, {
    String? courseId,
  }) async {
    rsvpCalls++;
    rsvpInstances.add(instance);
    final refusal = rsvpRefusal;
    if (refusal != null) throw refusal;
    lastRsvpStatus = status;
    lastRsvpCourseId = courseId;
    await _write('rsvp $status');
    return storedStatus ?? status;
  }

  @override
  Future<List<EventCourseView>> fetchEventCourses(String eventId) async {
    coursesReads++;
    await holdCourses?.future;
    return coursesReadFails ? throw const SocketException('offline') : courses;
  }

  @override
  Future<void> clearRsvp(String eventId, DateTime instance) async {
    clearCalls++;
    final refusal = rsvpRefusal;
    if (refusal != null) throw refusal;
    await _write('clear');
  }

  /// Whether an order stands behind the viewer's place; null makes the read
  /// fail.
  bool? orderHeld = false;

  @override
  Future<bool> holdsEventOrder(String eventId, DateTime instance) async =>
      orderHeld ?? (throw const SocketException('offline'));

  @override
  RealtimeChannel subscribeToEvent(
    String eventId,
    void Function(EventPageChange) onChange,
  ) {
    changed = onChange;
    this.onChange = () => onChange(EventPageChange.ownPlace);
    return Supabase.instance.client.channel('test-$eventId');
  }

  /// The page's realtime handler, for a change that lands mid-test;
  /// [onChange] is the one that reads the whole page.
  void Function(EventPageChange)? changed;
  void Function()? onChange;
  int pageReads = 0;
  int attendeeReads = 0;

  /// Whether the event is still there is answered when this completes.
  Completer<void>? holdLook;

  int looks = 0;
  bool lookFails = false;

  @override
  Future<bool> canReadEvent(String eventId) async {
    looks++;
    await holdLook?.future;
    if (lookFails || offline) throw const SocketException('offline');
    return !eventGone;
  }
}

/// Drives the Submit-time sheet's failure path: a recent-runs fetch that
/// always throws, so the sheet must show the error + retry affordance
/// instead of spinning forever.
class _RecentRunsFailSocial extends _EventSocial {
  _RecentRunsFailSocial({super.club});
  int fetchRecentRunsCalls = 0;

  @override
  Future<List<RecentRunRow>> fetchRecentRuns({int limit = 20}) async {
    fetchRecentRunsCalls++;
    throw Exception('network down');
  }
}

/// The result WRITE always fails — drives the submit-failure banner and
/// its Retry action (which must re-send the picked result, not re-open
/// the sheet).
class _SubmitFailSocial extends _EventSocial {
  _SubmitFailSocial({super.club});
  int submitCalls = 0;

  @override
  Future<List<RecentRunRow>> fetchRecentRuns({int limit = 20}) async =>
      const [];

  @override
  Future<void> submitEventResult({
    required String eventId,
    required DateTime instance,
    required int durationS,
    required double distanceM,
    String? runId,
    String finisherStatus = 'finished',
    double? ageGradePct,
    String? note,
    String? courseId,
    int? gunTimeS,
    int? chipTimeS,
    String? finishMethod,
    RaceCrossings crossings = RaceCrossings.none,
  }) async {
    submitCalls++;
    throw Exception('network down');
  }
}

/// A class event carrying an attached gym routine (decisions § 1869) or
/// session plan. The fake applies the organiser's writes the way the database
/// does: attaching either one clears the other in the same write (§ 1884).
class _ClassRoutineSocial extends _EventSocial {
  _ClassRoutineSocial({super.club, this.gymRoutineId, this.sessionPlanId})
      : super(category: 'class');
  String? gymRoutineId;
  String? sessionPlanId;
  bool failWrite = false;
  bool failPlanWrite = false;
  bool failOptions = false;
  bool narrowOptions = false;
  final List<String?> routineWrites = [];
  final List<String?> planWrites = [];

  @override
  Future<List<({String id, String title})>> fetchSessionPlanOptions() async {
    if (failOptions) throw Exception('down');
    return [
      if (!narrowOptions) (id: 'plan-flow', title: 'Morning Flow'),
      (id: 'plan-core', title: 'Core Pilates'),
    ];
  }

  @override
  Future<void> setEventSessionPlan(String eventId, String? id) async {
    planWrites.add(id);
    if (failPlanWrite) throw Exception('rls');
    sessionPlanId = id;
    if (id != null) gymRoutineId = null;
  }

  @override
  Future<EventView?> fetchEventById(String eventId) async => EventView(
    row: EventRow(
      raceStartMode: 'host_go',
      id: 'e1',
      clubId: 'club-1',
      title: 'Strength Class',
      startsAt: DateTime.utc(2026, 6, 20, 8),
      authorId: 'host',
      category: 'class',
      isPublic: true,
      gymRoutineId: gymRoutineId,
      sessionPlanId: sessionPlanId,
    ),
    byday: null,
    attendeeCount: 0,
    viewerRsvp: null,
    nextInstanceStart: DateTime.utc(2026, 6, 20, 8),
  );

  @override
  Future<List<({String id, String title})>> fetchClubGymRoutineOptions(
    String clubId,
  ) async {
    if (failOptions) throw Exception('down');
    return [
      if (!narrowOptions) (id: 'r-lower', title: 'Lower Body'),
      (id: 'r-upper', title: 'Upper Body'),
    ];
  }

  @override
  Future<void> setEventGymRoutine(String eventId, String? id) async {
    routineWrites.add(id);
    if (failWrite) throw Exception('rls');
    gymRoutineId = id;
    if (id != null) sessionPlanId = null;
  }
}

/// Answers the profile read the course times name their runners through.
class _CourseTimeProfilesApi extends ApiClient {
  @override
  Future<Map<String, ({String? name, String? avatarUrl})>> fetchGroupProfiles(
    List<String> userIds,
  ) async =>
      {
        'u1': (name: 'Ana Runner', avatarUrl: 'https://cdn.example/ana.jpg'),
      };
}

/// Answers the routine read for the routines this viewer can read; any other
/// id reads as null, which is what RLS hands a non-member.
class _RoutineApi extends ApiClient {
  _RoutineApi({
    this.readable = const {'r-lower', 'r-upper'},
    this.readablePlans = const {},
  });
  final Set<String> readable;

  /// Session plans this viewer can read, as [readable] is for routines.
  final Set<String> readablePlans;

  bool failReads = false;

  static final _at = DateTime.utc(2026, 6, 1);

  static GymRoutineExerciseRow _exercise(String routineId, String name, int pos) =>
      GymRoutineExerciseRow(
        id: '$routineId-$pos',
        routineId: routineId,
        exerciseName: name,
        exerciseKey: name.toLowerCase(),
        position: pos,
        modality: 'reps',
        progression: 'none',
        progressionParams: const <String, dynamic>{},
      );

  static List<GymRoutineSetRow> _sets(String exerciseId, int n) => [
    for (var i = 0; i < n; i++)
      GymRoutineSetRow(
        id: '$exerciseId-s$i',
        routineExerciseId: exerciseId,
        setIndex: i,
        setType: 'working',
        targetRepsMin: 5,
      ),
  ];

  @override
  Future<({
    GymRoutineRow routine,
    List<({GymRoutineExerciseRow exercise, List<GymRoutineSetRow> sets})> exercises,
  })?> fetchGymRoutineDetail(String id) async {
    if (failReads) throw Exception('down');
    if (!readable.contains(id)) return null;
    final lower = id == 'r-lower';
    final plan = lower
        ? [('Back Squat', 3), ('Romanian Deadlift', 1)]
        : [('Bench Press', 2)];
    final exercises = [
      for (final (i, (name, _)) in plan.indexed) _exercise(id, name, i),
    ];
    return (
      routine: GymRoutineRow(
        id: id,
        authorId: 'host',
        title: lower ? 'Lower Body' : 'Upper Body',
        periodisation: 'none',
        exerciseCount: exercises.length,
        lastModifiedAt: _at,
        createdAt: _at,
        clubId: 'club-1',
        isPublicTemplate: false,
      ),
      exercises: [
        for (final (i, ex) in exercises.indexed)
          (exercise: ex, sets: _sets(ex.id, plan[i].$2)),
      ],
    );
  }

  @override
  Future<({
    SessionPlanRow plan,
    List<SessionPlanBlockRow> blocks,
    List<SessionPlanItemRow> items,
    bool isOfficial,
  })?> fetchSessionPlan(String id) async {
    if (failReads) throw Exception('down');
    if (!readablePlans.contains(id)) return null;
    final flow = id == 'plan-flow';
    return (
      plan: SessionPlanRow(
        id: id,
        authorId: 'host',
        title: flow ? 'Morning Flow' : 'Core Pilates',
        isPublic: false,
        waitBetweenSteps: false,
        fromClubTemplate: false,
        createdAt: _at,
        updatedAt: _at,
      ),
      blocks: [
        SessionPlanBlockRow(
          id: '$id-b0',
          planId: id,
          position: 0,
          rounds: id == 'plan-circuit' ? 2 : 1,
        ),
      ],
      items: flow
          ? [
              SessionPlanItemRow(
                id: '$id-i0',
                planId: id,
                blockId: '$id-b0',
                position: 0,
                movementName: 'Cat-Cow',
                kind: 'flow',
                durationS: 30,
                perSide: false,
                repeats: 1,
                sideOrder: 'alternate',
                cue: 'Breathe with the spine',
              ),
              SessionPlanItemRow(
                id: '$id-i1',
                planId: id,
                blockId: '$id-b0',
                position: 1,
                movementName: 'Pigeon',
                kind: 'hold',
                durationS: 45,
                perSide: true,
                repeats: 1,
                sideOrder: 'alternate',
              ),
            ]
          : [
              SessionPlanItemRow(
                id: '$id-i0',
                planId: id,
                blockId: '$id-b0',
                position: 0,
                movementName: 'Hundred',
                kind: 'reps',
                reps: 100,
                perSide: false,
                repeats: 1,
                sideOrder: 'alternate',
              ),
            ],
      isOfficial: false,
    );
  }
}

EventCourseView _testCourse(String id, String name) => EventCourseView(
      id: id,
      eventId: 'e1',
      routeId: null,
      name: name,
      distanceM: 10000,
      sortOrder: 0,
      finishLat: null,
      finishLng: null,
    );

bool _supabaseReady = false;

Future<void> _ensureSupabase() async {
  if (_supabaseReady) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  await initializeTestSupabase();
  _supabaseReady = true;
}

Future<void> _pump(WidgetTester tester) {
  return tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: EventDetailScreen(
        social: SocialService(),
        clubSlug: 'fake-slug',
        eventId: 'fake-event-id',
      ),
    ),
  );
}

/// The event reads, its viewer's answer does not, until the reread.
class _UnreadAnswerSocial extends _RsvpFailSocial {
  String? answer;
  bool rereadWorks = true;
  int rereads = 0;
  int eventReads = 0;
  int cleared = 0;

  @override
  Future<EventView?> fetchEventById(String eventId) async {
    eventReads++;
    return (await super.fetchEventById(eventId))!.withAnswers(
      goingCount: null,
      viewerRsvp: null,
      viewerRsvpKnown: false,
    );
  }

  @override
  Future<EventView> rereadEventAnswers(EventView e) async {
    rereads++;
    return rereadWorks
        ? e.withAnswers(goingCount: 1, viewerRsvp: answer, viewerRsvpKnown: true)
        : e;
  }

  @override
  Future<void> clearRsvp(String eventId, DateTime instance) async {
    cleared++;
  }
}

/// An open self-timed race whose viewer's answer was not read.
class _UnreadSelfTimedSocial extends _EventSocial {
  _UnreadSelfTimedSocial()
      : super(
          club: _club('member'),
          raceStatus: 'running',
          startMode: 'self_timed',
        );

  @override
  Future<EventView?> fetchEventById(String eventId) async =>
      (await super.fetchEventById(eventId))!.withAnswers(
        goingCount: null,
        viewerRsvp: null,
        viewerRsvpKnown: false,
      );
}

/// The event's own read gave up on the called-off dates, and the page's second
/// read of them never answers.
class _StalledDatesSocial extends _EventSocial {
  _StalledDatesSocial() {
    cancellationsKnown = false;
  }

  @override
  Future<Set<DateTime>?> fetchCancelledInstances(String eventId) =>
      Completer<Set<DateTime>?>().future;
}

/// The called-off dates are read by [later] once it is set.
class _LaterDatesSocial extends _EventSocial {
  _LaterDatesSocial({super.club, super.attendees});

  Future<Set<DateTime>?> Function()? later;

  @override
  Future<Set<DateTime>?> fetchCancelledInstances(String eventId) =>
      later?.call() ?? super.fetchCancelledInstances(eventId);
}

/// A phone-tall page: the hero holds the RSVP, so what these tests tap lower
/// down is past the default 600 dp view.
void _tallTest(String description, WidgetTesterCallback body) =>
    realtimeWidgetTest(description, (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await body(tester);
    });

Widget _eventApp(SocialService social) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: EventDetailScreen(
        social: social,
        clubSlug: 'fake-slug',
        eventId: 'fake-event-id',
      ),
    );

class _RefusedEndSocial extends _EventSocial {
  _RefusedEndSocial() : super(club: _club('owner'), raceStatus: 'running');

  int reads = 0;
  final holds = <int, Completer<void>>{};

  @override
  Future<RaceSessionRow?> fetchRaceSession(
      String eventId, DateTime instance) async {
    await holds[++reads]?.future;
    return super.fetchRaceSession(eventId, instance);
  }

  @override
  Future<RaceSessionRow> endRace({
    required String eventId,
    required DateTime instance,
    String status = 'finished',
  }) async =>
      throw const SocketException('refused');
}

void main() {
  setUpAll(_ensureSupabase);

  worstCaseTestWidgets('Event detail', (tester, locale) async {
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: EventDetailScreen(
        social: _EventSocial(club: _club('member'), viewerRsvp: 'going'),
        clubSlug: 'fake-slug',
        eventId: 'fake-event-id',
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('event-hero')), findsOneWidget);
    await walkScrollable(tester, primaryScrollable(), 'Event detail');
    // The checks run before the realtime drain unmounts the page.
    expectTitlesNotCut(tester, 'Event detail [$locale]');
    await drainRealtimeTimers(tester);
  });

  group('EventDetailScreen — initial render', () {
    _tallTest('first frame shows a skeleton of the detail page', (
      tester,
    ) async {
      // Reason: while _loading is true the screen holds the layout it will
      // settle into, not a centred figure on an empty page (decisions § 2288).
      await _pump(tester);
      expect(find.byType(SectionedDetailSkeleton), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
    });

    _tallTest('the loading frame already carries the app bar',
        (tester) async {
      // Back is reachable while the fetch is in flight, and the bar does not
      // pop in when the content lands.
      await _pump(tester);
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byType(BackButton), findsNothing,
          reason: 'a pumped root route has nothing to go back to');
    });
  });

  group('EventDetailScreen — a finished race without realtime', () {
    Future<_EventSocial> pumpWith(WidgetTester tester, String? status) async {
      final social = _EventSocial(club: _club('member'), raceStatus: status);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: EventDetailScreen(
            social: social,
            clubSlug: 'fake-slug',
            eventId: 'fake-event-id',
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      return social;
    }

    List<EventResultView> lateResult() => [
          EventResultView(
            id: 'r-late',
            userId: 'u-late',
            displayName: 'Late Finisher',
            runId: null,
            durationS: 1500,
            distanceM: 5000,
            rank: 1,
            finisherStatus: 'finished',
            organiserApproved: true,
            ageGradePct: null,
            note: null,
            createdAt: DateTime.utc(2026, 6, 20, 9),
          ),
        ];

    _tallTest('a result filed after the finish appears by itself',
        (tester) async {
      final social = await pumpWith(tester, 'finished');
      social.results = lateResult();
      await tester.pump(const Duration(seconds: 151));
      await tester.pump();
      expect(find.text('Late Finisher', skipOffstage: false), findsOneWidget);
    });

    _tallTest('results that cannot be read again stay, and it says so',
        (tester) async {
      final social = await pumpWith(tester, 'finished');
      social
        ..results = lateResult()
        ..resultsFail = true;
      await tester.pump(const Duration(seconds: 151));
      await tester.pump();
      final stale = find.byKey(const Key('event-results-stale'));
      expect(stale, findsOneWidget);

      social.resultsFail = false;
      await tester.ensureVisible(stale);
      await tester.tap(
          find.descendant(of: stale, matching: find.text('Retry')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(stale, findsNothing);
      expect(find.text('Late Finisher', skipOffstage: false), findsOneWidget);
    });

    // A page load held open while the check behind it is asked and answered.
    Future<Completer<void>> loadThenCheck(
        WidgetTester tester, _EventSocial social, void Function() since) async {
      addTearDown(() => RaceResultsPoll.clock = DateTime.now);
      final hold = social.holdAttendees = Completer<void>();
      social.changed!(EventPageChange.ownPlace);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 50));
      expect(social.pageReads, 2);
      since();
      RaceResultsPoll.clock =
          () => DateTime.now().add(const Duration(minutes: 5));
      // Not through resumed, which reads the page again.
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      return hold;
    }

    _tallTest('a load begun before a failed check does not take it back',
        (tester) async {
      final social = await pumpWith(tester, 'finished');
      final hold =
          await loadThenCheck(tester, social, () => social.resultsFail = true);
      final stale = find.byKey(const Key('event-results-stale'));
      expect(stale, findsOneWidget);
      hold.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(stale, findsOneWidget);
    });

    _tallTest('a race row that is there needs no look of its own',
        (tester) async {
      final social = await pumpWith(tester, 'finished');
      late int races;
      final hold = await loadThenCheck(tester, social, () {
        races = social.raceReads;
        social.lookFails = true;
      });
      expect(social.raceReads, races + 1);
      expect(social.looks, 1, reason: "the page's own check, also due");
      expect(find.byKey(const Key('event-results-stale')), findsNothing);
      hold.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    });

    _tallTest('nor one whose race read came back with no row', (tester) async {
      final social = await pumpWith(tester, 'finished');
      late int races;
      final hold = await loadThenCheck(tester, social, () {
        races = social.raceReads;
        social
          ..raceStatus = null
          ..lookFails = true;
      });
      expect(social.raceReads, races + 1);
      const ownCheck = 1;
      expect(social.looks - ownCheck, 1,
          reason: 'no race row is believed only once the event is looked for');
      final stale = find.byKey(const Key('event-results-stale'));
      expect(stale, findsOneWidget);
      hold.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(stale, findsOneWidget);
    });

    _tallTest('nor draw its older results over the ones the check read',
        (tester) async {
      final social = await pumpWith(tester, 'finished');
      final hold = await loadThenCheck(
          tester, social, () => social.results = lateResult());
      final late = find.text('Late Finisher', skipOffstage: false);
      expect(late, findsOneWidget);
      hold.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(late, findsOneWidget);
    });

    _tallTest('a last check that fails says so, and that there are no more',
        (tester) async {
      RaceResultsPoll.clock = tester.binding.clock.now;
      addTearDown(() => RaceResultsPoll.clock = DateTime.now);
      final social = await pumpWith(tester, 'finished');
      social.resultsFail = true;
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(minutes: 2));
      }
      expect(
          find.text(
              "Couldn't load the results. This page has stopped checking for "
              'new results. The list may be out of date.',
              skipOffstage: false),
          findsOneWidget);
    });

    _tallTest('an event with no race is not polled', (tester) async {
      final social = await pumpWith(tester, null);
      social.resultsFail = true;
      await tester.pump(const Duration(minutes: 10));
      expect(find.byKey(const Key('event-results-stale')), findsNothing);
    });
  });

  group('EventDetailScreen — a race armed while the page is open', () {
    Future<_EventSocial> pumpAt(WidgetTester tester, Duration untilStart,
        {String? status, String category = 'run'}) async {
      final social = _EventSocial(
        club: _club('owner'),
        category: category,
        raceStatus: status,
      )..startsAt = DateTime.now().add(untilStart);
      await tester.pumpWidget(_eventApp(social));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      return social;
    }

    _tallTest('Arm and GO are seen with no realtime', (tester) async {
      final social = await pumpAt(tester, const Duration(minutes: 30));
      expect(find.text('Not armed'), findsOneWidget);
      social.raceStatus = 'armed';
      await tester.pump(const Duration(seconds: 38));
      await tester.pump();
      expect(find.byKey(const ValueKey('race-go')), findsOneWidget);
      social.raceStatus = 'running';
      await tester.pump(const Duration(seconds: 38));
      await tester.pump();
      expect(find.text('End race'), findsOneWidget);
    });

    _tallTest('a failed check leaves the race as it was', (tester) async {
      final social = await pumpAt(tester, const Duration(minutes: 30));
      social.raceReadFails = true;
      await tester.pump(const Duration(seconds: 38));
      await tester.pump();
      expect(find.text('Not armed'), findsOneWidget);
      expect(find.byKey(const Key('race-session-error')), findsNothing);
    });

    _tallTest('a race days away, and a class, are not asked for',
        (tester) async {
      for (final (until, category) in [
        (const Duration(days: 3), 'run'),
        (const Duration(minutes: 30), 'class'),
      ]) {
        final social = await pumpAt(tester, until, category: category);
        final before = social.raceReads;
        await tester.pump(const Duration(minutes: 10));
        expect(social.raceReads, before);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('EventDetailScreen — covered by another screen', () {
    _tallTest('reads wait, and one is asked on the way back', (tester) async {
      RaceResultsPoll.clock = tester.binding.clock.now;
      addTearDown(() => RaceResultsPoll.clock = DateTime.now);
      final social = _EventSocial(club: _club('member'), raceStatus: 'running')
        ..startsAt = DateTime.now();
      await tester.pumpWidget(_eventApp(social));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(navigator.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('over')))));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final before = social.raceReads;
      await tester.pump(const Duration(minutes: 20));
      expect(social.raceReads, before);
      navigator.pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(social.raceReads, before + 1);
      expect(social.looks, 1);
    });
  });

  group('EventDetailScreen — a change behind realtime', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final start = DateTime.utc(2026, 6, 20, 8);
    const ana = AttendeeView(userId: 'u-1', status: 'going', displayName: 'Ana');
    const ben = AttendeeView(userId: 'u-2', status: 'going', displayName: 'Ben');
    Finder named(String name) => find.text(name, skipOffstage: false);

    Future<_EventSocial> pumpOpen(WidgetTester tester,
        {String role = 'member', String? status}) async {
      final social = _EventSocial(
          club: _club(role), raceStatus: status, attendees: const [ana]);
      await tester.pumpWidget(_eventApp(social));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(social.pageReads, 1);
      expect(social.attendeeReads, 1);
      return social;
    }

    Future<void> change(
        WidgetTester tester, _EventSocial social, EventPageChange what) async {
      social.changed!(what);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 50));
    }

    NavigatorState cover(WidgetTester tester) {
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(navigator.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('over')))));
      return navigator;
    }

    _tallTest('many answers are one read of the attendees at a time, and not '
        'of the page', (tester) async {
      final social = await pumpOpen(tester);
      final races = social.raceReads;
      social.attendees = const [ana, ben];
      for (var i = 0; i < 20; i++) {
        social.changed!(EventPageChange.places);
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(named('Ben'), findsOneWidget);
      expect(social.attendeeReads, 2);
      await tester.pump(const Duration(seconds: 6));
      expect(social.attendeeReads, 3);
      await tester.pump(const Duration(minutes: 1));
      expect(social.attendeeReads, 3);
      expect(social.pageReads, 1);
      expect(social.raceReads, races);
    });

    _tallTest('a date called off shows with the next answer', (tester) async {
      final social = await pumpOpen(tester);
      social.cancelled = {start};
      await change(tester, social, EventPageChange.places);
      expect(find.text(l10n.eventEventCancelled), findsOneWidget);
      expect(social.pageReads, 1);
    });

    _tallTest('called-off dates that stall behind an answer leave the places '
        'drawn and say the dates were not checked', (tester) async {
      final social = _LaterDatesSocial(club: _club('member'), attendees: const [ana]);
      await tester.pumpWidget(_eventApp(social));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final unread = find.byKey(const Key('event-dates-unread'));
      expect(unread, findsNothing);

      social
        ..attendees = const [ana, ben]
        ..later = () => Completer<Set<DateTime>?>().future;
      social.changed!(EventPageChange.places);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(seconds: 16));
      await tester.pump();

      expect(named('Ben'), findsOneWidget);
      expect(unread, findsOneWidget);
      expect(find.text(l10n.eventLoadError), findsNothing);
      expect(social.pageReads, 1);
    });

    _tallTest('called-off dates that fail behind an answer keep the dates '
        'last read and say they were not checked', (tester) async {
      final social = _LaterDatesSocial(club: _club('member'), attendees: const [ana])
        ..cancelled = {start};
      await tester.pumpWidget(_eventApp(social));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text(l10n.eventEventCancelled), findsOneWidget);

      social
        ..attendees = const [ana, ben]
        ..later = () async => throw const SocketException('offline');
      await change(tester, social, EventPageChange.places);

      expect(named('Ben'), findsOneWidget);
      expect(find.byKey(const Key('event-dates-unread')), findsOneWidget);
      expect(find.text(l10n.eventEventCancelled), findsOneWidget);
      expect(find.text(l10n.eventLoadError), findsNothing);
    });

    _tallTest('a race change reads the race, and its results once it is on',
        (tester) async {
      final social = await pumpOpen(tester, role: 'owner');
      social.raceStatus = 'running';
      await change(tester, social, EventPageChange.race);
      expect(find.text(l10n.eventRaceEnd), findsOneWidget);
      social
        ..raceStatus = 'finished'
        ..results = [
          EventResultView(
            id: 'r-late',
            userId: 'u-late',
            displayName: 'Late Finisher',
            runId: null,
            durationS: 1500,
            distanceM: 5000,
            rank: 1,
            finisherStatus: 'finished',
            organiserApproved: true,
            ageGradePct: null,
            note: null,
            createdAt: DateTime.utc(2026, 6, 20, 9),
          ),
        ];
      await tester.pump(const Duration(seconds: 1));
      await change(tester, social, EventPageChange.race);
      expect(find.text(l10n.eventRaceFinished), findsWidgets);
      expect(named('Late Finisher'), findsOneWidget);
      expect(social.pageReads, 1);
      expect(social.attendeeReads, 1);
    });

    _tallTest("the viewer's own place reads the page", (tester) async {
      final social = await pumpOpen(tester);
      social.viewerRsvp = 'waitlisted';
      await change(tester, social, EventPageChange.ownPlace);
      expect(social.pageReads, 2);
      expect(find.text('Waitlisted'), findsOneWidget);
    });

    _tallTest('nothing is read under another screen, and each change once on '
        'the way back', (tester) async {
      final social = await pumpOpen(tester);
      final races = social.raceReads;
      final navigator = cover(tester);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      social.attendees = const [ana, ben];
      for (var i = 0; i < 5; i++) {
        social.changed!(EventPageChange.places);
        social.changed!(EventPageChange.race);
        await tester.pump(const Duration(seconds: 10));
      }
      expect(social.attendeeReads, 1);
      expect(social.raceReads, races);
      navigator.pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(minutes: 1));
      expect(named('Ben'), findsOneWidget);
      expect(social.attendeeReads, 2);
      expect(social.raceReads, races + 1);
      expect(social.pageReads, 1);
    });

    _tallTest('the page is read once after the app was in the background',
        (tester) async {
      final social = await pumpOpen(tester);
      // To the page alone: the client would open a real socket on the way back.
      (tester.state(find.byType(EventDetailScreen)) as WidgetsBindingObserver)
          .didChangeAppLifecycleState(AppLifecycleState.paused);
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      social.attendees = const [ana, ben];
      await tester.pump(const Duration(minutes: 1));
      expect(social.pageReads, 1);
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      Supabase.instance.client.auth.stopAutoRefresh();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 50));
      expect(social.pageReads, 2);
      expect(named('Ben'), findsOneWidget);
    });

    _tallTest('attendees that cannot be read stay, and it says so',
        (tester) async {
      final social = await pumpOpen(tester);
      social.attendeesFailAt.add(start);
      await change(tester, social, EventPageChange.places);
      expect(find.text(l10n.eventLoadError), findsOneWidget);
      expect(named('Ana'), findsOneWidget);
    });

    _tallTest('a read that fails under another screen is asked again on the way '
        'back', (tester) async {
      final social = await pumpOpen(tester);
      final hold = social.holdAttendees = Completer<void>();
      social.attendeesFailAt.add(start);
      await change(tester, social, EventPageChange.places);
      final navigator = cover(tester);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      hold.complete();
      await tester.pump(const Duration(seconds: 30));
      expect(social.attendeeReads, 2);
      social.attendeesFailAt.clear();
      social.attendees = const [ana, ben];
      navigator.pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text(l10n.eventLoadError), findsNothing);
      expect(named('Ben'), findsOneWidget);
    });

    _tallTest('a page load that began before does not undo it', (tester) async {
      final social = await pumpOpen(tester);
      final hold = social.raceHolds[start] = Completer<void>();
      await change(tester, social, EventPageChange.ownPlace);
      expect(social.attendeeReads, 2);
      social.attendees = const [ana, ben];
      await change(tester, social, EventPageChange.places);
      expect(named('Ben'), findsOneWidget);
      hold.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(named('Ben'), findsOneWidget);
    });

    _tallTest('nor does it bring back a date called off since', (tester) async {
      final social = await pumpOpen(tester);
      final hold = social.raceHolds[start] = Completer<void>();
      await change(tester, social, EventPageChange.ownPlace);
      expect(social.pageReads, 2);
      social.cancelled = {start};
      await change(tester, social, EventPageChange.places);
      expect(find.text(l10n.eventEventCancelled), findsOneWidget);
      hold.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text(l10n.eventEventCancelled), findsOneWidget);
      social.cancelled = {};
      await change(tester, social, EventPageChange.ownPlace);
      expect(find.text(l10n.eventEventCancelled), findsNothing);
    });

    EventPageChange own(String? status, {String? attendance}) =>
        EventPageChange.own((
          at: start,
          status: status,
          courseId: null,
          attendance: attendance,
          offerExpiresAt: null,
        ));

    /// Presses "Can't make it" with the page read after it held.
    Future<Completer<void>> decline(
        WidgetTester tester, _EventSocial social) async {
      social
        ..viewerRsvp = 'declined'
        ..attendees = const [
          ana,
          AttendeeView(userId: 'u-viewer', status: 'declined'),
        ];
      final hold = social.holdLoad = Completer<void>();
      await tester.tap(find.text(l10n.eventRsvpDeclined));
      await tester.pump();
      expect(social.writes, ['rsvp declined']);
      expect(social.pageReads, 2);
      return hold;
    }

    _tallTest("the viewer's own answer coming back does not read the page "
        'again, and what somebody did to it since does', (tester) async {
      final social = await pumpOpen(tester);
      final hold = await decline(tester, social);
      social.changed!(own('declined'));
      await tester.pump(const Duration(seconds: 1));
      hold.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(social.pageReads, 2);
      await change(tester, social, own('declined'));
      expect(social.pageReads, 2);
      await change(tester, social, own('declined', attendance: 'no_show'));
      expect(social.pageReads, 3);
      await change(tester, social, own(null));
      expect(social.pageReads, 4);
    });

    _tallTest('a change to it from another device during that read is read',
        (tester) async {
      final social = await pumpOpen(tester);
      final hold = await decline(tester, social);
      social.changed!(own('declined'));
      social.changed!(own('waitlisted'));
      await tester.pump(const Duration(seconds: 1));
      hold.complete();
      await tester.pump();
      social
        ..viewerRsvp = 'waitlisted'
        ..attendees = const [
          ana,
          AttendeeView(userId: 'u-viewer', status: 'waitlisted'),
        ];
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 50));
      expect(social.pageReads, 3);
      expect(find.text(l10n.eventRsvpWaitlisted), findsWidgets);
    });

    _tallTest('an own answer whose page read failed is read again',
        (tester) async {
      final social = await pumpOpen(tester);
      final hold = await decline(tester, social);
      social.changed!(own('declined'));
      social.offline = true;
      hold.complete();
      await tester.pump();
      social.offline = false;
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 50));
      expect(social.pageReads, 3);
    });

    _tallTest('taking an answer back is read once too', (tester) async {
      final social = await pumpOpen(tester);
      social
        ..viewerRsvp = 'going'
        ..attendees = const [
          ana,
          AttendeeView(userId: 'u-viewer', status: 'going'),
        ];
      await change(tester, social, EventPageChange.ownPlace);
      expect(social.pageReads, 2);
      social
        ..viewerRsvp = null
        ..attendees = const [ana];
      await tester.tap(find.text(l10n.eventRsvpGoing).first);
      await tester.pump();
      expect(social.writes, ['clear']);
      expect(social.pageReads, 3);
      await change(tester, social, own(null));
      expect(social.pageReads, 3);
    });

    _tallTest('nobody left is checked with the page, so a deleted event keeps '
        'its attendees and says so', (tester) async {
      final social = await pumpOpen(tester);
      social
        ..eventGone = true
        ..attendees = const [];
      await change(tester, social, EventPageChange.places);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const Key('event-gone')), findsOneWidget);
      expect(named('Ana'), findsOneWidget);
    });

    _tallTest('no race and an unread event is not a race taken away',
        (tester) async {
      final social = await pumpOpen(tester, role: 'owner', status: 'running');
      social
        ..lookFails = true
        ..raceStatus = null;
      await change(tester, social, EventPageChange.race);
      expect(find.text(l10n.eventRaceEnd), findsOneWidget);
      expect(find.text(l10n.eventLoadError), findsOneWidget);
    });
  });

  group('EventDetailScreen — an event deleted or made private while open', () {
    final gone = find.byKey(const Key('event-gone'));
    Future<_EventSocial> pumpOpen(WidgetTester tester,
        {String role = 'owner',
        String? status,
        DateTime? startsAt,
        String category = 'run'}) async {
      final social = _EventSocial(
        club: _club(role),
        category: category,
        viewerRsvp: 'going',
        raceStatus: status,
        attendees: [
          AttendeeView(
              userId: 'u-viewer',
              status: 'going',
              displayName: 'Me',
              attendance: null),
        ],
      )..startsAt = startsAt;
      await tester.pumpWidget(_eventApp(social));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      return social;
    }

    Future<void> comeBack(WidgetTester tester) async {
      void go(AppLifecycleState s) =>
          tester.binding.handleAppLifecycleStateChanged(s);
      go(AppLifecycleState.inactive);
      go(AppLifecycleState.hidden);
      go(AppLifecycleState.inactive);
      go(AppLifecycleState.resumed);
      Supabase.instance.client.auth.stopAutoRefresh();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    Finder button(String text) => find.ancestor(
        of: find.text(text, skipOffstage: false),
        matching: find.bySubtype<FilledButton>(skipOffstage: false));

    bool enabled(WidgetTester tester, Finder f) => tester
        .widget<ButtonStyleButton>(find.descendant(
            of: f,
            matching: find.bySubtype<ButtonStyleButton>(skipOffstage: false),
            matchRoot: true,
            skipOffstage: false))
        .enabled;

    _tallTest('it says so, keeps the page and turns its writes off',
        (tester) async {
      final social = await pumpOpen(tester);
      expect(enabled(tester, find.byKey(const Key('event-rsvp-going'))), isTrue);
      social.eventGone = true;
      social.onChange!();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 50));
      expect(gone, findsOneWidget);
      expect(find.text('Saturday Long Run'), findsWidgets);
      expect(find.text('Me'), findsOneWidget);
      expect(
          enabled(tester, find.byKey(const Key('event-rsvp-going'))), isFalse);
      expect(enabled(tester, find.byKey(const ValueKey('race-arm'))), isFalse);
      expect(enabled(tester, button('Submit my time')), isFalse);
      expect(find.byIcon(Icons.check_circle), findsOneWidget,
          reason: 'the answer given stays on screen');
      expect(social.writes, isEmpty);
      expect(social.clearCalls, 0);
    });

    for (final category in ['run', 'class']) {
      _tallTest('a $category nobody touches is asked for, and says it is gone',
          (tester) async {
        RaceResultsPoll.clock = tester.binding.clock.now;
        addTearDown(() => RaceResultsPoll.clock = DateTime.now);
        final social = await pumpOpen(tester,
            category: category,
            startsAt: DateTime.now().add(const Duration(days: 3)));
        expect(social.looks, 0);
        await tester.pump(const Duration(seconds: 151));
        await tester.pump();
        expect(social.looks, 1);
        expect(gone, findsNothing);

        social.eventGone = true;
        await tester.pump(const Duration(seconds: 151));
        await tester.pump();
        expect(gone, findsOneWidget);
        expect(find.text('Saturday Long Run'), findsWidgets);

        final asked = social.looks;
        await tester.pump(const Duration(minutes: 30));
        expect(social.looks, asked, reason: 'the answer is in');
      });
    }

    _tallTest('a check that fails says nothing and is made less often',
        (tester) async {
      RaceResultsPoll.clock = tester.binding.clock.now;
      addTearDown(() => RaceResultsPoll.clock = DateTime.now);
      final social = await pumpOpen(tester,
          startsAt: DateTime.now().add(const Duration(days: 3)));
      List<String?> failures() => [
            for (final t in tester.widgetList<Text>(
                find.textContaining("Couldn't", skipOffstage: false)))
              t.data,
          ];
      // The photos have no storage to be read from here.
      final before = failures();
      expect(before, ["Couldn't load the photos."]);
      social.lookFails = true;
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(minutes: 1));
      }
      expect(social.looks, inInclusiveRange(5, 8));
      expect(gone, findsNothing);
      expect(failures(), before);
      expect(find.text('Saturday Long Run'), findsWidgets);
    });

    _tallTest('nothing is asked behind another screen or in the background',
        (tester) async {
      RaceResultsPoll.clock = tester.binding.clock.now;
      addTearDown(() => RaceResultsPoll.clock = DateTime.now);
      final social = await pumpOpen(tester,
          startsAt: DateTime.now().add(const Duration(days: 3)));
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(navigator.push(
          MaterialPageRoute<void>(builder: (_) => const SizedBox())));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(minutes: 30));
      expect(social.looks, 0);
      navigator.pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(social.looks, 1, reason: 'coming back asks once, not twice');

      for (final state in const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      final asked = social.looks;
      await tester.pump(const Duration(minutes: 30));
      expect(social.looks, asked);
      for (final state in const [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      Supabase.instance.client.auth.stopAutoRefresh();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    });

    _tallTest('a read that failed never says it', (tester) async {
      final social = await pumpOpen(tester);
      social.offline = true;
      social.onChange!();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 50));
      await comeBack(tester);
      expect(social.looks, 1);
      expect(gone, findsNothing);
      expect(enabled(tester, find.byKey(const Key('event-rsvp-going'))), isTrue);
    });

    _tallTest('it is asked on the way back, and taken back when it can be read',
        (tester) async {
      final social = await pumpOpen(tester)
        ..eventGone = true;
      await comeBack(tester);
      expect(gone, findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      social.offline = true;
      await tester.tap(find.descendant(of: gone, matching: find.text('Retry')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(gone, findsOneWidget);
      social
        ..offline = false
        ..eventGone = false;
      await comeBack(tester);
      await tester.pump(const Duration(milliseconds: 50));
      expect(gone, findsNothing);
      expect(enabled(tester, find.byKey(const Key('event-rsvp-going'))), isTrue);
    });

    _tallTest('a refused answer asks, and is not said to be the event gone',
        (tester) async {
      final social = await pumpOpen(tester)
        ..rsvpRefusal = StateError('refused');
      await tester.tap(find.text('Maybe'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(social.looks, 1);
      expect(gone, findsNothing);
      await tester.pump(const Duration(seconds: 7));
      social.eventGone = true;
      await tester.tap(find.text('Maybe'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(gone, findsOneWidget);
    });

    _tallTest('another date is not drawn from an event that is gone',
        (tester) async {
      final social = _EventSocial(club: _club('member'))
        ..startsAt = DateTime.now().add(const Duration(days: 2))
        ..recurrenceFreq = 'weekly'
        ..attendees = const [
          AttendeeView(userId: 'u-1', status: 'going', displayName: 'Ana'),
        ];
      await tester.pumpWidget(_eventApp(social));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      social
        ..eventGone = true
        ..attendees = const [];
      await tester.tap(find.byType(ChoiceChip).at(1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(gone, findsOneWidget);
      expect(find.text('Ana', skipOffstage: false), findsOneWidget);
      expect(tester.widget<ChoiceChip>(find.byType(ChoiceChip).at(1)).selected,
          isFalse);
    });

    for (final fails in [false, true]) {
      _tallTest('another date with nobody in it waits to hear that the event is '
          'there (the check fails: $fails)', (tester) async {
        final l10n = lookupAppLocalizations(const Locale('en'));
        final look = Completer<void>();
        final social = _EventSocial(club: _club('member'))
          ..startsAt = DateTime.now().add(const Duration(days: 2))
          ..recurrenceFreq = 'weekly'
          ..attendees = const [
            AttendeeView(userId: 'u-1', status: 'going', displayName: 'Ana'),
          ];
        await tester.pumpWidget(_eventApp(social));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        social
          ..eventGone = true
          ..lookFails = fails
          ..holdLook = look
          ..attendees = const [];
        await tester.tap(find.byType(ChoiceChip).at(1));
        await tester.pump();
        await tester.pump(const Duration(seconds: 5));
        expect(find.text(l10n.eventNoRsvps, skipOffstage: false), findsNothing);
        look.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(gone, fails ? findsNothing : findsOneWidget);
        expect(find.text(l10n.eventDateLoadError),
            fails ? findsOneWidget : findsNothing);
        expect(find.text('Ana', skipOffstage: false), findsOneWidget);
        expect(
            tester.widget<ChoiceChip>(find.byType(ChoiceChip).at(1)).selected,
            isFalse);
      });
    }

    _tallTest('its results stay when the poll finds nothing', (tester) async {
      final social = await pumpOpen(tester, status: 'running');
      social
        ..eventGone = true
        ..raceStatus = null
        ..attendees = const [];
      await tester.pump(const Duration(seconds: 151));
      await tester.pump();
      expect(gone, findsOneWidget);
      expect(find.text('End race'), findsOneWidget);
      expect(enabled(tester, button('End race')), isFalse);
    });

    _tallTest('no race and an unread event is not a race taken away',
        (tester) async {
      final social = await pumpOpen(tester, status: 'running');
      social
        ..lookFails = true
        ..raceStatus = null;
      await tester.pump(const Duration(seconds: 151));
      await tester.pump();
      expect(gone, findsNothing);
      expect(find.text('End race'), findsOneWidget);
    });
  });

  group('EventDetailScreen — cancelled occurrence', () {
    Future<_EventSocial> pumpWith(
      WidgetTester tester,
      Set<DateTime> cancelled,
    ) async {
      final social = _EventSocial(club: _club('member'), cancelled: cancelled);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: EventDetailScreen(
            social: social,
            clubSlug: 'fake-slug',
            eventId: 'fake-event-id',
          ),
        ),
      );
      await tester.pumpAndSettle();
      return social;
    }

    _tallTest(
      'a cancelled occurrence says so and withholds the RSVP row',
      (tester) async {
        // event_exceptions was never read on mobile, so a cancelled occurrence
        // stayed selectable and RSVP-able with nothing saying it was called off.
        // The fixture is a one-off event, whose only occurrence is the event
        // itself, so the banner names the event.
        await pumpWith(tester, {DateTime.utc(2026, 6, 20, 8)});
        expect(find.text('This event was cancelled.'), findsOneWidget);
        expect(find.text("I'm in"), findsNothing);
      },
    );

    _tallTest('a live occurrence keeps the RSVP row', (tester) async {
      await pumpWith(tester, const {});
      expect(find.text('This event was cancelled.'), findsNothing);
      expect(find.text("I'm in"), findsOneWidget);
    });
  });

  group('EventDetailScreen — waitlisted RSVP', () {
    Future<void> pumpWith(WidgetTester tester, String? rsvp) async {
      final social = _EventSocial(club: _club('member'), viewerRsvp: rsvp);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: EventDetailScreen(
            social: social,
            clubSlug: 'fake-slug',
            eventId: 'fake-event-id',
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    _tallTest('a demoted RSVP reads as waitlisted, not as no answer', (
      tester,
    ) async {
      // enforce_event_capacity silently rewrites a full event's `going` to
      // `waitlisted`. That matches none of the three chips, so the row looked
      // exactly like it does for someone who never responded.
      await pumpWith(tester, 'waitlisted');
      expect(find.text('Waitlisted'), findsOneWidget);
    });

    _tallTest('an ordinary RSVP shows no waitlist line', (
      tester,
    ) async {
      await pumpWith(tester, 'going');
      expect(find.text('Waitlisted'), findsNothing);
    });

    _tallTest('no RSVP shows no waitlist line', (tester) async {
      await pumpWith(tester, null);
      expect(find.text('Waitlisted'), findsNothing);
    });
  });

  group('EventDetailScreen: a held waitlist place', () {
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    final card = find.byKey(const Key('waitlist-offer'));
    final claim = find.byKey(const Key('waitlist-claim'));

    /// Opens the page for a runner whose waitlist row is [offer], and answers
    /// the web link with [opens]; null makes the launcher throw.
    Future<List<String>> open(
      WidgetTester tester, {
      required DateTime? offer,
      bool? opens = true,
    }) async {
      final launched = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcher,
          (call) async {
        if (call.method != 'launch') return null;
        launched.add((call.arguments as Map)['url'] as String);
        if (opens == null) throw PlatformException(code: 'no-browser');
        return opens;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(launcher, null));
      final social = _EventSocial(
        club: _club('member'),
        attendees: [
          AttendeeView(
            userId: 'u-viewer',
            status: 'waitlisted',
            displayName: 'Viewer',
            offerExpiresAt: offer,
          ),
        ],
      );
      await tester.pumpWidget(_eventApp(social));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      return launched;
    }

    Future<void> press(WidgetTester tester) async {
      await tester.ensureVisible(claim);
      await tester.pump();
      await tester.tap(claim);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    _tallTest('the held place shows its card, and Claim opens the event on '
        'the web', (tester) async {
      final launched = await open(tester,
          offer: DateTime.now().add(const Duration(hours: 2)));

      expect(card, findsOneWidget);
      expect(
        find.descendant(
            of: card, matching: find.textContaining('A place is held for you')),
        findsOneWidget,
      );
      expect(find.descendant(of: card, matching: find.text('Claim on the web')),
          findsOneWidget);

      await press(tester);

      expect(launched, [eventWebUrl('club-1', 'e1')]);
      expect(find.textContaining('Could not open'), findsNothing);
    });

    _tallTest('two quick presses of Claim open the web once', (tester) async {
      await open(tester, offer: DateTime.now().add(const Duration(hours: 2)));
      var launches = 0;
      final browser = Completer<void>();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcher,
          (call) async {
        if (call.method != 'launch') return null;
        launches++;
        await browser.future;
        return true;
      });
      await tester.ensureVisible(claim);
      await tester.pump();
      await tester.tap(claim);
      await tester.pump();
      await tester.tap(claim);
      await tester.pump();
      expect(launches, 1);

      browser.complete();
      await tester.pump();
      await press(tester);
      expect(launches, 2, reason: 'a later press opens it again');
    });

    for (final (name, opens) in [
      ('the browser refuses the link', false),
      ('there is nothing to open the link', null),
    ]) {
      _tallTest('a Claim that does not open says so, with the address, when '
          '$name', (tester) async {
        final launched = await open(tester,
            offer: DateTime.now().add(const Duration(hours: 2)), opens: opens);

        await press(tester);

        expect(launched, hasLength(1));
        expect(
          find.text(
              'Could not open ${eventWebUrl('club-1', 'e1')}'),
          findsOneWidget,
        );
        expect(card, findsOneWidget, reason: 'the place is still held');
        await tester.pump(const Duration(seconds: 7));
      });
    }

    _tallTest('a place still waiting, or an offer that lapsed, shows no card',
        (tester) async {
      await open(tester, offer: null);
      expect(card, findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await open(tester,
          offer: DateTime.now().subtract(const Duration(minutes: 1)));
      expect(card, findsNothing);
    });
  });

  group('EventDetailScreen: called-off dates that could not be read', () {
    final row = find.byKey(const Key('event-dates-unread'));

    _tallTest('a second dates read that never answers still opens the page '
        'inside its limit, and says the dates were not checked',
        (tester) async {
      final social = _StalledDatesSocial();
      await tester.pumpWidget(_eventApp(social));
      await tester.pump();
      await tester.pump(const Duration(seconds: 16));
      await tester.pump();

      expect(find.text('Saturday Long Run'), findsWidgets);
      expect(row, findsOneWidget);
      expect(find.text("Couldn't check whether any date was called off."),
          findsOneWidget);
    });

    _tallTest('dates that were not read are said under the date, and Retry '
        'reads the page again', (tester) async {
      final social = _EventSocial()..cancelledReadFails = true;
      await tester.pumpWidget(_eventApp(social));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(row, findsOneWidget);

      social.cancelledReadFails = false;
      final reads = social.pageReads;
      await tester.tap(find.descendant(of: row, matching: find.text('Retry')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(social.pageReads, greaterThan(reads));
      expect(row, findsNothing);
    });

    _tallTest('read dates say nothing', (tester) async {
      await tester.pumpWidget(_eventApp(_EventSocial()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(row, findsNothing);
    });
  });

  group('EventDetailScreen: an answer that could not be read', () {
    Future<void> open(WidgetTester tester, SocialService social) async {
      await tester.pumpWidget(_eventApp(social));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    final row = find.byKey(const Key('event-answer-unread'));
    final going = find.byKey(const Key('event-rsvp-going'));
    bool off(WidgetTester tester, String label) =>
        tester
            .widget<ButtonStyleButton>(find.ancestor(
              of: find.text(label),
              matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
            ))
            .onPressed ==
        null;

    _tallTest('the page opens and says so, and no answer can be sent',
        (tester) async {
      final social = _UnreadAnswerSocial();
      await open(tester, social);

      expect(find.text('Saturday Long Run'), findsWidgets);
      expect(row, findsOneWidget);
      expect(find.text("Couldn't check who's going."), findsOneWidget);
      for (final label in ["I'm in", 'Maybe', "Can't make it"]) {
        expect(off(tester, label), isTrue, reason: label);
      }
      await tester.tap(going, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 50));
      expect(social.rsvpCalls, 0);
      expect(social.cleared, 0);
    });

    _tallTest('Retry reads only the answer, and the answer it brings is drawn',
        (tester) async {
      final social = _UnreadAnswerSocial()..answer = 'going';
      await open(tester, social);
      final pageReads = social.eventReads;

      await tester.tap(find.descendant(of: row, matching: find.text('Retry')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(social.rereads, 1);
      expect(social.eventReads, pageReads);
      expect(row, findsNothing);
      expect(
        find.descendant(of: going, matching: find.byIcon(Icons.check_circle)),
        findsOneWidget,
      );
      expect(off(tester, "I'm in"), isFalse);
    });

    _tallTest('a self-timed Join is never off for an unread answer without '
        'the Retry row on screen, on the next date and on a later one',
        (tester) async {
      final now = DateTime.now();
      final social = _UnreadSelfTimedSocial()
        ..startsAt = DateTime(now.year, now.month, now.day + 2, 12)
        ..recurrenceFreq = 'weekly';
      await open(tester, social);
      final join = find.byKey(const ValueKey('self-timed-join'));
      bool joinOff() => tester.widget<ButtonStyleButton>(join).onPressed == null;

      expect(join, findsOneWidget);
      expect(joinOff(), isTrue);
      expect(row, findsOneWidget);

      await tester.tap(find.byType(ChoiceChip).at(1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
          tester
              .widget<ChoiceChip>(find.byType(ChoiceChip).at(1))
              .selected,
          isTrue);
      expect(join, findsOneWidget);
      expect(joinOff() && row.evaluate().isEmpty, isFalse,
          reason: 'Join is off for an unread answer with no Retry shown');
      await tester.pump(const Duration(seconds: 11));
    });

    _tallTest('a Retry that fails again keeps the row and the buttons off',
        (tester) async {
      final social = _UnreadAnswerSocial()..rereadWorks = false;
      await open(tester, social);

      await tester.tap(find.descendant(of: row, matching: find.text('Retry')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(social.rereads, 1);
      expect(row, findsOneWidget);
      expect(off(tester, "I'm in"), isTrue);
    });
  });

  group('EventDetailScreen — RSVP failure', () {
    _tallTest(
      'a failed RSVP surfaces a banner instead of silently reverting',
      (tester) async {
        final social = _RsvpFailSocial();
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: EventDetailScreen(
              social: social,
              clubSlug: 'club-1',
              eventId: 'e1',
            ),
          ),
        );
        // Let _load resolve (two Future.wait batches).
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final going = find.widgetWithText(FilledButton, "I'm in");
        expect(going, findsOneWidget);
        await tester.tap(going);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(social.rsvpCalls, 1);
        expect(
          find.textContaining("Couldn't update your RSVP"),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 7)); // drain banner timer
      },
    );

    // Issue #1374 FS-9: every failure read "Please try again", including the
    // ones a retry can never fix.
    Future<void> rsvp(WidgetTester tester, _RsvpFailSocial social) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: EventDetailScreen(
            social: social,
            clubSlug: 'club-1',
            eventId: 'e1',
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.widgetWithText(FilledButton, "I'm in"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    _tallTest('offline names the cause and Retry writes again',
        (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = _RsvpFailSocial(const SocketException('Failed host lookup'));
      await rsvp(tester, social);
      expect(find.text(l10n.eventRsvpFailed(l10n.authErrorOffline)),
          findsOneWidget);
      await tester.tap(find.text(l10n.errorStateRetry));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(social.rsvpCalls, 2);
      await tester.pump(const Duration(seconds: 7));
    });

    _tallTest('signed out names the cause and offers no Retry',
        (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = _RsvpFailSocial(Exception('Not authenticated'));
      await rsvp(tester, social);
      expect(find.text(l10n.eventRsvpFailed(l10n.authErrorNotSignedIn)),
          findsOneWidget);
      expect(find.text(l10n.errorStateRetry), findsNothing);
      await tester.pump(const Duration(seconds: 7));
    });
  });

  group('EventDisciplineLabel — slice E class display', () {
    Future<void> pumpLabel(WidgetTester tester, String discipline) {
      return tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: EventDisciplineLabel(discipline: discipline)),
        ),
      );
    }

    _tallTest('shows the CLASS eyebrow and the free-text discipline', (
      tester,
    ) async {
      await pumpLabel(tester, 'Vinyasa Yoga');
      expect(find.text('CLASS'), findsOneWidget);
      expect(find.text('Vinyasa Yoga'), findsOneWidget);
    });

    _tallTest('renders no athletic affordances', (tester) async {
      await pumpLabel(tester, 'Pilates');
      // A class label is attendance-only: no distance / target-pace metric,
      // no results leaderboard, no Submit-my-time button.
      expect(find.text('Target pace'), findsNothing);
      expect(find.text('Submit my time'), findsNothing);
      expect(find.byType(EventResultsSection), findsNothing);
    });

    _tallTest(
      'a long discipline is bounded + ellipsised (no overflow)',
      (tester) async {
        const longDiscipline =
            'Restorative candlelit Vinyasa flow with breathwork and '
            'progressive myofascial release for deep recovery';
        await pumpLabel(tester, longDiscipline);
        final value = tester.widget<Text>(find.text(longDiscipline));
        expect(value.maxLines, 2);
        expect(value.overflow, TextOverflow.ellipsis);
      },
    );
  });

  group('slice E gating predicate', () {
    test('class / social hide the athletic surface; run / cycle show it', () {
      expect(isAthleticEventCategory('class'), isFalse);
      expect(isAthleticEventCategory('social'), isFalse);
      expect(isAthleticEventCategory('run'), isTrue);
      expect(isAthleticEventCategory('cycle'), isTrue);
    });
  });

  Future<void> pumpEvent(WidgetTester tester, _EventSocial social) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: EventDetailScreen(
          social: social,
          clubSlug: 'club-1',
          eventId: 'e1',
        ),
      ),
    );
    // Two Future.wait batches in _load.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  group('EventDetailScreen — RSVP success', () {
    _tallTest(
      'a successful RSVP calls rsvpEvent once + shows no banner',
      (tester) async {
        final social = _EventSocial(club: _club('member'));
        await pumpEvent(tester, social);

        final going = find.widgetWithText(FilledButton, "I'm in");
        expect(going, findsOneWidget);
        await tester.tap(going);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(social.rsvpCalls, 1);
        expect(social.lastRsvpStatus, 'going');
        expect(find.textContaining("Couldn't update your RSVP"), findsNothing);
      },
    );
  });

  group('EventDetailScreen — RSVP when the cancellations could not be read '
      '(decisions § 3173)', () {
    Future<void> press(
        WidgetTester tester, _EventSocial social, String label) async {
      await pumpEvent(tester, social);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text(label));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    _tallTest('a check that finds it on sends the answer', (tester) async {
      final social = _EventSocial()..cancelledReadFails = true;
      await press(tester, social, "I'm in");
      expect(social.pressChecks, 1);
      expect(social.rsvpCalls, 1);
    });

    _tallTest('a check that finds it called off sends nothing and says so',
        (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = _EventSocial(cancelled: {DateTime.utc(2026, 6, 20, 8)})
        ..cancelledReadFails = true
        ..calledOffAtPress = true;
      await pumpEvent(tester, social);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      social.cancelledReadFails = false;
      await tester.tap(find.text("I'm in"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      expect(social.rsvpCalls, 0);
      // The page's own note after the reload, and the banner over it.
      expect(find.text(l10n.eventEventCancelled), findsOneWidget);
      expect(find.text(l10n.eventOccurrenceCancelled), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    });

    _tallTest('called off is still said when the reload cannot read the '
        'cancellations either', (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = _EventSocial()
        ..cancelledReadFails = true
        ..calledOffAtPress = true;
      await press(tester, social, "I'm in");
      expect(social.rsvpCalls, 0);
      expect(find.text(l10n.eventEventCancelled), findsNothing);
      expect(find.text(l10n.eventOccurrenceCancelled), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    });

    _tallTest('the server refusing a run called off since says called off, '
        'with no Retry (decisions § 3176)', (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = _EventSocial()
        ..rsvpRefusal = const PostgrestException(
            message: 'event_occurrence_called_off', code: 'P0001');
      await press(tester, social, "I'm in");
      expect(social.pressChecks, 0);
      expect(social.rsvpCalls, 1);
      expect(find.text(l10n.eventOccurrenceCancelled), findsOneWidget);
      expect(find.textContaining("Couldn't update your RSVP"), findsNothing);
      expect(find.text(l10n.errorStateRetry), findsNothing);
      await tester.pump(const Duration(seconds: 7));
    });

    _tallTest('a date the organiser moved the event off says so, with no '
        'Retry, and the next answer goes to the new date (decisions § 3386)',
        (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = _EventSocial()
        ..rsvpRefusal = const PostgrestException(
            message: 'event_occurrence_not_found', code: 'P0001');
      await pumpEvent(tester, social);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final moved = DateTime.utc(2026, 6, 21, 9);
      social.startsAt = moved;
      await tester.tap(find.text("I'm in"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text(l10n.eventOccurrenceMoved), findsOneWidget);
      expect(find.textContaining("Couldn't update your RSVP"), findsNothing);
      expect(find.text(l10n.errorStateRetry), findsNothing);
      await tester.pump(const Duration(seconds: 7));

      social.rsvpRefusal = null;
      await tester.tap(find.text("I'm in"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(social.rsvpInstances, [DateTime.utc(2026, 6, 20, 8), moved]);
      expect(social.lastRsvpStatus, 'going');
    });

    _tallTest('a moved date whose reload finds no event keeps the page up',
        (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = _EventSocial()
        ..rsvpRefusal = const PostgrestException(
            message: 'event_occurrence_not_found', code: 'P0001');
      await pumpEvent(tester, social);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      social.eventGone = true;
      await tester.tap(find.text("I'm in"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      expect(find.text(l10n.eventOccurrenceMoved), findsOneWidget);
      expect(find.text("I'm in"), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    });

    void goingOnTwoCourses(_EventSocial social) {
      social
        ..viewerRsvp = 'going'
        ..attendees = const [
          AttendeeView(userId: 'u-viewer', status: 'going', courseId: 'c-5k'),
        ]
        ..courses = const [
          EventCourseView(
            id: 'c-5k',
            eventId: 'e1',
            routeId: 'r-5k',
            name: '5K loop',
            distanceM: 5000,
            sortOrder: 0,
          ),
          EventCourseView(
            id: 'c-10k',
            eventId: 'e1',
            routeId: 'r-10k',
            name: '10K out-and-back',
            distanceM: 10000,
            sortOrder: 1,
          ),
        ];
    }

    Future<void> changeCourse(WidgetTester tester, _EventSocial social) async {
      goingOnTwoCourses(social);
      social.cancelledReadFails = true;
      await pumpEvent(tester, social);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.byKey(const Key('change-course')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('course-option-c-10k')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    _tallTest('a course change on a called-off occurrence sends nothing and '
        'says so', (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = _EventSocial()..calledOffAtPress = true;
      await changeCourse(tester, social);
      expect(social.pressChecks, 1);
      expect(social.rsvpCalls, 0);
      expect(find.text(l10n.eventOccurrenceCancelled), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    });

    _tallTest('a known called-off occurrence offers no course change', (
      tester,
    ) async {
      final social = _EventSocial(cancelled: {DateTime.utc(2026, 6, 20, 8)});
      goingOnTwoCourses(social);
      await pumpEvent(tester, social);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const Key('event-courses')), findsOneWidget);
      expect(find.byKey(const Key('change-course')), findsNothing);
    });

    _tallTest('a known called-off occurrence offers no self-timed join', (
      tester,
    ) async {
      final social = _EventSocial(
        club: _club('member'),
        raceStatus: 'running',
        startMode: 'self_timed',
        cancelled: {DateTime.utc(2026, 6, 20, 8)},
      );
      await pumpEvent(tester, social);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.byKey(const ValueKey('self-timed-participant')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('self-timed-join')), findsNothing);
    });

    _tallTest('an occurrence called off while the course picker is open sends '
        'nothing and says so', (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = _EventSocial(club: _club('member'));
      goingOnTwoCourses(social);
      await pumpEvent(tester, social);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final hold = social.holdLoad = Completer<void>();
      social.onChange!();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('change-course')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      social.cancelled = {DateTime.utc(2026, 6, 20, 8)};
      hold.complete();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text(l10n.eventEventCancelled), findsOneWidget);

      await tester.tap(find.byKey(const Key('course-option-c-10k')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.pressChecks, 0);
      expect(social.rsvpCalls, 0);
      expect(find.text(l10n.eventOccurrenceCancelled), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    });

    _tallTest('a course change whose check fails sends nothing', (
      tester,
    ) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = _EventSocial()..calledOffAtPress = null;
      await changeCourse(tester, social);
      expect(social.rsvpCalls, 0);
      expect(find.text(l10n.eventCourseChangeFailed), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    });

    _tallTest('a course change on an occurrence found on is sent', (
      tester,
    ) async {
      final social = _EventSocial();
      await changeCourse(tester, social);
      expect(social.pressChecks, 1);
      expect(social.lastRsvpCourseId, 'c-10k');
    });

    _tallTest('a check that fails sends nothing and offers Retry',
        (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = _EventSocial()
        ..cancelledReadFails = true
        ..calledOffAtPress = null;
      await press(tester, social, "I'm in");
      expect(social.rsvpCalls, 0);
      expect(find.text(l10n.eventRsvpFailed(l10n.authErrorOffline)),
          findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('event-dates-unread')),
          matching: find.text(l10n.errorStateRetry),
        ),
        findsOneWidget,
      );
      expect(find.text(l10n.errorStateRetry), findsNWidgets(2));
      await tester.pump(const Duration(seconds: 7));
    });

    _tallTest('declining needs no check', (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = _EventSocial()
        ..cancelledReadFails = true
        ..calledOffAtPress = null;
      await press(tester, social, l10n.eventRsvpDeclined);
      expect(social.pressChecks, 0);
      expect(social.lastRsvpStatus, 'declined');
    });

    _tallTest('a page that read its cancellations sends without a check',
        (tester) async {
      final social = _EventSocial();
      await press(tester, social, "I'm in");
      expect(social.pressChecks, 0);
      expect(social.rsvpCalls, 1);
    });
  });

  group('EventDetailScreen — attendee rendering', () {
    _tallTest('attendee names render in the attendees section', (
      tester,
    ) async {
      final social = _EventSocial(
        club: _club('member'),
        attendees: const [
          AttendeeView(userId: 'a', status: 'going', displayName: 'Jamie'),
          AttendeeView(userId: 'b', status: 'maybe', displayName: 'Riley'),
        ],
      );
      await pumpEvent(tester, social);
      expect(find.text('Jamie'), findsOneWidget);
      expect(find.text('Riley'), findsOneWidget);
      expect(find.byType(IdentityAvatar), findsNWidgets(2));
    });

    _tallTest('an event with no RSVPs shows the no-RSVPs hint', (
      tester,
    ) async {
      final social = _EventSocial(club: _club('member'), attendees: const []);
      await pumpEvent(tester, social);
      // eventNoRsvps copy.
      expect(find.textContaining('No RSVPs'), findsOneWidget);
    });
  });

  group('EventDetailScreen — Race control permission gating', () {
    _tallTest(
      'a race director sees the Race control panel on an athletic event',
      (tester) async {
        final social = _EventSocial(club: _club('owner'), category: 'run');
        await pumpEvent(tester, social);
        // The race-control status line shows "Not armed" for a fresh race.
        expect(find.text('Not armed'), findsOneWidget);
      },
    );

    _tallTest('a plain member does NOT see the Race control panel', (
      tester,
    ) async {
      final social = _EventSocial(club: _club('member'), category: 'run');
      await pumpEvent(tester, social);
      expect(find.text('Not armed'), findsNothing);
    });

    _tallTest('a running race offers End and no Cancel, as on web', (
      tester,
    ) async {
      // The server refuses running -> cancelled, so a Cancel here could
      // only ever fail.
      final social = _EventSocial(club: _club('owner'), raceStatus: 'running');
      await pumpEvent(tester, social);
      expect(find.text('End race'), findsOneWidget);
      expect(find.text('Cancel race'), findsNothing);
      expect(find.text('Cancel'), findsNothing);
    });

    _tallTest('an armed race offers GO and Cancel', (
      tester,
    ) async {
      final social = _EventSocial(club: _club('owner'), raceStatus: 'armed');
      await pumpEvent(tester, social);
      expect(find.text('GO'), findsOneWidget);
      expect(find.text('Tap GO when the race begins. '
          "Participants' watches show the armed banner now."), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
    });

    _tallTest('a scheduled race offers Delay and Cancel, never GO (#1306)', (
      tester,
    ) async {
      final social = _EventSocial(
        club: _club('owner'),
        raceStatus: 'armed',
        startMode: 'scheduled',
      );
      await pumpEvent(tester, social);
      expect(find.byKey(const ValueKey('race-mode-control')), findsOneWidget);
      expect(find.byKey(const ValueKey('race-mode-guide')), findsOneWidget);
      expect(find.byKey(const ValueKey('race-mode-start')), findsOneWidget);
      expect(find.byKey(const ValueKey('race-delay')), findsOneWidget);
      expect(find.byKey(const ValueKey('race-cancel')), findsOneWidget);
      expect(find.text('GO'), findsNothing);

      await tester.ensureVisible(find.byKey(const ValueKey('race-delay')));
      await tester.tap(find.byKey(const ValueKey('race-delay')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('+15 min'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.delayCalls, 1);
    });

    _tallTest('an open self-timed window offers Extend and End, and a runner Join and attempt', (
      tester,
    ) async {
      final director = _EventSocial(
        club: _club('owner'),
        raceStatus: 'running',
        startMode: 'self_timed',
      );
      await pumpEvent(tester, director);
      expect(find.byKey(const ValueKey('race-extend')), findsOneWidget);
      expect(find.byKey(const ValueKey('race-end')), findsOneWidget);
      expect(find.byKey(const ValueKey('race-mode-live')), findsOneWidget);
    });

    _tallTest('a member not going sees Join and attempt on an open self-timed race', (
      tester,
    ) async {
      final runner = _EventSocial(
        club: _club('member'),
        raceStatus: 'running',
        startMode: 'self_timed',
      );
      await pumpEvent(tester, runner);
      expect(find.byKey(const ValueKey('self-timed-participant')), findsOneWidget);
      expect(find.byKey(const ValueKey('self-timed-join')), findsOneWidget);
      expect(find.byKey(const ValueKey('self-timed-guide')), findsOneWidget);
      expect(find.byKey(const ValueKey('race-mode-control')), findsNothing);
    });

    _tallTest('End states how many racers it will mark DNF', (
      tester,
    ) async {
      final social = _EventSocial(
        club: _club('owner'),
        raceStatus: 'running',
        dnfCount: 2,
      );
      await pumpEvent(tester, social);
      await tester.ensureVisible(find.text('End race'));
      await tester.tap(find.text('End race'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.dnfPreviewCalls, 1);
      expect(
        find.text(
          "End the race? 2 racers who started have no result and will be "
          "marked DNF. This can't be undone.",
        ),
        findsOneWidget,
      );
    });

    _tallTest('End with no count to state keeps the plain body', (
      tester,
    ) async {
      final social = _EventSocial(club: _club('owner'), raceStatus: 'running');
      await pumpEvent(tester, social);
      await tester.ensureVisible(find.text('End race'));
      await tester.tap(find.text('End race'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text(
          "End the race? This finalizes the event for every runner and can't "
          'be undone.',
        ),
        findsOneWidget,
      );
    });

    _tallTest('a class event hides Race control even for an organiser', (
      tester,
    ) async {
      // A class is attendance-only — no athletic affordances regardless of role.
      final social = _EventSocial(club: _club('owner'), category: 'class');
      await pumpEvent(tester, social);
      expect(find.text('Not armed'), findsNothing);
    });
  });

  group('logWorkoutSeed — session-derived Log-as-workout prefill', () {
    ExpandedSession sampleSession() => expandSessionSteps(
      SessionPlanInput(
        blocks: const [],
        items: const [
          SessionPlanItemInput(
            id: 'i1',
            blockId: null,
            position: 0,
            movementName: 'Downward Dog',
            kind: SessionItemKind.hold,
            durationS: 30,
          ),
          SessionPlanItemInput(
            id: 'i2',
            blockId: null,
            position: 1,
            movementName: 'Warrior II',
            kind: SessionItemKind.reps,
            reps: 10,
            perSide: true,
          ),
        ],
      ),
    );

    test('no expansion → title-only from the flat gym_template path', () {
      final seed = logWorkoutSeed(
        gymTemplate: null,
        eventTitle: 'Morning Class',
        discipline: null,
      );
      expect(seed.title, 'Morning Class');
      expect(seed.sets, isNull);
    });

    test('no expansion → title prefers the gym_template discipline', () {
      final seed = logWorkoutSeed(
        gymTemplate: parseGymTemplate(const {'discipline': 'HIIT'}),
        eventTitle: 'Morning Class',
        discipline: 'HIIT',
      );
      expect(seed.title, 'HIIT');
      expect(seed.sets, isNull);
    });

    test(
      'with an attached session plan → one seeded set per expanded step',
      () {
        final seed = logWorkoutSeed(
          gymTemplate: null,
          eventTitle: 'Morning Class',
          discipline: 'Vinyasa Yoga',
          expansion: sampleSession(),
          sessionPlanTitle: 'Flow',
        );
        // Title prefers the class discipline over the flat title.
        expect(seed.title, 'Vinyasa Yoga');
        // Hold + per-side reps (left + right) = 3 seeded sets.
        final sets = seed.sets;
        expect(sets, isNotNull);
        expect(sets!.length, 3);
        expect(sets[0].exerciseName, 'Downward Dog');
        expect(sets[0].durationS, 30); // timed hold carries through
        expect(sets[0].reps, isNull);
        // The per-side reps item expands to two rows carrying the reps target.
        expect(sets[1].exerciseName, 'Warrior II');
        expect(sets[1].reps, 10);
        expect(sets[2].exerciseName, 'Warrior II');
        expect(sets[2].reps, 10);
      },
    );

    test(
      'title falls back to the flat gym_template title when no discipline',
      () {
        final seed = logWorkoutSeed(
          gymTemplate: null,
          eventTitle: 'Morning Class',
          discipline: null,
          expansion: sampleSession(),
          sessionPlanTitle: null,
        );
        expect(seed.title, 'Morning Class');
        expect(seed.sets, isNotNull);
      },
    );

    test('with an attached gym routine → one seeded set per planned set', () {
      final seed = logWorkoutSeed(
        gymTemplate: null,
        eventTitle: 'Evening Class',
        discipline: null,
        routine: const PlannedRoutine(
          title: 'Lower Body',
          exercises: [
            PlannedExercise(
              exerciseName: 'Back Squat',
              position: 0,
              sets: [
                PlannedSet(
                  setIndex: 0,
                  targetRepsMin: 5,
                  targetWeightKg: 60,
                  targetRpe: 8,
                ),
                PlannedSet(setIndex: 1, targetRepsMin: 5, targetWeightKg: 60),
              ],
            ),
          ],
        ),
      );
      // No discipline: the routine title names the workout.
      expect(seed.title, 'Lower Body');
      final sets = seed.sets!;
      expect(sets.length, 2);
      expect(sets[0].exerciseName, 'Back Squat');
      expect(sets[0].reps, 5);
      expect(sets[0].weightKg, 60.0);
      expect(sets[0].rpe, 8.0);
      expect(sets[1].rpe, isNull);
    });
  });

  group('M6 attendance — host-gating predicate', () {
    test('an organiser of a class event may mark attendance', () {
      expect(canMarkEventAttendance(_club('owner'), 'class'), isTrue);
      expect(canMarkEventAttendance(_club('admin'), 'class'), isTrue);
      expect(canMarkEventAttendance(_club('event_organiser'), 'class'), isTrue);
    });

    test('a non-organiser viewer may NOT mark attendance', () {
      expect(canMarkEventAttendance(_club('member'), 'class'), isFalse);
      expect(canMarkEventAttendance(_club(null), 'class'), isFalse);
      expect(canMarkEventAttendance(null, 'class'), isFalse);
    });

    test('attendance marking is class-only — never on run/cycle/social', () {
      expect(canMarkEventAttendance(_club('owner'), 'run'), isFalse);
      expect(canMarkEventAttendance(_club('owner'), 'cycle'), isFalse);
      expect(canMarkEventAttendance(_club('owner'), 'social'), isFalse);
    });
  });

  group('Submit-time sheet — recent-runs load failure', () {
    _tallTest(
      'a fetchRecentRuns failure shows the error + retry, not a stuck spinner',
      (tester) async {
        final social = _RecentRunsFailSocial(club: _club('member'));
        await pumpEvent(tester, social);

        final submit = find.widgetWithText(FilledButton, 'Submit my time');
        expect(submit, findsOneWidget);
        await tester.tap(submit);
        await tester.pump(); // start the bottom-sheet route transition
        await tester.pump(const Duration(milliseconds: 300));

        expect(social.fetchRecentRunsCalls, 1);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text("Couldn't load your recent runs."), findsOneWidget);

        final retry = find.widgetWithText(TextButton, 'Retry');
        expect(retry, findsOneWidget);
        await tester.tap(retry);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(social.fetchRecentRunsCalls, 2);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text("Couldn't load your recent runs."), findsOneWidget);
      },
    );
  });

  group('EventDetailScreen — result submit failure retry (issue #666 U8)', () {
    _tallTest(
      'a failed submit shows a Retry banner that re-sends the picked '
      'result without re-opening the sheet',
      (tester) async {
        final social = _SubmitFailSocial(club: _club('member'));
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: EventDetailScreen(
              social: social,
              clubSlug: 'club-1',
              eventId: 'e1',
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final submit = find.widgetWithText(FilledButton, 'Submit my time');
        expect(submit, findsOneWidget);
        await tester.tap(submit);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Pick the DNF shortcut so the sheet pops with a concrete choice.
        await tester.tap(find.widgetWithText(TextButton, 'Record DNF'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(social.submitCalls, 1);
        expect(find.textContaining('Submit failed'), findsOneWidget);
        final retry = find.widgetWithText(TextButton, 'Retry');
        expect(retry, findsOneWidget);
        // The sheet must not have re-opened.
        expect(find.text('Submit your time'), findsNothing);

        await tester.tap(retry);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(social.submitCalls, 2);
        expect(find.text('Submit your time'), findsNothing);
      },
    );
  });

  group('EventDetailScreen — narrow-width overflow (issue #666 V7)', () {
    _tallTest(
      'at a narrow width "I\'m in" is one full-width button, with Maybe and '
      'no under it in a Wrap that can flow to a second line',
      (tester) async {
        // 400, not 320: below ~400 the EventPhotos add-photo row (a separate
        // widget file outside this fix's scope) still overflows under the
        // test Ahem font and would fail this test for an unrelated reason.
        tester.view.physicalSize = const Size(400, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final social = _EventSocial(club: _club('member'));
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: EventDetailScreen(
              social: social,
              clubSlug: 'fake-slug',
              eventId: 'fake-event-id',
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
            tester
                .getSize(find.widgetWithText(FilledButton, "I'm in"))
                .width,
            greaterThan(340));
        for (final label in ['Maybe', "Can't make it"]) {
          expect(
            find.ancestor(
              of: find.widgetWithText(TextButton, label),
              matching: find.byType(Wrap),
            ),
            findsWidgets,
            reason: label,
          );
        }
      },
    );
  });

  group('EventDetailScreen — the results rank lane', () {
    // The finishing position sat in a 28px box. "999" needs 36.1px in real
    // Roboto at titleMedium w700 once the OS text scale reaches 1.5x and 48.2
    // at 2x, and a rank has no break opportunity, so it painted over the
    // finisher's name beside it. A four-digit field clears the box at 1.0x.
    //
    // Pinned as a derivation, never as an absolute fit: flutter_test renders a
    // fixed-advance font 2-6x wider than Roboto, so a lane whose floor tracks
    // the scale here tracks it on a device too.
    Future<void> pumpResults(WidgetTester tester, {double scale = 1.0}) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: SectionScrollView(children: [
              EventResultsSection(
                results: [
                  EventResultView(
                    id: 'r-1',
                    userId: 'u-1',
                    displayName: 'Backmarker',
                    runId: null,
                    durationS: 18000,
                    distanceM: 42195,
                    rank: 999,
                    finisherStatus: 'finished',
                    organiserApproved: true,
                    ageGradePct: null,
                    note: null,
                    createdAt: DateTime.utc(2026, 3, 28),
                  ),
                ],
                myUserId: null,
                submitting: false,
                onSubmit: () {},
                onRemove: () {},
                eventTitle: 'Spring Marathon',
                clubName: null,
                certificateDate: DateTime.utc(2026, 3, 28),
              ),
            ]),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('the lane widens to the rank instead of overpainting',
        (tester) async {
      await pumpResults(tester);
      final lane = find.ancestor(
        of: find.text('999'),
        matching: find.byType(TextLane),
      );
      expect(lane, findsOneWidget);
      final rank = tester.renderObject<RenderParagraph>(find.text('999'));
      expect(
        tester.getSize(lane).width,
        greaterThanOrEqualTo(rank.getMaxIntrinsicWidth(double.infinity)),
      );
    });

    testWidgets('a name keeps its line beside every tag a row can carry',
        (tester) async {
      tester.view.physicalSize = const Size(360, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final scale in [1.0, 2.0]) {
        await tester.pumpWidget(MaterialApp(
          locale: const Locale('fr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: SectionScrollView(children: [
              EventResultsSection(
                results: [
                  EventResultView(
                    id: 'r-1',
                    userId: 'me',
                    displayName: 'Ada',
                    runId: null,
                    durationS: 18000,
                    chipTimeS: 17950,
                    gunTimeS: 18000,
                    distanceM: 42195,
                    rank: 1,
                    finishMethod: 'host',
                    finisherStatus: 'finished',
                    organiserApproved: false,
                    ageGradePct: null,
                    note: null,
                    createdAt: DateTime.utc(2026, 3, 28),
                  ),
                ],
                myUserId: 'me',
                submitting: false,
                onSubmit: () {},
                onRemove: () {},
                eventTitle: 'Spring Marathon',
                clubName: null,
                certificateDate: DateTime.utc(2026, 3, 28),
              ),
            ]),
          ),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '${scale}x');
        final name = tester.getRect(find.text('Ada'));
        for (final pill in find.byType(StatusPill).evaluate()) {
          final top =
              (pill.renderObject! as RenderBox).localToGlobal(Offset.zero).dy;
          expect(top, greaterThanOrEqualTo(name.bottom),
              reason: 'a tag shares the name\'s line at ${scale}x');
        }
      }
    });

    testWidgets('the lane floor grows with the OS text scale', (tester) async {
      await pumpResults(tester, scale: 2.0);
      final lane = find.byType(TextLane).first;
      expect(tester.getSize(lane).width,
          greaterThanOrEqualTo(tester.widget<TextLane>(lane).width * 2));
    });

    testWidgets('a finisher row states the distance in the runner\'s unit',
        (tester) async {
      SharedPreferences.setMockInitialValues({'use_miles': true});
      final prefs = Preferences();
      await prefs.init();
      registerActivePreferences(prefs);
      addTearDown(resetActivePreferencesForTest);

      await pumpResults(tester);
      expect(find.text('26.22 mi'), findsOneWidget);
      expect(find.text('42.20 km'), findsNothing);
    });
  });

  group('EventDetailScreen — the event metrics row', () {
    _tallTest('distance and target pace follow the unit pref', (
      tester,
    ) async {
      // The target-pace metric read through a second, km-hardcoded fmtPace
      // that lived in social_service.dart, so a mile-unit runner saw the
      // event's target as a per-kilometre pace beside a distance in miles.
      SharedPreferences.setMockInitialValues({'use_miles': true});
      final prefs = Preferences();
      await prefs.init();
      registerActivePreferences(prefs);
      addTearDown(resetActivePreferencesForTest);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: EventDetailScreen(
            social: _EventSocial(club: _club('member'), paceTargetSec: 300),
            clubSlug: 'fake-slug',
            eventId: 'fake-event-id',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('13.11 mi'), findsOneWidget);
      // 300 s/km -> 300 * 1.609344 = 482.8 s/mi -> rounds to 483 -> 8:03.
      expect(find.text('8:03 /mi'), findsOneWidget);
      expect(find.text('5:00 /km'), findsNothing);
    });
  });

  group('EventDetailScreen — the park course a group run runs (#1627)', () {
    EventParkCourse course(String status) => parseEventParkCourse({
          'id': 'pc1',
          'slug': 'lake-loop-5k',
          'status': status,
          'season_reopens_on': null,
          'global_segments': {'name': 'Lake Loop 5 km', 'distance_m': 5000},
          'parks': {
            'name': 'Pocahontas State Park',
            'slug': 'pocahontas',
            'region_code': 'US-VA',
          },
        })!;

    final run = find.byKey(const Key('event-park-course-run'));

    Future<_EventSocial> pumpWith(
      WidgetTester tester,
      EventParkCourse? c, {
      String? viewerRsvp,
      Duration? startsIn,
      bool live = true,
      bool cancellationsKnown = true,
      bool goingStarted = false,
      bool goingStartedFails = false,
    }) async {
      final social = _EventSocial(
        club: _club('member'),
        parkCourse: c,
        viewerRsvp: viewerRsvp,
      )
        ..startsAt =
            startsIn == null ? null : DateTime.now().toUtc().add(startsIn)
        ..live = live
        ..cancellationsKnown = cancellationsKnown
        ..goingStarted = goingStarted
        ..goingStartedFails = goingStartedFails;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: EventDetailScreen(
            social: social,
            clubSlug: 'fake-slug',
            eventId: 'fake-event-id',
          ),
        ),
      );
      await tester.pumpAndSettle();
      return social;
    }

    _tallTest('a failed read of the course times offers Retry, never the '
        'empty line, and Retry lists each runner with their photo',
        (tester) async {
      final social = _EventSocial(
          club: _club('member'), parkCourse: course('open'))
        ..courseTimesFail = true
        ..courseTimes = [
          EventCourseTime(
            effortId: 'e1',
            runId: 'run-e1',
            userId: 'u1',
            startedAt: DateTime.utc(2027, 3, 6, 8),
            seconds: 1320,
          ),
        ];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: EventDetailScreen(
            social: social,
            clubSlug: 'fake-slug',
            eventId: 'fake-event-id',
            api: _CourseTimeProfilesApi(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final failed = find.byKey(const Key('event-course-times-failed'));
      expect(failed, findsOneWidget);
      expect(find.byKey(const Key('event-course-times-empty')), findsNothing);

      social.courseTimesFail = false;
      await tester.ensureVisible(failed);
      await tester.tap(
          find.descendant(of: failed, matching: find.text('Retry')));
      await tester.pumpAndSettle();
      expect(failed, findsNothing);
      expect(find.text('Ana Runner'), findsOneWidget);
      expect(
        tester
            .widget<IdentityAvatar>(find.descendant(
              of: find.byKey(const ValueKey('event-course-time-e1')),
              matching: find.byType(IdentityAvatar),
            ))
            .imageUrl,
        'https://cdn.example/ana.jpg',
      );
    });

    _tallTest('names the course and its park', (tester) async {
      await pumpWith(tester, course('open'));
      // No going runner has a course time from the occurrence yet.
      expect(find.byKey(const Key('event-course-times-empty')), findsOneWidget);
      expect(find.text('Runs Lake Loop 5 km'), findsOneWidget);
      expect(find.text('Pocahontas State Park'), findsOneWidget);
      expect(find.byKey(const Key('event-park-course-closure')), findsNothing);
      // The event gives its own distance, so the course's is not repeated.
      expect(find.byKey(const Key('event-park-course-distance')), findsNothing);
    });

    _tallTest('says when the course is closed', (tester) async {
      await pumpWith(tester, course('closed'));
      expect(
          find.text(
              'This course is closed right now. Check the course page before you go.'),
          findsOneWidget);
    });

    _tallTest("once going, Run this course is the one filled button; on a "
        "started occurrence it is filled and I'm in, for the next one, is "
        'outlined (issue #1631 rule 6)', (tester) async {
      await pumpWith(tester, course('open'),
          viewerRsvp: 'going', startsIn: const Duration(days: 2));
      expect(filledPrimaries(tester).map((b) => b.key),
          [const Key('event-park-course-run')]);
      await pumpWith(tester, course('open'),
          startsIn: const Duration(minutes: -10), goingStarted: true);
      expect(find.byKey(const Key('event-rsvp-going')), findsOneWidget);
      expect(filledPrimaries(tester).map((b) => b.key),
          [const Key('event-park-course-run')]);
    });

    _tallTest('offers Run this course to a runner who is going', (
      tester,
    ) async {
      await pumpWith(tester, course('open'),
          viewerRsvp: 'going', startsIn: const Duration(days: 2));
      expect(run, findsOneWidget);
    });

    _tallTest('does not offer the run when the cancellations could not be '
        'read', (tester) async {
      await pumpWith(tester, course('open'),
          viewerRsvp: 'going',
          startsIn: const Duration(days: 2),
          cancellationsKnown: false);
      expect(find.text('Runs Lake Loop 5 km'), findsOneWidget);
      expect(run, findsNothing);
    });

    _tallTest('does not offer the run to a runner who is not going', (
      tester,
    ) async {
      await pumpWith(tester, course('open'),
          startsIn: const Duration(days: 2));
      expect(run, findsNothing);
      await pumpWith(tester, course('open'),
          viewerRsvp: 'maybe', startsIn: const Duration(days: 2));
      expect(run, findsNothing);
    });

    _tallTest('does not offer the run on a closed course, going or not', (
      tester,
    ) async {
      await pumpWith(tester, course('closed'),
          viewerRsvp: 'going', startsIn: const Duration(days: 2));
      expect(run, findsNothing);
    });

    // A finished one-off keeps its start as the fallback "next" occurrence,
    // with the runner's old answer on it.
    _tallTest('does not offer the run on a one-off that finished long ago', (
      tester,
    ) async {
      final social = await pumpWith(tester, course('open'),
          viewerRsvp: 'going', live: false, goingStarted: true);
      expect(run, findsNothing);
      expect(social.goingStartedAsked, isEmpty);
    });

    _tallTest('still offers the run ten minutes after the start', (
      tester,
    ) async {
      final social = await pumpWith(tester, course('open'),
          viewerRsvp: 'going',
          startsIn: const Duration(minutes: -10),
          live: false,
          goingStarted: true);
      expect(run, findsOneWidget);
      expect(social.goingStartedAsked, [social.startsAt]);
    });

    _tallTest('ten minutes after the start, a runner who was not going to '
        'that occurrence is not offered it', (tester) async {
      await pumpWith(tester, course('open'),
          startsIn: const Duration(minutes: -10), live: false);
      expect(run, findsNothing);
    });

    _tallTest('ten minutes after the start, a going read that fails (its '
        'cancellations could not be read) leaves the run off', (tester) async {
      final social = await pumpWith(tester, course('open'),
          viewerRsvp: 'going',
          startsIn: const Duration(minutes: -10),
          live: false,
          goingStarted: true,
          goingStartedFails: true);
      expect(social.goingStartedAsked, hasLength(1));
      expect(run, findsNothing);
      expect(find.text('Runs Lake Loop 5 km'), findsOneWidget);

      // It says so, and Retry brings the run back (decisions § 3456).
      final failed = find.byKey(const Key('going-started-error'));
      expect(failed, findsOneWidget);
      social.goingStartedFails = false;
      await tester.ensureVisible(failed);
      await tester
          .tap(find.descendant(of: failed, matching: find.text('Retry')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(failed, findsNothing);
      expect(run, findsOneWidget);
    });

    _tallTest('does not offer the run once the window after the start has '
        'closed', (tester) async {
      await pumpWith(tester, course('open'),
          viewerRsvp: 'going',
          startsIn: const Duration(hours: -2, minutes: -1),
          live: false,
          goingStarted: true);
      expect(run, findsNothing);
    });

    _tallTest('shows nothing for an event naming no course', (tester) async {
      await pumpWith(tester, null);
      expect(find.byKey(const Key('event-park-course')), findsNothing);
    });
  });

  group('EventDetailScreen — race courses (decisions § 1843)', () {
    const fiveK = EventCourseView(
      id: 'c-5k',
      eventId: 'e1',
      routeId: 'r-5k',
      name: '5K loop',
      distanceM: 5000,
      sortOrder: 0,
    );
    const tenK = EventCourseView(
      id: 'c-10k',
      eventId: 'e1',
      routeId: 'r-10k',
      name: '10K out-and-back',
      distanceM: 10000,
      sortOrder: 1,
    );

    Future<void> pumpCourses(WidgetTester tester, _EventSocial social) async {
      await pumpEvent(tester, social);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    const lineStart = CourseGate(
      lat: 51.5,
      lng: -0.1,
      bearingDeg: 0,
      halfWidthM: 15,
      source: GateSource.derived,
    );
    const lineFinish = CourseGate(
      lat: 51.501,
      lng: -0.1,
      bearingDeg: 0,
      halfWidthM: 15,
      source: GateSource.derived,
    );
    const lined = EventCourseView(
      id: 'c-lined',
      eventId: 'e1',
      routeId: 'r-lined',
      name: 'Lined 5K',
      distanceM: 5000,
      sortOrder: 0,
      finishLat: 51.501,
      finishLng: -0.1,
      startGate: lineStart,
      finishGate: lineFinish,
    );

    _tallTest('a course with lines shows its course map (#1305)', (
      tester,
    ) async {
      final social = _EventSocial(
        club: _club('member'),
        courses: const [lined, tenK],
      );
      await pumpCourses(tester, social);
      expect(find.byKey(const Key('course-lines-map-c-lined')), findsOneWidget);
      expect(find.byKey(const Key('course-lines-map-c-10k')), findsNothing);
      expect(find.byKey(const ValueKey('course-gate-start')), findsOneWidget);
      expect(find.byKey(const ValueKey('course-gate-finish')), findsOneWidget);
    });

    _tallTest('the course map reads the frozen copy once armed', (
      tester,
    ) async {
      final social = _EventSocial(
        club: _club('member'),
        courses: const [lined],
        raceStatus: 'armed',
        frozen: const {
          'c-lined': FrozenRaceCourse(courseId: 'c-lined', finishGate: lineFinish),
        },
      );
      await pumpCourses(tester, social);
      await tester.pump(const Duration(milliseconds: 50));
      // The frozen copy has no start line, so the live row's is not drawn.
      expect(find.byKey(const ValueKey('course-gate-start')), findsNothing);
      expect(find.byKey(const ValueKey('course-gate-finish')), findsOneWidget);
    });

    _tallTest('Arm warns about a hand-finish course; Cancel arms nothing', (
      tester,
    ) async {
      final social = _EventSocial(club: _club('owner'), courses: const [fiveK]);
      await pumpCourses(tester, social);
      await tester.ensureVisible(find.text('Arm race'));
      await tester.tap(find.text('Arm race'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('race-preflight-dialog')), findsOneWidget);
      expect(find.textContaining('5K loop: no finish line'), findsOneWidget);
      await tester.tap(find.byKey(const Key('race-preflight-cancel')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.armCalls, 0);
    });

    _tallTest('Arm anyway arms through a warning', (tester) async {
      final social = _EventSocial(club: _club('owner'), courses: const [fiveK]);
      await pumpCourses(tester, social);
      await tester.ensureVisible(find.text('Arm race'));
      await tester.tap(find.text('Arm race'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('race-preflight-arm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.armCalls, 1);
    });

    _tallTest('a course with a finish point arms with no dialog', (
      tester,
    ) async {
      final social = _EventSocial(club: _club('owner'), courses: const [lined]);
      await pumpCourses(tester, social);
      // The course map lands after the first layout; settle it before
      // scrolling the Arm button into view.
      await tester.pump(const Duration(milliseconds: 50));
      await tester.ensureVisible(find.text('Arm race'));
      await tester.pump();
      await tester.tap(find.text('Arm race'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('race-preflight-dialog')), findsNothing);
      expect(social.armCalls, 1);
    });

    _tallTest('Arm is refused while no read of the courses has landed', (
      tester,
    ) async {
      final social = _EventSocial(club: _club('owner'), courses: const [fiveK])
        ..coursesReadFails = true;
      await pumpCourses(tester, social);
      await tester.ensureVisible(find.text('Arm race'));
      await tester.tap(find.text('Arm race'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.armCalls, 0);
      expect(find.textContaining('Race control failed'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      await tester.pump(const Duration(milliseconds: 300));
    });

    _tallTest('the courses are listed under the RSVP row', (
      tester,
    ) async {
      final social = _EventSocial(
        club: _club('member'),
        courses: const [fiveK, tenK],
      );
      await pumpCourses(tester, social);
      expect(find.byKey(const Key('event-courses')), findsOneWidget);
      expect(find.text('5K loop'), findsOneWidget);
      expect(find.text('10K out-and-back'), findsOneWidget);
    });

    _tallTest('a single-course race RSVPs onto it with no picker', (
      tester,
    ) async {
      final social = _EventSocial(
        club: _club('member'),
        courses: const [fiveK],
      );
      await pumpCourses(tester, social);

      await tester.tap(find.widgetWithText(FilledButton, "I'm in"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(OptionDialog), findsNothing);
      expect(social.rsvpCalls, 1);
      expect(social.lastRsvpCourseId, 'c-5k');
    });

    _tallTest('a multi-course race asks which course on Going', (
      tester,
    ) async {
      final social = _EventSocial(
        club: _club('member'),
        courses: const [fiveK, tenK],
      );
      await pumpCourses(tester, social);

      await tester.tap(find.widgetWithText(FilledButton, "I'm in"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Pick your course'), findsOneWidget);
      expect(social.rsvpCalls, 0, reason: 'nothing is written before a pick');

      await tester.tap(find.byKey(const Key('course-option-c-10k')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(social.rsvpCalls, 1);
      expect(social.lastRsvpStatus, 'going');
      expect(social.lastRsvpCourseId, 'c-10k');
    });

    _tallTest('a race changed to a class asks for no course on Going', (
      tester,
    ) async {
      final social = _EventSocial(
        club: _club('member'),
        courses: const [fiveK, tenK],
      );
      await pumpCourses(tester, social);

      social.category = 'class';
      social.onChange!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.widgetWithText(FilledButton, "I'm in"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(OptionDialog), findsNothing);
      expect(social.rsvpCalls, 1);
      expect(social.lastRsvpCourseId, isNull);
    });

    _tallTest('dismissing the course picker writes no RSVP', (
      tester,
    ) async {
      final social = _EventSocial(
        club: _club('member'),
        courses: const [fiveK, tenK],
      );
      await pumpCourses(tester, social);

      await tester.tap(find.widgetWithText(FilledButton, "I'm in"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(OptionDialog), findsNothing);
      expect(social.rsvpCalls, 0);
    });

    _tallTest('Maybe on a multi-course race needs no course', (
      tester,
    ) async {
      final social = _EventSocial(
        club: _club('member'),
        courses: const [fiveK, tenK],
      );
      await pumpCourses(tester, social);

      await tester.tap(find.widgetWithText(TextButton, 'Maybe'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(OptionDialog), findsNothing);
      expect(social.lastRsvpCourseId, isNull);
    });

    _tallTest('a going racer sees their course and can change it', (
      tester,
    ) async {
      final social = _EventSocial(
        club: _club('member'),
        courses: const [fiveK, tenK],
        viewerRsvp: 'going',
        attendees: const [
          AttendeeView(userId: 'u-viewer', status: 'going', courseId: 'c-5k'),
        ],
      );
      await pumpCourses(tester, social);

      expect(find.text('Your course'), findsOneWidget);
      await tester.tap(find.byKey(const Key('change-course')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('course-option-c-10k')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(social.lastRsvpStatus, 'going');
      expect(social.lastRsvpCourseId, 'c-10k');
    });

    Future<void> pumpThemed(WidgetTester tester, _EventSocial social) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: EventDetailScreen(
            social: social,
            clubSlug: 'club-1',
            eventId: 'e1',
          ),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    final rulesL10n = lookupAppLocalizations(const Locale('en'));
    bool labelled(Widget w) =>
        w is FilledButton ||
        w is OutlinedButton ||
        w is TextButton ||
        w is ElevatedButton;

    /// Issue #1631 rules 4 to 6 on the rendered page: which button is filled,
    /// and that nothing of the page is over the glance, in the bar as a
    /// labelled button, or floating.
    void expectEventRules(WidgetTester tester, {required Key? filled}) {
      expect(filledPrimaries(tester).map((b) => b.key), [?filled]);
      final map = find.byType(CourseLinesMap);
      expect(map, findsOneWidget);
      expect(pageControlsOver(tester, map), isEmpty);
      // The glance's own Look around chip is the baseline's opener, owed
      // under rule 3 in map_baseline_guard_test.dart.
      expect(
        controlsOnMapBesidesTheStack(tester, map),
        [isA<RawChip>()],
      );
      expect(
        find.descendant(
            of: find.byType(AppBar), matching: find.byWidgetPredicate(labelled)),
        findsNothing,
      );
      expect(find.byType(FloatingActionButton), findsNothing);
    }

    _tallTest("I'm in is the one filled button until it is answered, and "
        'nothing of the page is over the course glance (rules 4 to 6)', (
      tester,
    ) async {
      await pumpThemed(
        tester,
        _EventSocial(club: _club('member'), courses: const [lined]),
      );
      expectEventRules(tester, filled: const Key('event-rsvp-going'));
      // The page's actions are the bar's: help, and Report in its menu.
      expect(find.byTooltip(rulesL10n.commonMore), findsOneWidget);
    });

    _tallTest('once answered nothing is filled (rule 6)', (tester) async {
      await pumpThemed(
        tester,
        _EventSocial(
          club: _club('member'),
          courses: const [lined],
          viewerRsvp: 'going',
        ),
      );
      expectEventRules(tester, filled: null);
    });

    const rsvpKey = Key('event-rsvp-going');
    const armKey = Key('race-arm');
    const goKey = Key('race-go');
    const soon = Duration(minutes: 30);
    const later = Duration(days: 2);

    // The organiser's next race control is the page's one filled button
    // while it is the thing to do; End race never is.
    final organiserStates = <({
      String name,
      String? status,
      Duration startsIn,
      String? rsvp,
      Key? filled,
    })>[
      (name: 'idle, days ahead', status: null, startsIn: later, rsvp: null, filled: rsvpKey),
      (name: 'idle, days ahead, answered', status: null, startsIn: later, rsvp: 'going', filled: null),
      (name: 'idle, about to start', status: null, startsIn: soon, rsvp: null, filled: armKey),
      (name: 'idle, about to start, answered', status: null, startsIn: soon, rsvp: 'going', filled: armKey),
      (name: 'cancelled, about to start', status: 'cancelled', startsIn: soon, rsvp: null, filled: armKey),
      (name: 'armed', status: 'armed', startsIn: soon, rsvp: null, filled: goKey),
      (name: 'armed, answered', status: 'armed', startsIn: soon, rsvp: 'going', filled: goKey),
      (name: 'armed, days ahead', status: 'armed', startsIn: later, rsvp: null, filled: goKey),
      (name: 'running', status: 'running', startsIn: soon, rsvp: null, filled: rsvpKey),
      (name: 'running, answered', status: 'running', startsIn: soon, rsvp: 'going', filled: null),
      (name: 'finished', status: 'finished', startsIn: soon, rsvp: null, filled: rsvpKey),
    ];
    for (final state in organiserStates) {
      _tallTest("an organiser's race control (${state.name}) leaves one "
          'filled button, the next thing to do (rule 6)', (tester) async {
        await pumpThemed(
          tester,
          _EventSocial(
            club: _club('owner'),
            courses: const [lined],
            raceStatus: state.status,
            viewerRsvp: state.rsvp,
          )..startsAt = DateTime.now().toUtc().add(state.startsIn),
        );
        expectEventRules(tester, filled: state.filled);
        final control = switch (state.status) {
          null || 'cancelled' => rulesL10n.eventRaceArm,
          'armed' => rulesL10n.eventRaceFireGo,
          'running' => rulesL10n.eventRaceEnd,
          _ => null,
        };
        if (control != null) {
          expect(find.widgetWithText(FilledButton, control), findsOneWidget,
              reason: 'filled or tonal, so always a button with a surface');
        }
        final rsvp = find.byKey(rsvpKey);
        expect(rsvp, findsOneWidget);
        if (state.filled != rsvpKey) {
          expect(tester.widget(rsvp), isA<OutlinedButton>(),
              reason: "I'm in stays on the page, outlined");
        }
      });
    }

    _tallTest('an armed race outlines Run this course too, so Fire GO is the '
        'one filled button (rule 6)', (tester) async {
      await pumpThemed(
        tester,
        _EventSocial(
          club: _club('owner'),
          courses: const [lined],
          raceStatus: 'armed',
          viewerRsvp: 'going',
          parkCourse: parseEventParkCourse({
            'id': 'pc1',
            'slug': 'lake-loop-5k',
            'status': 'open',
            'season_reopens_on': null,
            'global_segments': {'name': 'Lake Loop 5 km', 'distance_m': 5000},
            'parks': {
              'name': 'Pocahontas State Park',
              'slug': 'pocahontas',
              'region_code': 'US-VA',
            },
          }),
        )..startsAt = DateTime.now().toUtc().add(soon),
      );
      expect(filledPrimaries(tester).map((b) => b.key), [goKey]);
      expect(
        tester.widget(find.byKey(const Key('event-park-course-run'))),
        isA<OutlinedButton>(),
      );
    });

    for (final status in const [null, 'armed', 'running']) {
      _tallTest('a runner who is not the organiser keeps I\'m in filled with '
          'the race ${status ?? 'idle'} and about to start (rule 6)', (
        tester,
      ) async {
        await pumpThemed(
          tester,
          _EventSocial(
            club: _club('member'),
            courses: const [lined],
            raceStatus: status,
          )..startsAt = DateTime.now().toUtc().add(soon),
        );
        expectEventRules(tester, filled: rsvpKey);
        expect(find.byKey(armKey), findsNothing);
        expect(find.byKey(goKey), findsNothing);
      });
    }

    _tallTest("an open self-timed race's Join is tonal beside I'm in "
        '(rule 6)', (tester) async {
      await pumpThemed(
        tester,
        _EventSocial(
          club: _club('member'),
          courses: const [lined],
          raceStatus: 'running',
          startMode: 'self_timed',
        ),
      );
      expect(find.byKey(const ValueKey('self-timed-join')), findsOneWidget);
      expectEventRules(tester, filled: const Key('event-rsvp-going'));
    });
  });

  group('EventDetailScreen — class gym routine card (decisions § 1869)', () {
    Future<void> pumpClass(
      WidgetTester tester,
      _ClassRoutineSocial social, {
      _RoutineApi? api,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: EventDetailScreen(
            social: social,
            clubSlug: 'club-1',
            eventId: 'e1',
            api: api ?? _RoutineApi(),
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => find.byType(SectionedDetailSkeleton).evaluate().isEmpty,
        describe: 'the event to load',
      );
    }

    Future<void> openSheetAndPick(WidgetTester tester, String label) async {
      final attach = find.byKey(const Key('class-routine-attach'));
      await tester.ensureVisible(attach);
      await tester.tap(attach);
      await pumpUntil(
        tester,
        () => find.byKey(const Key('class-routine-picker')).evaluate().isNotEmpty,
        describe: 'the routine attach sheet',
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('class-routine-picker')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text(label).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    for (final content in ['routine', 'plan', 'none']) {
      realtimeWidgetTest(
          'an organiser\'s page fits 320 dp at 2x text from top to bottom '
          '(class $content)', (tester) async {
        tester.view.physicalSize = const Size(320, 9000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final errors = <FlutterErrorDetails>[];
        final reported = FlutterError.onError;
        FlutterError.onError = errors.add;
        addTearDown(() => FlutterError.onError = reported);

        final social = _ClassRoutineSocial(
          club: _club('owner'),
          gymRoutineId: content == 'routine' ? 'r-lower' : null,
          sessionPlanId: content == 'plan' ? 'plan-flow' : null,
        );
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: EventDetailScreen(
              social: social,
              clubSlug: 'club-1',
              eventId: 'e1',
              api: _RoutineApi(
                readablePlans: {if (content == 'plan') 'plan-flow'},
              ),
            ),
          ),
        );
        await pumpUntil(
          tester,
          () => find.byType(SectionedDetailSkeleton).evaluate().isEmpty,
          describe: 'the event to load',
        );
        if (content == 'routine') {
          await pumpUntil(
            tester,
            () => find.text('Back Squat').evaluate().isNotEmpty,
            describe: 'the routine card',
          );
        }
        await tester.pump(const Duration(milliseconds: 300));
        FlutterError.onError = reported;

        expect(
          find.byKey(Key(
              content == 'plan' ? 'session-sequence-attach' : 'class-routine-attach')),
          findsOneWidget,
          reason: 'the organiser\'s card is on the page',
        );
        expect(
          [for (final e in errors) e.exceptionAsString().split('\n').first],
          isEmpty,
        );
        final right = tester.getRect(find.byType(Scaffold).first).right;
        for (final e in find.byType(Text).evaluate()) {
          final box = e.renderObject as RenderBox;
          if (!box.hasSize || !box.attached) continue;
          final edge = box.localToGlobal(Offset(box.size.width, 0)).dx;
          expect(edge, lessThanOrEqualTo(right + 0.5),
              reason: 'text "${(e.widget as Text).data}" runs off the page');
        }
      });
    }

    for (final (name, build) in <(String, _EventSocial Function())>[
      (
        'run',
        () => _EventSocial(
              club: _club('owner'),
              paceTargetSec: 330,
              attendees: const [
                AttendeeView(
                    userId: 'u-1',
                    status: 'going',
                    displayName: 'Bartholomew Featherstonehaugh'),
                AttendeeView(
                    userId: 'u-2', status: 'maybe', displayName: 'Ana'),
              ],
            )
              ..startsAt = DateTime.now().add(const Duration(days: 2))
              ..recurrenceFreq = 'weekly',
      ),
      for (final status in <String?>[null, 'armed', 'running', 'finished'])
        for (final mode in ['host_go', 'self_timed'])
          (
            'race ${status ?? 'not armed'}, $mode',
            () => _EventSocial(
                  club: _club('owner'),
                  startMode: mode,
                  raceStatus: status,
                  dnfCount: status == 'running' ? 2 : null,
                  courses: [
                    _testCourse('c1', 'Half marathon around the reservoir'),
                    _testCourse('c2', '10 km'),
                  ],
                  attendees: const [
                    AttendeeView(
                        userId: 'u-1',
                        status: 'going',
                        displayName: 'Bartholomew Featherstonehaugh'),
                  ],
                )..results = [
                    EventResultView(
                      id: 'r-1',
                      userId: 'u-1',
                      displayName: 'Bartholomew Featherstonehaugh',
                      runId: null,
                      durationS: 5400,
                      distanceM: 21097,
                      rank: 1,
                      finisherStatus: 'finished',
                      organiserApproved: status == 'finished',
                      ageGradePct: 61.2,
                      note: null,
                      createdAt: DateTime.utc(2026, 6, 20, 10),
                      courseId: 'c1',
                    ),
                  ],
          ),
    ]) {
      realtimeWidgetTest(
          'an organiser\'s page fits 320 dp at 2x text from top to bottom '
          '($name)', (tester) async {
        tester.view.physicalSize = const Size(320, 12000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final errors = <FlutterErrorDetails>[];
        final reported = FlutterError.onError;
        FlutterError.onError = errors.add;
        addTearDown(() => FlutterError.onError = reported);

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: EventDetailScreen(
              social: build(),
              clubSlug: 'club-1',
              eventId: 'e1',
            ),
          ),
        );
        await pumpUntil(
          tester,
          () => find.byType(SectionedDetailSkeleton).evaluate().isEmpty,
          describe: 'the event to load',
        );
        await tester.pump(const Duration(milliseconds: 300));
        FlutterError.onError = reported;

        expect(find.byKey(const Key('event-hero')), findsOneWidget);
        expect(
          [for (final e in errors) e.exceptionAsString().split('\n').first],
          isEmpty,
        );
        final right = tester.getRect(find.byType(Scaffold).first).right;
        for (final e in find.byType(Text).evaluate()) {
          final box = e.renderObject as RenderBox;
          if (!box.hasSize || !box.attached) continue;
          final edge = box.localToGlobal(Offset(box.size.width, 0)).dx;
          expect(edge, lessThanOrEqualTo(right + 0.5),
              reason: 'text "${(e.widget as Text).data}" runs off the page');
        }
      });
    }

    _tallTest('an attendee sees the routine with its set counts', (
      tester,
    ) async {
      final social = _ClassRoutineSocial(
        club: _club('member'),
        gymRoutineId: 'r-lower',
      );
      await pumpClass(tester, social);
      await pumpUntil(
        tester,
        () => find.text('Back Squat').evaluate().isNotEmpty,
        describe: 'the routine card',
      );
      final card = find.byKey(const Key('class-routine'));
      expect(card, findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('Class routine')),
          findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('Lower Body')),
          findsOneWidget);
      expect(find.text('3 sets'), findsOneWidget);
      expect(find.text('Romanian Deadlift'), findsOneWidget);
      expect(find.text('1 set'), findsOneWidget);
      // Only the organiser can change it.
      expect(find.byKey(const Key('class-routine-attach')), findsNothing);
    });

    _tallTest('a movement with a how-to offers it beside its name', (
      tester,
    ) async {
      exerciseDemosOnFor(['Back Squat']);
      await pumpClass(
        tester,
        _ClassRoutineSocial(club: _club('member'), gymRoutineId: 'r-lower'),
      );
      await pumpUntil(
        tester,
        () => find.text('Back Squat').evaluate().isNotEmpty,
        describe: 'the routine card',
      );
      // Only the squat has a drawing; the deadlift offers nothing.
      expect(exerciseHowToEntry, findsOneWidget);
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('Back Squat'),
            matching: find.byType(Row),
          ).first,
          matching: exerciseHowToEntry,
        ),
        findsOneWidget,
      );
    });

    _tallTest('a routine that could not be read says so, and Retry reads it', (
      tester,
    ) async {
      final api = _RoutineApi()..failReads = true;
      await pumpClass(
        tester,
        _ClassRoutineSocial(club: _club('member'), gymRoutineId: 'r-lower'),
        api: api,
      );
      await pumpUntil(
        tester,
        () => find.text("Couldn't load the class routine.").evaluate().isNotEmpty,
        describe: 'the routine error',
      );
      expect(find.text('No routine attached.'), findsNothing);
      api.failReads = false;
      await tester.tap(find.text('Retry'));
      await pumpUntil(
        tester,
        () => find.text('Back Squat').evaluate().isNotEmpty,
        describe: 'the routine after Retry',
      );
      expect(find.byKey(const Key('class-routine-error')), findsNothing);
    });

    _tallTest('an organiser is told a routine they cannot read is not found, '
        'not that none is attached', (tester) async {
      await pumpClass(
        tester,
        _ClassRoutineSocial(
          club: _club('event_organiser'),
          gymRoutineId: 'r-lower',
        ),
        api: _RoutineApi(readable: const {}),
      );
      await pumpUntil(
        tester,
        () => find.text('Routine not found.').evaluate().isNotEmpty,
        describe: 'the not-found line',
      );
      expect(find.text('No routine attached.'), findsNothing);
      expect(find.text("Couldn't load the class routine."), findsNothing);
    });

    _tallTest('options that could not be read open no sheet and keep the '
        'attached routine', (tester) async {
      final social = _ClassRoutineSocial(
        club: _club('event_organiser'),
        gymRoutineId: 'r-lower',
      )..failOptions = true;
      await pumpClass(tester, social, api: _RoutineApi()..failReads = true);
      await tester.tap(find.byKey(const Key('class-routine-attach')));
      await pumpUntil(
        tester,
        () => find
            .text("Couldn't load this club's gym routines.")
            .evaluate()
            .isNotEmpty,
        describe: 'the options failure',
      );
      expect(find.byKey(const Key('class-routine-save')), findsNothing);
      expect(social.routineWrites, isEmpty);
      expect(social.gymRoutineId, 'r-lower');

      social.failOptions = false;
      await tester.tap(find.text('Retry').last);
      await pumpUntil(
        tester,
        () => find.byKey(const Key('class-routine-save')).evaluate().isNotEmpty,
        describe: 'the attach sheet after Retry',
      );
      await tester.pump(const Duration(seconds: 7));
    });

    _tallTest('saving the sheet untouched keeps a routine whose title and '
        'option are both missing', (tester) async {
      final social = _ClassRoutineSocial(
        club: _club('event_organiser'),
        gymRoutineId: 'r-lower',
      )..narrowOptions = true;
      await pumpClass(tester, social, api: _RoutineApi()..failReads = true);
      await tester.tap(find.byKey(const Key('class-routine-attach')));
      await pumpUntil(
        tester,
        () => find.byKey(const Key('class-routine-save')).evaluate().isNotEmpty,
        describe: 'the attach sheet',
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('The one attached now'), findsOneWidget);
      await tester.tap(find.byKey(const Key('class-routine-save')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(social.routineWrites, ['r-lower']);
      expect(social.gymRoutineId, 'r-lower');
      await tester.pump(const Duration(seconds: 4));
    });

    _tallTest('a viewer who cannot read the routine sees no card', (
      tester,
    ) async {
      final social = _ClassRoutineSocial(
        club: _club('member'),
        gymRoutineId: 'r-lower',
      );
      await pumpClass(tester, social, api: _RoutineApi(readable: const {}));
      await tester.pump();
      expect(find.byKey(const Key('class-routine')), findsNothing);
      expect(find.text('Class routine'), findsNothing);
    });

    _tallTest('the organiser changes the routine after creation', (
      tester,
    ) async {
      final social = _ClassRoutineSocial(
        club: _club('event_organiser'),
        gymRoutineId: 'r-lower',
      );
      await pumpClass(tester, social);
      await pumpUntil(
        tester,
        () => find.text('Back Squat').evaluate().isNotEmpty,
        describe: 'the routine card',
      );
      await openSheetAndPick(tester, 'Upper Body');
      await tester.tap(find.byKey(const Key('class-routine-save')));
      await pumpUntil(
        tester,
        () => find.text('Bench Press').evaluate().isNotEmpty,
        describe: 'the card to show the new routine',
      );
      expect(social.routineWrites, ['r-upper']);
      expect(find.text('Back Squat'), findsNothing);
      expect(find.text('2 sets'), findsOneWidget);
      expect(find.text('Class routine updated.'), findsOneWidget);
    });

    _tallTest('the organiser clears the routine', (tester) async {
      final social = _ClassRoutineSocial(
        club: _club('event_organiser'),
        gymRoutineId: 'r-lower',
      );
      await pumpClass(tester, social);
      await pumpUntil(
        tester,
        () => find.text('Back Squat').evaluate().isNotEmpty,
        describe: 'the routine card',
      );
      await openSheetAndPick(tester, 'None');
      await tester.tap(find.byKey(const Key('class-routine-save')));
      await pumpUntil(
        tester,
        () => find.text('No routine attached.').evaluate().isNotEmpty,
        describe: 'the card to show no routine',
      );
      expect(social.routineWrites, [null]);
      expect(find.text('Back Squat'), findsNothing);
      // The organiser keeps the card, so a routine can be attached again.
      expect(find.byKey(const Key('class-routine-attach')), findsOneWidget);
    });

    _tallTest(
      'attaching a routine to a class with a session plan says it replaces it',
      (tester) async {
        final social = _ClassRoutineSocial(
          club: _club('event_organiser'),
          sessionPlanId: 'plan-1',
        );
        await pumpClass(tester, social);
        expect(find.text('No routine attached.'), findsOneWidget);
        await openSheetAndPick(tester, 'Lower Body');
        expect(find.byKey(const Key('class-routine-replaces-plan')),
            findsOneWidget);
        await tester.tap(find.byKey(const Key('class-routine-save')));
        await pumpUntil(
          tester,
          () => find.text('Back Squat').evaluate().isNotEmpty,
          describe: 'the card to show the attached routine',
        );
        expect(social.routineWrites, ['r-lower']);
        expect(social.sessionPlanId, isNull);
      },
    );

    _tallTest('a failed write says so and keeps the routine', (
      tester,
    ) async {
      final social = _ClassRoutineSocial(
        club: _club('event_organiser'),
        gymRoutineId: 'r-lower',
      )..failWrite = true;
      await pumpClass(tester, social);
      await pumpUntil(
        tester,
        () => find.text('Back Squat').evaluate().isNotEmpty,
        describe: 'the routine card',
      );
      await openSheetAndPick(tester, 'Upper Body');
      await tester.tap(find.byKey(const Key('class-routine-save')));
      await pumpUntil(
        tester,
        () => find
            .text("Couldn't update the class routine.")
            .evaluate()
            .isNotEmpty,
        describe: 'the failure banner',
      );
      expect(social.routineWrites, ['r-upper']);
      expect(find.text('Back Squat'), findsOneWidget);
    });
  });

  group('EventDetailScreen — class session-plan card (session_planner.md P1)', () {
    const plans = {'plan-flow', 'plan-core'};

    Future<void> pumpClass(
      WidgetTester tester,
      _ClassRoutineSocial social, {
      Set<String> readablePlans = plans,
      _RoutineApi? api,
    }) async {
      // Tall enough that the session card, below the routine card, is built
      // by the lazy ListView without a scroll.
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: EventDetailScreen(
            social: social,
            clubSlug: 'club-1',
            eventId: 'e1',
            api: api ?? _RoutineApi(readablePlans: readablePlans),
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => find.byType(SectionedDetailSkeleton).evaluate().isEmpty,
        describe: 'the event to load',
      );
    }

    Future<void> openSheetAndPick(WidgetTester tester, String label) async {
      final attach = find.byKey(const Key('session-sequence-attach'));
      await tester.ensureVisible(attach);
      await tester.tap(attach);
      await pumpUntil(
        tester,
        () => find
            .byKey(const Key('session-sequence-picker'))
            .evaluate()
            .isNotEmpty,
        describe: 'the session plan attach sheet',
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('session-sequence-picker')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text(label).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Finder inCard(String text) => find.descendant(
      of: find.byKey(const Key('session-sequence')),
      matching: find.text(text),
    );

    _tallTest('an attendee sees the sequence with its cues', (
      tester,
    ) async {
      final social = _ClassRoutineSocial(
        club: _club('member'),
        sessionPlanId: 'plan-flow',
      );
      await pumpClass(tester, social);
      await pumpUntil(
        tester,
        () => inCard('Cat-Cow · flow 30s').evaluate().isNotEmpty,
        describe: 'the session-plan card',
      );
      expect(inCard('Session sequence'), findsOneWidget);
      expect(inCard('Morning Flow'), findsOneWidget);
      expect(inCard('Breathe with the spine'), findsOneWidget);
      // A per-side item expands into a left and a right step.
      expect(inCard('Pigeon (Left) · hold 45s'), findsOneWidget);
      expect(inCard('Pigeon (Right) · hold 45s'), findsOneWidget);
      // Only the organiser can change it.
      expect(find.byKey(const Key('session-sequence-attach')), findsNothing);
    });

    _tallTest('a repeating block lists each round under its own heading', (
      tester,
    ) async {
      final social = _ClassRoutineSocial(
        club: _club('member'),
        sessionPlanId: 'plan-circuit',
      );
      await pumpClass(tester, social, readablePlans: const {'plan-circuit'});
      await pumpUntil(
        tester,
        () => inCard('Hundred · 100 reps').evaluate().isNotEmpty,
        describe: 'the session-plan card',
      );
      expect(inCard('Round 1 of 2'), findsOneWidget);
      expect(inCard('Round 2 of 2'), findsOneWidget);
      expect(inCard('Hundred · 100 reps'), findsNWidgets(2));
      final y = (Finder f) => tester.getTopLeft(f).dy;
      final steps = inCard('Hundred · 100 reps');
      expect(y(inCard('Round 1 of 2')), lessThan(y(steps.first)));
      expect(y(steps.first), lessThan(y(inCard('Round 2 of 2'))));
      expect(y(inCard('Round 2 of 2')), lessThan(y(steps.last)));
    });

    _tallTest('a plan that could not be read says so, and Retry reads it', (
      tester,
    ) async {
      final api = _RoutineApi(readablePlans: plans)..failReads = true;
      await pumpClass(
        tester,
        _ClassRoutineSocial(club: _club('member'), sessionPlanId: 'plan-flow'),
        api: api,
      );
      await pumpUntil(
        tester,
        () => inCard("Couldn't load this session plan.").evaluate().isNotEmpty,
        describe: 'the plan error',
      );
      expect(inCard('None'), findsNothing);
      expect(inCard('Session plan not found.'), findsNothing);
      api.failReads = false;
      await tester.tap(inCard('Retry'));
      await pumpUntil(
        tester,
        () => inCard('Cat-Cow · flow 30s').evaluate().isNotEmpty,
        describe: 'the plan after Retry',
      );
      expect(find.byKey(const Key('session-sequence-error')), findsNothing);
    });

    _tallTest('an organiser is told a plan they cannot read is not found', (
      tester,
    ) async {
      await pumpClass(
        tester,
        _ClassRoutineSocial(
          club: _club('event_organiser'),
          sessionPlanId: 'plan-flow',
        ),
        readablePlans: const {},
      );
      await pumpUntil(
        tester,
        () => inCard('Session plan not found.').evaluate().isNotEmpty,
        describe: 'the not-found line',
      );
      expect(inCard('None'), findsNothing);
      expect(inCard("Couldn't load this session plan."), findsNothing);
    });

    _tallTest('options that could not be read open no sheet and keep the '
        'attached plan', (tester) async {
      final social = _ClassRoutineSocial(
        club: _club('event_organiser'),
        sessionPlanId: 'plan-flow',
      )..failOptions = true;
      await pumpClass(tester, social);
      await tester.tap(find.byKey(const Key('session-sequence-attach')));
      await pumpUntil(
        tester,
        () => find
            .text("Couldn't load your session plans.")
            .evaluate()
            .isNotEmpty,
        describe: 'the options failure',
      );
      expect(find.byKey(const Key('session-sequence-save')), findsNothing);
      expect(social.planWrites, isEmpty);
      expect(social.sessionPlanId, 'plan-flow');
      await tester.pump(const Duration(seconds: 7));
    });

    _tallTest('saving the sheet untouched keeps a plan whose title and option '
        'are both missing', (tester) async {
      final social = _ClassRoutineSocial(
        club: _club('event_organiser'),
        sessionPlanId: 'plan-flow',
      )..narrowOptions = true;
      await pumpClass(tester, social, api: _RoutineApi()..failReads = true);
      await tester.tap(find.byKey(const Key('session-sequence-attach')));
      await pumpUntil(
        tester,
        () =>
            find.byKey(const Key('session-sequence-save')).evaluate().isNotEmpty,
        describe: 'the attach sheet',
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('session-sequence-save')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(social.planWrites, ['plan-flow']);
      expect(social.sessionPlanId, 'plan-flow');
      await tester.pump(const Duration(seconds: 4));
    });

    _tallTest('a viewer who cannot read the plan sees no card', (
      tester,
    ) async {
      final social = _ClassRoutineSocial(
        club: _club('member'),
        sessionPlanId: 'plan-flow',
      );
      await pumpClass(tester, social, readablePlans: const {});
      await tester.pump();
      expect(find.byKey(const Key('session-sequence')), findsNothing);
      expect(find.text('Session sequence'), findsNothing);
    });

    _tallTest('the organiser changes the plan after creation', (
      tester,
    ) async {
      final social = _ClassRoutineSocial(
        club: _club('event_organiser'),
        sessionPlanId: 'plan-flow',
      );
      await pumpClass(tester, social);
      await pumpUntil(
        tester,
        () => inCard('Cat-Cow · flow 30s').evaluate().isNotEmpty,
        describe: 'the session-plan card',
      );
      await openSheetAndPick(tester, 'Core Pilates');
      // No routine is attached, so there is nothing to warn about replacing.
      expect(find.byKey(const Key('session-sequence-replaces-routine')),
          findsNothing);
      await tester.tap(find.byKey(const Key('session-sequence-save')));
      await pumpUntil(
        tester,
        () => inCard('Hundred · 100 reps').evaluate().isNotEmpty,
        describe: 'the card to show the new plan',
      );
      expect(social.planWrites, ['plan-core']);
      expect(inCard('Cat-Cow · flow 30s'), findsNothing);
      expect(inCard('Core Pilates'), findsOneWidget);
      expect(find.text('Session plan updated.'), findsOneWidget);
    });

    _tallTest('the organiser clears the plan', (tester) async {
      final social = _ClassRoutineSocial(
        club: _club('event_organiser'),
        sessionPlanId: 'plan-flow',
      );
      await pumpClass(tester, social);
      await pumpUntil(
        tester,
        () => inCard('Cat-Cow · flow 30s').evaluate().isNotEmpty,
        describe: 'the session-plan card',
      );
      await openSheetAndPick(tester, 'None');
      await tester.tap(find.byKey(const Key('session-sequence-save')));
      await pumpUntil(
        tester,
        () => inCard('None').evaluate().isNotEmpty,
        describe: 'the card to show no plan',
      );
      expect(social.planWrites, [null]);
      expect(social.sessionPlanId, isNull);
      expect(inCard('Cat-Cow · flow 30s'), findsNothing);
      // The organiser keeps the card, so a plan can be attached again.
      expect(find.byKey(const Key('session-sequence-attach')), findsOneWidget);
    });

    _tallTest(
      'attaching a plan to a class with a routine says it replaces it',
      (tester) async {
        final social = _ClassRoutineSocial(
          club: _club('event_organiser'),
          gymRoutineId: 'r-lower',
        );
        await pumpClass(tester, social);
        await pumpUntil(
          tester,
          () => find.text('Back Squat').evaluate().isNotEmpty,
          describe: 'the routine card',
        );
        expect(inCard('None'), findsOneWidget);
        await openSheetAndPick(tester, 'Morning Flow');
        expect(find.byKey(const Key('session-sequence-replaces-routine')),
            findsOneWidget);
        await tester.tap(find.byKey(const Key('session-sequence-save')));
        await pumpUntil(
          tester,
          () => inCard('Cat-Cow · flow 30s').evaluate().isNotEmpty,
          describe: 'the card to show the attached plan',
        );
        expect(social.planWrites, ['plan-flow']);
        expect(social.gymRoutineId, isNull);
        // The re-read follows the cleared routine, so its card empties too.
        expect(find.text('Back Squat'), findsNothing);
        expect(find.text('No routine attached.'), findsOneWidget);
      },
    );

    _tallTest('a failed write says so and keeps the plan', (
      tester,
    ) async {
      final social = _ClassRoutineSocial(
        club: _club('event_organiser'),
        sessionPlanId: 'plan-flow',
      )..failPlanWrite = true;
      await pumpClass(tester, social);
      await pumpUntil(
        tester,
        () => inCard('Cat-Cow · flow 30s').evaluate().isNotEmpty,
        describe: 'the session-plan card',
      );
      await openSheetAndPick(tester, 'Core Pilates');
      await tester.tap(find.byKey(const Key('session-sequence-save')));
      await pumpUntil(
        tester,
        () => find
            .text("Couldn't update the session plan.")
            .evaluate()
            .isNotEmpty,
        describe: 'the failure banner',
      );
      expect(social.planWrites, ['plan-core']);
      expect(social.sessionPlanId, 'plan-flow');
      expect(inCard('Cat-Cow · flow 30s'), findsOneWidget);
    });
  });

  // Decisions § 3442.
  group('EventDetailScreen — reads that fail', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final raceError = find.byKey(const Key('race-session-error'));

    Future<void> pumpEvent(WidgetTester tester, SocialService social) async {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: EventDetailScreen(
          social: social,
          clubSlug: 'fake-slug',
          eventId: 'e1',
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    _tallTest('a running race that could not be read is not "not armed", and '
        'Retry brings End back', (tester) async {
      final social = _EventSocial(club: _club('owner'), raceStatus: 'running')
        ..raceReadFails = true;
      await pumpEvent(tester, social);
      expect(raceError, findsOneWidget);
      expect(find.text(l10n.eventRaceNotArmed), findsNothing);
      expect(find.byKey(const ValueKey('race-arm')), findsNothing);

      social.raceReadFails = false;
      final retry = find.descendant(
          of: raceError, matching: find.text(l10n.errorStateRetry));
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pump();
      await tester.pump();
      expect(raceError, findsNothing);
      expect(find.text(l10n.eventRaceEnd), findsOneWidget);
    });

    _tallTest('a scheduled race that could not be read offers no Arm early',
        (tester) async {
      final social = _EventSocial(
          club: _club('owner'), raceStatus: 'running', startMode: 'scheduled')
        ..raceReadFails = true;
      await pumpEvent(tester, social);
      expect(raceError, findsOneWidget);
      expect(find.byKey(const ValueKey('race-arm-early')), findsNothing);
    });

    _tallTest('a member sees no race error', (tester) async {
      final social = _EventSocial(club: _club('member'))..raceReadFails = true;
      await pumpEvent(tester, social);
      expect(find.text('Saturday Long Run'), findsWidgets);
      expect(raceError, findsNothing);
    });

    _tallTest('a date that could not be read goes back to the one on screen, '
        'and Retry opens it', (tester) async {
      final now = DateTime.now();
      final start = DateTime(now.year, now.month, now.day + 2, 12);
      final social = _EventSocial(club: _club('member'))
        ..startsAt = start
        ..recurrenceFreq = 'weekly';
      await pumpEvent(tester, social);
      ChoiceChip chip(int i) =>
          tester.widgetList<ChoiceChip>(find.byType(ChoiceChip)).elementAt(i);
      expect(chip(0).selected, isTrue);

      final second = DateTime(now.year, now.month, now.day + 9, 12);
      social.attendeesFailAt.add(second);
      await tester.tap(find.byType(ChoiceChip).at(1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(chip(1).selected, isFalse);
      expect(chip(0).selected, isTrue);
      expect(find.text("Couldn't load this date."), findsOneWidget);
      expect(find.text(l10n.eventLoadError), findsNothing);

      social.attendeesFailAt.clear();
      await tester.tap(find.text(l10n.errorStateRetry));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(chip(1).selected, isTrue);
      await tester.pump(const Duration(seconds: 10));
      await tester.pump(const Duration(milliseconds: 300));
    });

    // A realtime change re-reads the page 250 ms later.
    Future<void> reread(WidgetTester tester, _EventSocial social) async {
      social.onChange!();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> clearBanner(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 10));
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> endRace(WidgetTester tester) async {
      await tester.ensureVisible(find.text(l10n.eventRaceEnd));
      await tester.tap(find.text(l10n.eventRaceEnd));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(TextButton, l10n.eventRaceEnd)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    _EventSocial series(String role, {String? raceStatus}) {
      final now = DateTime.now();
      return _EventSocial(club: _club(role), raceStatus: raceStatus)
        ..startsAt = DateTime(now.year, now.month, now.day + 2, 12)
        ..recurrenceFreq = 'weekly';
    }

    DateTime second() {
      final now = DateTime.now();
      return DateTime(now.year, now.month, now.day + 9, 12);
    }

    _tallTest('a running race whose own re-read fails keeps End, and End works',
        (tester) async {
      final social = _EventSocial(club: _club('owner'), raceStatus: 'running');
      await pumpEvent(tester, social);
      social.raceReadFails = true;
      await reread(tester, social);
      expect(raceError, findsNothing);
      expect(find.text(l10n.racesDetailLoadFailed), findsOneWidget);
      await clearBanner(tester);
      await endRace(tester);
      expect(social.ended, hasLength(1));
      expect(find.text(l10n.eventRaceFinished), findsOneWidget);
    });

    _tallTest('a running race stays on screen when the whole page cannot be '
        're-read, and End works', (tester) async {
      final social = _EventSocial(club: _club('owner'), raceStatus: 'running');
      await pumpEvent(tester, social);
      social.offline = true;
      await reread(tester, social);
      expect(find.text('Saturday Long Run'), findsWidgets);
      expect(find.text(l10n.eventLoadError), findsOneWidget);
      expect(find.text(l10n.errorStateRetry), findsOneWidget);
      await clearBanner(tester);
      expect(find.text(l10n.eventLoadError), findsNothing);
      await endRace(tester);
      expect(social.ended, hasLength(1));
      expect(find.text(l10n.eventRaceFinished), findsOneWidget);
    });

    _tallTest('a date picked during a reload does not lose what it says of the '
        'event', (tester) async {
      final social = series('owner');
      await pumpEvent(tester, social);
      final n = tester.widgetList(find.byType(ChoiceChip)).length;
      social.cancelled = {second().toUtc()};
      final hold = Completer<void>();
      social.holdLoad = hold;
      await reread(tester, social);
      await tester.tap(find.byType(ChoiceChip).at(2));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      hold.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widgetList(find.byType(ChoiceChip)).length, n - 1);
    });

    for (final fails in [false, true]) {
      _tallTest('an older read does not undo an End that landed (it fails: $fails)', (tester) async {
        final social = _EventSocial(club: _club('owner'), raceStatus: 'running');
        await pumpEvent(tester, social);
        final hold = Completer<void>();
        social.raceHolds[DateTime.utc(2026, 6, 20, 8)] = hold;
        await reread(tester, social);
        await endRace(tester);
        expect(find.text(l10n.eventRaceFinished), findsOneWidget);
        social.raceReadFails = fails;
        hold.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text(l10n.eventRaceFinished), findsOneWidget);
      });
    }

    _tallTest('a failed reload says nothing over a page opened on top',
        (tester) async {
      final social = _EventSocial(club: _club('owner'), raceStatus: 'running');
      await pumpEvent(tester, social);
      final hold = social.holdLoad = Completer<void>();
      await reread(tester, social);
      unawaited(Navigator.of(tester.element(find.byType(EventDetailScreen)))
          .push(MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('CHECKIN')))));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      social.offline = true;
      hold.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('CHECKIN'), findsOneWidget);
      expect(find.text(l10n.eventLoadError), findsNothing);
    });

    for (final crossing in [false, true]) {
      _tallTest('a refused End on a race another director ended shows it '
          'finished (a reload crosses it: $crossing)', (tester) async {
        final social = _RefusedEndSocial();
        await pumpEvent(tester, social);
        final reload = Completer<void>();
        final after = Completer<void>();
        final next = social.reads + 1;
        if (crossing) social.holds[next] = reload;
        social.holds[crossing ? next + 1 : next] = after;
        social.raceStatus = 'finished';
        if (crossing) await reread(tester, social);
        await endRace(tester);
        await tester.pump(const Duration(milliseconds: 100));
        for (final hold in [reload, after]) {
          hold.complete();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
        }
        expect(find.text(l10n.eventRaceFinished), findsOneWidget);
        await clearBanner(tester);
      });
    }

    _tallTest('an End nobody answers can be pressed again', (tester) async {
      final social = _EventSocial(club: _club('owner'), raceStatus: 'running')
        ..holdEnd = Completer<void>();
      await pumpEvent(tester, social);
      await endRace(tester);
      expect(social.ended, hasLength(1));
      await tester.pump(kBackendLoadTimeout);
      await tester.pump(const Duration(milliseconds: 300));
      await clearBanner(tester);
      social.holdEnd = null;
      await endRace(tester);
      expect(social.ended, hasLength(2));
      expect(find.text(l10n.eventRaceFinished), findsOneWidget);
    });

    _tallTest('a race last seen cancelled is an error when its re-read fails, '
        'so Arm is not offered on a guess', (tester) async {
      final social = _EventSocial(club: _club('owner'), raceStatus: 'cancelled');
      await pumpEvent(tester, social);
      expect(find.byKey(const ValueKey('race-arm')), findsOneWidget);
      social.raceReadFails = true;
      await reread(tester, social);
      expect(raceError, findsOneWidget);
      expect(find.byKey(const ValueKey('race-arm')), findsNothing);
    });

    // Decisions § 3482: the server never arms a finished race again.
    _tallTest('a finished race says so and offers no Arm', (tester) async {
      await pumpEvent(tester,
          _EventSocial(club: _club('owner'), raceStatus: 'finished'));
      expect(find.text(l10n.eventRaceFinished), findsOneWidget);
      expect(find.byKey(const ValueKey('race-arm')), findsNothing);
      expect(find.text(l10n.eventRaceAutoApprove), findsNothing);
    });

    _tallTest('a cancelled race is armed again from its panel', (tester) async {
      final social = _EventSocial(club: _club('owner'), raceStatus: 'cancelled');
      await pumpEvent(tester, social);
      expect(find.text(l10n.eventRaceCancelled), findsOneWidget);
      final arm = find.byKey(const ValueKey('race-arm'));
      await tester.ensureVisible(arm);
      await tester.tap(arm);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.armCalls, 1);
      expect(find.byKey(const ValueKey('race-go')), findsOneWidget);
    });

    for (final (name, startsIn, offered) in [
      ('ahead', const Duration(hours: 1), true),
      ('past', const Duration(minutes: -5), false),
    ]) {
      _tallTest('a cancelled scheduled race with its GO $name '
          '${offered ? 'can' : 'cannot'} be armed again', (tester) async {
        await pumpEvent(
            tester,
            _EventSocial(
                club: _club('owner'),
                raceStatus: 'cancelled',
                startMode: 'scheduled')
              ..raceStartsIn = startsIn);
        expect(find.text(l10n.eventRaceCancelled), findsOneWidget);
        expect(find.byKey(const ValueKey('race-arm-again')),
            offered ? findsOneWidget : findsNothing);
      });
    }

    _tallTest('a member is told nothing about a kept race', (tester) async {
      final social = _EventSocial(
          club: _club('member'), raceStatus: 'running', startMode: 'self_timed');
      await pumpEvent(tester, social);
      social.raceReadFails = true;
      await reread(tester, social);
      expect(find.byKey(const ValueKey('self-timed-participant')),
          findsOneWidget);
      expect(find.text(l10n.racesDetailLoadFailed), findsNothing);
    });

    _tallTest('an older load that fails or answers late does not replace a '
        'newer one', (tester) async {
      for (final fails in [true, false]) {
        final social = _EventSocial(club: _club('owner'), raceStatus: 'armed');
        await pumpEvent(tester, social);
        final older = Completer<void>();
        social.holdLoad = older;
        await reread(tester, social);
        social.raceStatus = 'running';
        await reread(tester, social);
        expect(find.text(l10n.eventRaceRunning), findsOneWidget);

        if (fails) {
          older.completeError(const SocketException('offline'));
        } else {
          social.raceStatus = 'armed';
          older.complete();
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text(l10n.eventRaceRunning), findsOneWidget);
        expect(find.text(l10n.eventLoadError), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
    });

    _tallTest('while a picked date is being read, the race, attendance and '
        "results of the old one take no writes", (tester) async {
      final social = series('owner')
        ..category = 'run'
        ..raceHolds[second()] = Completer<void>();
      await pumpEvent(tester, social);
      VoidCallback? submit() => tester
          .widget<EventResultsSection>(find.byType(EventResultsSection))
          .onSubmit;
      expect(find.byKey(const ValueKey('race-arm')), findsOneWidget);
      expect(submit(), isNotNull);

      await tester.tap(find.byType(ChoiceChip).at(1));
      await tester.pump();
      expect(find.byKey(const ValueKey('race-arm')), findsNothing);
      expect(find.text(l10n.eventRaceNotArmed), findsNothing);
      expect(submit(), isNull);

      social.raceStatus = 'running';
      social.raceHolds[second()]!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(l10n.eventRaceEnd), findsOneWidget);
      expect(submit(), isNotNull);
    });

    _tallTest('attendance cannot be marked under a date not read yet',
        (tester) async {
      final social = series('owner')
        ..category = 'class'
        ..attendees = const [
          AttendeeView(userId: 'u1', status: 'going', displayName: 'Ana'),
        ]
        ..raceHolds[second()] = Completer<void>();
      await pumpEvent(tester, social);
      IconButton mark() => tester.widget<IconButton>(find.ancestor(
          of: find.byIcon(Icons.check_circle_outline),
          matching: find.byType(IconButton)));
      expect(mark().onPressed, isNotNull);
      await tester.tap(find.byType(ChoiceChip).at(1));
      await tester.pump();
      expect(mark().onPressed, isNull);
      social.raceHolds[second()]!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(mark().onPressed, isNotNull);
    });

    _tallTest("a write that lands on the old date leaves the new date's race "
        'to be drawn when it answers', (tester) async {
      final hold = Completer<void>();
      final social = series('owner', raceStatus: 'running')
        ..holdEnd = Completer<void>()
        ..raceHolds[second()] = hold;
      await pumpEvent(tester, social);
      await endRace(tester);
      expect(social.ended, [social.startsAt]);
      await tester.tap(find.byType(ChoiceChip).at(1));
      await tester.pump();
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('race-session-loading')), findsOneWidget);
      social.holdEnd!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      hold.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('race-session-loading')), findsNothing);
      expect(find.text(l10n.eventRaceEnd), findsOneWidget);
      await clearBanner(tester);
    });

    _tallTest('an End that answers after the date was changed is not drawn as '
        "the new date's race", (tester) async {
      final social = series('owner', raceStatus: 'running')
        ..holdEnd = Completer<void>();
      await pumpEvent(tester, social);
      await endRace(tester);
      expect(social.ended, [social.startsAt]);
      await tester.tap(find.byType(ChoiceChip).at(1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      social.holdEnd!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(l10n.eventRaceFinished), findsNothing);
      expect(find.text(l10n.eventRaceRunning), findsOneWidget);
    });

    _tallTest('an End that lands clears the error a failed re-read left',
        (tester) async {
      final social = _EventSocial(club: _club('owner'), raceStatus: 'running')
        ..holdEnd = Completer<void>();
      await pumpEvent(tester, social);
      await endRace(tester);
      social.raceStatus = null;
      await reread(tester, social);
      social.raceReadFails = true;
      await reread(tester, social);
      expect(raceError, findsOneWidget);
      social.holdEnd!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(raceError, findsNothing);
      expect(find.text(l10n.eventRaceFinished), findsOneWidget);
    });

    _tallTest('Retry tapped after the page was left does nothing',
        (tester) async {
      final social = series('member')..attendeesFailAt.add(second());
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: nav,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SizedBox(),
      ));
      unawaited(nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => EventDetailScreen(
            social: social, clubSlug: 'fake-slug', eventId: 'e1'),
      )));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byType(ChoiceChip).at(1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      nav.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(EventDetailScreen), findsNothing);
      await tester.tap(find.text(l10n.errorStateRetry));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    _tallTest('a submit Retry tapped after the page was left does nothing',
        (tester) async {
      final social = _SubmitFailSocial(club: _club('member'));
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: nav,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SizedBox(),
      ));
      unawaited(nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => EventDetailScreen(
            social: social, clubSlug: 'fake-slug', eventId: 'e1'),
      )));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.widgetWithText(FilledButton, 'Submit my time'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.widgetWithText(TextButton, 'Record DNF'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.submitCalls, 1);
      nav.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.text(l10n.errorStateRetry));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(social.submitCalls, 1);
    });

    _tallTest('Arm says so when the courses never answer', (tester) async {
      final social = _EventSocial(club: _club('owner'))
        ..holdCourses = Completer<void>();
      await pumpEvent(tester, social);
      final arm = find.byKey(const ValueKey('race-arm'));
      await tester.ensureVisible(arm);
      await tester.tap(arm);
      await tester.pump();
      await tester.pump(const Duration(seconds: 16));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Race control failed'), findsOneWidget);
      expect(social.armCalls, 0);
      expect(tester.widget<ButtonStyleButton>(arm).onPressed, isNotNull);
      await clearBanner(tester);
    });

    _tallTest('an RSVP that landed is ticked though the reload after it fails',
        (tester) async {
      final social = _EventSocial(club: _club('member'));
      await pumpEvent(tester, social);
      social.offline = true;
      await tester.tap(find.widgetWithText(FilledButton, "I'm in"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.writes, ['rsvp going']);
      expect(find.descendant(
          of: find.byKey(const Key('event-rsvp-going')),
          matching: find.byIcon(Icons.check_circle)), findsOneWidget);
      expect(find.text(l10n.eventAttendees(1)), findsOneWidget);
      await clearBanner(tester);

      await tester.tap(find.byKey(const Key('event-rsvp-going')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.writes, ['rsvp going', 'clear']);
      expect(find.descendant(
          of: find.byKey(const Key('event-rsvp-going')),
          matching: find.byIcon(Icons.check_circle)), findsNothing);
      await clearBanner(tester);
    });

    _tallTest('a full event that stored a waitlist place does not say going',
        (tester) async {
      final social = _EventSocial(club: _club('member'))
        ..storedStatus = 'waitlisted';
      await pumpEvent(tester, social);
      social.offline = true;
      await tester.tap(find.widgetWithText(FilledButton, "I'm in"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(l10n.eventRsvpWaitlisted), findsWidgets);
      expect(find.byIcon(Icons.check_circle), findsNothing);
      await clearBanner(tester);
    });

    _tallTest('a reload that began before the RSVP does not undo it',
        (tester) async {
      final social = _EventSocial(club: _club('member'));
      await pumpEvent(tester, social);
      final older = Completer<void>();
      social.holdLoad = older;
      await reread(tester, social);
      social.offline = true;
      await tester.tap(find.widgetWithText(FilledButton, "I'm in"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      social.offline = false;
      older.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.descendant(
          of: find.byKey(const Key('event-rsvp-going')),
          matching: find.byIcon(Icons.check_circle)), findsOneWidget);
      await clearBanner(tester);
    });

    _tallTest('an RSVP nobody answers says it may have gone through, and the '
        'page checks', (tester) async {
      final social = _EventSocial(club: _club('member'))
        ..holdWrites = Completer<void>();
      await pumpEvent(tester, social);
      await tester.tap(find.widgetWithText(FilledButton, "I'm in"));
      await tester.pump();
      social.viewerRsvp = 'going';
      await tester.pump(kBackendLoadTimeout);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('may have gone through'), findsOneWidget);
      expect(find.textContaining('Something went wrong'), findsNothing);
      expect(find.text(l10n.errorStateRetry), findsNothing);
      expect(find.descendant(
          of: find.byKey(const Key('event-rsvp-going')),
          matching: find.byIcon(Icons.check_circle)), findsOneWidget);
      await clearBanner(tester);
    });

    _tallTest('a check that fails is said after the outcome, not over it',
        (tester) async {
      final social = _EventSocial(club: _club('member'))
        ..holdWrites = Completer<void>();
      await pumpEvent(tester, social);
      await tester.tap(find.widgetWithText(FilledButton, "I'm in"));
      await tester.pump();
      social.offline = true;
      await tester.pump(kBackendLoadTimeout);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('may have gone through'), findsOneWidget);
      expect(find.text(l10n.eventLoadError), findsNothing);
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(l10n.eventLoadError), findsOneWidget);
      await clearBanner(tester);
    });

    _tallTest('Retry repeats the answer pressed, on the date it was pressed on',
        (tester) async {
      final social = series('member')
        ..rsvpRefusal = const SocketException('Failed host lookup');
      await pumpEvent(tester, social);
      await tester.tap(find.widgetWithText(FilledButton, "I'm in"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      social
        ..rsvpRefusal = null
        ..viewerRsvp = 'going';
      await reread(tester, social);
      await tester.tap(find.byType(ChoiceChip).at(1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text(l10n.errorStateRetry));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.clearCalls, 0);
      expect(social.rsvpInstances, [social.startsAt, social.startsAt]);
      await clearBanner(tester);
    });

    _tallTest('attendance nobody answers says so and can be pressed again',
        (tester) async {
      final social = _EventSocial(
        club: _club('owner'),
        category: 'class',
        attendees: const [
          AttendeeView(userId: 'u1', status: 'going', displayName: 'Ana'),
        ],
      )..holdWrites = Completer<void>();
      await pumpEvent(tester, social);
      final mark = find.ancestor(
          of: find.byIcon(Icons.check_circle_outline),
          matching: find.byType(IconButton));
      await tester.tap(mark);
      await tester.pump(kBackendLoadTimeout);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('may have gone through'), findsOneWidget);
      expect(tester.widget<IconButton>(mark).onPressed, isNotNull);
      expect(social.writes, ['attendance attended']);
      await clearBanner(tester);
    });

    _tallTest('a result nobody answers says so and can be sent again',
        (tester) async {
      final social = _EventSocial(club: _club('member'))
        ..results = [
          EventResultView(
            id: 'r1',
            userId: 'u-viewer',
            displayName: 'Ana',
            runId: null,
            rank: 1,
            ageGradePct: null,
            note: null,
            createdAt: DateTime.utc(2026, 6, 20),
            durationS: 1500,
            distanceM: 5000,
            finisherStatus: 'finished',
            organiserApproved: false,
          ),
        ]
        ..holdWrites = Completer<void>();
      await pumpEvent(tester, social);
      final results = find.byType(EventResultsSection);
      tester.widget<EventResultsSection>(results).onRemove!();
      await tester.pump();
      expect(tester.widget<EventResultsSection>(results).submitting, isTrue);
      await tester.pump(kBackendLoadTimeout);
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.writes, ['remove']);
      expect(find.textContaining('may have gone through'), findsOneWidget);
      expect(tester.widget<EventResultsSection>(results).submitting, isFalse);
      await clearBanner(tester);
    });

    _tallTest('an End nobody answers says it may have landed, and shows that '
        'it did', (tester) async {
      final social = _EventSocial(club: _club('owner'), raceStatus: 'running')
        ..holdEnd = Completer<void>();
      await pumpEvent(tester, social);
      await endRace(tester);
      social.raceStatus = 'finished';
      await tester.pump(kBackendLoadTimeout);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('may have gone through'), findsOneWidget);
      expect(find.textContaining('Race control failed'), findsNothing);
      expect(find.text(l10n.eventRaceFinished), findsOneWidget);
      await clearBanner(tester);
    });

    _tallTest('a scheduled race that cannot be read says so in 15 seconds',
        (tester) async {
      final social = _EventSocial(club: _club('owner'), startMode: 'scheduled')
        ..holdEnsure = Completer<bool>()
        ..holdAttendees = Completer<void>();
      await pumpEvent(tester, social);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 10));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(l10n.eventTimeoutError), findsOneWidget);
    });

    _tallTest('a picked date whose race session is never created still opens, '
        'with the race unread', (tester) async {
      final social = series('owner')..startMode = 'scheduled';
      await pumpEvent(tester, social);
      social.holdEnsure = Completer<bool>();
      await tester.tap(find.byType(ChoiceChip).at(1));
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(l10n.eventLoadError), findsNothing);
      expect(tester.widget<ChoiceChip>(find.byType(ChoiceChip).at(1)).selected,
          isTrue);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('race-session-error')), findsOneWidget);
    });

    _tallTest('a connection that drops during an RSVP may have delivered it',
        (tester) async {
      final social = _EventSocial(club: _club('member'))..dropWrites = true;
      await pumpEvent(tester, social);
      social.viewerRsvp = 'going';
      await tester.tap(find.widgetWithText(FilledButton, "I'm in"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('may have gone through'), findsOneWidget);
      expect(find.text(l10n.errorStateRetry), findsNothing);
      expect(find.descendant(
          of: find.byKey(const Key('event-rsvp-going')),
          matching: find.byIcon(Icons.check_circle)), findsOneWidget);
      await clearBanner(tester);
    });

    _tallTest('and during attendance or a result', (tester) async {
      final social = _EventSocial(
        club: _club('owner'),
        category: 'class',
        attendees: const [
          AttendeeView(userId: 'u1', status: 'going', displayName: 'Ana'),
        ],
      )..dropWrites = true;
      await pumpEvent(tester, social);
      await tester.tap(find.ancestor(
          of: find.byIcon(Icons.check_circle_outline),
          matching: find.byType(IconButton)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.writes, ['attendance attended']);
      expect(find.textContaining('may have gone through'), findsOneWidget);
      await clearBanner(tester);

      social.category = 'run';
      await reread(tester, social);
      tester
          .widget<EventResultsSection>(find.byType(EventResultsSection))
          .onRemove!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.writes.last, 'remove');
      expect(find.textContaining('may have gone through'), findsOneWidget);
      await clearBanner(tester);
    });

    _tallTest('an Arm that could not read the courses waits for the outcome '
        'already up', (tester) async {
      final social = _EventSocial(club: _club('owner'))
        ..coursesReadFails = true
        ..dropWrites = true;
      await pumpEvent(tester, social);
      await tester.tap(find.text(l10n.eventRsvpDeclined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('may have gone through'), findsOneWidget);
      await tester.ensureVisible(find.text(l10n.eventRaceArm));
      await tester.tap(find.text(l10n.eventRaceArm));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('may have gone through'), findsOneWidget);
      expect(find.textContaining('Race control failed'), findsNothing);
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Race control failed'), findsOneWidget);
      expect(social.armCalls, 0);
      await clearBanner(tester);
    });

    _tallTest('an Arm failure that waited is dropped once a later Arm works',
        (tester) async {
      final social = _EventSocial(club: _club('owner'))
        ..coursesReadFails = true
        ..dropWrites = true;
      await pumpEvent(tester, social);
      await tester.tap(find.text(l10n.eventRsvpDeclined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.ensureVisible(find.text(l10n.eventRaceArm));
      await tester.tap(find.text(l10n.eventRaceArm));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      social
        ..coursesReadFails = false
        ..dropWrites = false;
      await tester.tap(find.text(l10n.eventRaceArm));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.armCalls, 1);
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Race control failed'), findsNothing);
      await clearBanner(tester);
    });

    _tallTest('an older payment check that fails says nothing over a newer '
        'answer', (tester) async {
      final older = Completer<void>();
      final social = _EventSocial(club: _club('member'))
        ..priced = true
        ..payGates.add(older);
      await pumpEvent(tester, social);
      await reread(tester, social);
      older.completeError(const SocketException('offline'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('returned-payment-error')), findsNothing);
    });

    _tallTest('a price read as the page opened is known when the connection '
        'has gone', (tester) async {
      final social = _EventSocial(club: _club('member'))..priced = true;
      await pumpEvent(tester, social);
      await tester.pump();
      social
        ..priceFails = true
        ..returnedFails = true;
      await reread(tester, social);
      expect(find.byKey(const Key('returned-payment-error')), findsOneWidget);
    });

    _EventSocial goingOnPriced({bool? orderHeld = false}) => _EventSocial(
          club: _club('member'),
          viewerRsvp: 'going',
          attendees: [AttendeeView(userId: 'u-viewer', status: 'going')],
        )
          ..priced = true
          ..orderHeld = orderHeld;

    Future<void> answer(WidgetTester tester, String label) async {
      await tester.tap(find.text(label).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    _tallTest('a free place on an event priced later is given up once asked, '
        'and kept on a no', (tester) async {
      final social = goingOnPriced();
      await pumpEvent(tester, social);
      await tester.pump();
      await answer(tester, l10n.eventRsvpGoing);
      expect(find.text(l10n.eventGiveUpPlaceBody), findsOneWidget);
      await answer(tester, l10n.commonCancel);
      expect(social.writes, isEmpty);

      await answer(tester, l10n.eventRsvpDeclined);
      await answer(tester, l10n.eventGiveUpPlaceConfirm);
      expect(social.writes, ['rsvp declined']);

      await answer(tester, l10n.eventRsvpGoing);
      await answer(tester, l10n.eventGiveUpPlaceConfirm);
      expect(social.writes, ['rsvp declined', 'clear']);
    });

    _tallTest('a place with an order behind it is never given up by an answer',
        (tester) async {
      final social = goingOnPriced(orderHeld: true);
      await pumpEvent(tester, social);
      await tester.pump();
      for (final label in [
        l10n.eventRsvpGoing,
        l10n.eventRsvpMaybe,
        l10n.eventRsvpDeclined,
      ]) {
        await answer(tester, label);
        expect(find.text(l10n.eventPaidCancelOnWeb), findsOneWidget);
        expect(find.text(l10n.eventGiveUpPlaceBody), findsNothing);
      }
      expect(social.writes, isEmpty);
      await clearBanner(tester);
    });

    _tallTest('a paid place on an event whose price is gone is kept by the '
        'server, and the phone says where to cancel (decisions § 3488)',
        (tester) async {
      final social = goingOnPriced()
        ..priced = false
        ..rsvpRefusal = const PostgrestException(
            message: 'event_place_paid', code: 'P0001');
      await pumpEvent(tester, social);
      await tester.pump();
      for (final label in [l10n.eventRsvpGoing, l10n.eventRsvpDeclined]) {
        await answer(tester, label);
        expect(find.text(l10n.eventPaidCancelOnWeb), findsOneWidget);
        expect(find.text(l10n.eventPaidCancelOnWebOpen), findsOneWidget);
        expect(find.textContaining("Couldn't update your RSVP"), findsNothing);
        expect(find.text(l10n.errorStateRetry), findsNothing);
      }
      expect(social.clearCalls, 1);
      expect(social.rsvpCalls, 1);
      expect(social.writes, isEmpty);
      await clearBanner(tester);
    });

    _tallTest('orders that cannot be read hold the answer back', (tester) async {
      final social = goingOnPriced(orderHeld: null);
      await pumpEvent(tester, social);
      await tester.pump();
      await answer(tester, l10n.eventRsvpDeclined);
      expect(social.writes, isEmpty);
      expect(find.textContaining("Couldn't update your RSVP"), findsOneWidget);
      await clearBanner(tester);
    });

    for (final (label, write) in [
      (l10n.eventRsvpDeclined, 'rsvp declined'),
      (l10n.eventRsvpMaybe, 'rsvp maybe'),
      (l10n.eventRsvpGoing, 'clear'),
    ]) {
      _tallTest('$label after unread orders is still asked about on Retry',
          (tester) async {
        final social = goingOnPriced(orderHeld: null);
        await pumpEvent(tester, social);
        await tester.pump();
        await answer(tester, label);
        expect(social.writes, isEmpty);
        social.orderHeld = false;
        await answer(tester, l10n.errorStateRetry);
        expect(find.text(l10n.eventGiveUpPlaceBody), findsOneWidget);
        expect(social.writes, isEmpty);
        await answer(tester, l10n.eventGiveUpPlaceConfirm);
        expect(social.writes, [write]);
        await clearBanner(tester);
      });
    }

    _tallTest('a yes to giving the place up holds for the Retry of its write',
        (tester) async {
      final social = goingOnPriced()
        ..rsvpRefusal = const PostgrestException(message: 'boom', code: '500');
      await pumpEvent(tester, social);
      await tester.pump();
      await answer(tester, l10n.eventRsvpDeclined);
      await answer(tester, l10n.eventGiveUpPlaceConfirm);
      expect(social.writes, isEmpty);
      social.rsvpRefusal = null;
      await answer(tester, l10n.errorStateRetry);
      expect(find.text(l10n.eventGiveUpPlaceBody), findsNothing);
      expect(social.writes, ['rsvp declined']);
      await clearBanner(tester);
    });

    _tallTest('a Retry for a date no longer on screen asks about that date',
        (tester) async {
      final now = DateTime.now();
      final social = goingOnPriced(orderHeld: null)
        ..startsAt = DateTime(now.year, now.month, now.day + 2, 12)
        ..recurrenceFreq = 'weekly';
      await pumpEvent(tester, social);
      await tester.pump();
      await answer(tester, l10n.eventRsvpDeclined);
      social
        ..orderHeld = false
        ..attendees = const [
          AttendeeView(userId: 'u-1', status: 'going', displayName: 'Ana'),
        ];
      tester
          .widget<ChoiceChip>(find.byType(ChoiceChip).at(1))
          .onSelected!(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await answer(tester, l10n.errorStateRetry);
      expect(find.text(l10n.eventGiveUpPlaceBody), findsOneWidget);
      expect(social.writes, isEmpty);
      await answer(tester, l10n.commonCancel);
      expect(social.writes, isEmpty);
      await clearBanner(tester);
    });

    _tallTest('a slow page draws without its race, which is drawn when it '
        'answers', (tester) async {
      final head = Completer<void>();
      final hold = Completer<void>();
      final social = _EventSocial(club: _club('owner'), raceStatus: 'armed')
        ..holdLoad = head
        ..raceHolds[DateTime.utc(2026, 6, 20, 8)] = hold;
      await pumpEvent(tester, social);
      await tester.pump(const Duration(seconds: 12));
      head.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Saturday Long Run'), findsWidgets);
      expect(find.byKey(const Key('race-session-loading')), findsOneWidget);
      expect(find.text(l10n.eventRaceArm), findsNothing);
      await tester.pump(const Duration(seconds: 7));
      hold.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('race-session-loading')), findsNothing);
      expect(find.text(l10n.eventRaceArmed), findsOneWidget);
    });

    _tallTest('a club and event read of six seconds leave room for a race '
        'whose session never answers', (tester) async {
      final head = Completer<void>();
      final social = _EventSocial(club: _club('owner'), startMode: 'scheduled')
        ..holdLoad = head
        ..holdEnsure = Completer<bool>();
      await pumpEvent(tester, social);
      await tester.pump(const Duration(seconds: 6));
      head.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Saturday Long Run'), findsWidgets);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 5));
      }
      expect(find.text(l10n.eventTimeoutError), findsNothing);
      expect(find.byKey(const Key('race-session-error')), findsOneWidget);
    });

    _tallTest('a failed payment check is only said for an event with a price',
        (tester) async {
      final failed = find.byKey(const Key('returned-payment-error'));
      final social = _EventSocial(club: _club('member'))..returnedFails = true;
      await pumpEvent(tester, social);
      await tester.pump();
      expect(failed, findsNothing);
      social.priced = true;
      await reread(tester, social);
      expect(failed, findsOneWidget);
    });

    _tallTest("I'm in is not sent while the race's courses cannot be read",
        (tester) async {
      final social = _EventSocial(club: _club('member'))
        ..coursesReadFails = true;
      await pumpEvent(tester, social);
      expect(find.byKey(const Key('event-courses-error')), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, "I'm in"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.rsvpCalls, 0);
      expect(find.textContaining("Couldn't update your RSVP"), findsOneWidget);
      await clearBanner(tester);

      social
        ..coursesReadFails = false
        ..courses = [_testCourse('c-half', 'Half'), _testCourse('c-10k', '10K')];
      await tester.tap(find.widgetWithText(FilledButton, "I'm in"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('course-option-c-10k')), findsOneWidget);
      expect(social.rsvpCalls, 0);
      await tester.tap(find.byKey(const Key('course-option-c-10k')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.lastRsvpCourseId, 'c-10k');
      expect(find.byKey(const Key('event-courses-error')), findsNothing);
      await clearBanner(tester);
    });

    _tallTest('a decline needs no course list', (tester) async {
      final social = _EventSocial(club: _club('member'))
        ..coursesReadFails = true;
      await pumpEvent(tester, social);
      await tester.tap(find.text(l10n.eventRsvpDeclined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(social.lastRsvpStatus, 'declined');
      await clearBanner(tester);
    });

    _tallTest('a returned payment stays up when its re-read fails, but not for '
        'another account', (tester) async {
      final note = find.byKey(const Key('returned-payment'));
      final failed = find.byKey(const Key('returned-payment-error'));
      final social = _EventSocial(club: _club('member'))
        ..returned = (reason: 'full', amountCents: 2200, currency: 'usd');
      await pumpEvent(tester, social);
      expect(note, findsOneWidget);
      social.returnedFails = true;
      await reread(tester, social);
      expect(note, findsOneWidget);
      social.viewer = 'u-other';
      await reread(tester, social);
      expect(note, findsNothing);
      expect(failed, findsOneWidget);
      social
        ..returnedFails = false
        ..returned = null;
      await tester.tap(
          find.descendant(of: failed, matching: find.text(l10n.errorStateRetry)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(failed, findsNothing);
      expect(note, findsNothing);
    });

    _tallTest('a scheduled race whose session is never created still opens',
        (tester) async {
      final social = _EventSocial(club: _club('owner'), startMode: 'scheduled')
        ..holdEnsure = Completer<bool>();
      await pumpEvent(tester, social);
      expect(find.text('Saturday Long Run'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Saturday Long Run'), findsWidgets);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('race-session-error')), findsOneWidget);
    });
  });
}
