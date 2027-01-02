import 'dart:async';

import 'package:api_client/api_client.dart' show ApiClient;
import 'package:core_models/core_models.dart'
    show ParkCourseListing, ParkListing;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:ui_kit/ui_kit.dart';

import '../adaptive_width.dart';
import '../auth_error.dart';
import '../event_course_run_offer.dart';
import '../event_park_course.dart';
import '../backend_timeout.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../preferences.dart';
import '../race_results_poll.dart';
import '../recurrence.dart';
import '../screen_names.dart';
import '../social_service.dart';
import '../widgets/confirm_destructive.dart';
import '../widgets/error_state.dart';
import '../widgets/event_meet_point.dart';
import '../widgets/event_park_course_block.dart';
import '../widgets/loading_skeletons.dart';
import '../widgets/report_sheet.dart';
import '../widgets/section_scroll_view.dart';
import '../widgets/single_flight.dart';
import '../widgets/top_banner.dart';
import '../widgets/unverified_tag.dart';
import 'event_detail_screen.dart';
import 'group_run_form_screen.dart';
import 'park_courses_screen.dart'
    show ParkCourseScreen, loadEventParkCourseIntoRecorder;
import 'public_run_screen.dart';

enum _Phase { loading, run, missing, failed }

/// The stable-id event page, `/events/<id>` on web (issue #1623, decisions
/// § 2982, § 2983). A runner's posted group run is an ordinary event in a
/// hidden host club, so this page shows it with none of a club's parts
/// (join, members, posts, roles, results, races): Unverified, posted by a
/// runner, hosted by, the public meeting point, I'm going and Report, and the
/// host's Edit and Delete. A club event reached by its id alone (a push, a
/// notification) is forwarded to its club's event page.
class GroupRunScreen extends StatefulWidget {
  const GroupRunScreen({
    super.key,
    required this.social,
    required this.eventId,
    this.api,
  });

  final SocialService social;
  final String eventId;
  final ApiClient? api;

  @override
  State<GroupRunScreen> createState() => _GroupRunScreenState();
}

EventView _withoutMyAnswer(EventView e) => EventView(
      row: e.row,
      byday: e.byday,
      attendeeCount: e.attendeeCount > 0 ? e.attendeeCount - 1 : 0,
      attendeeCountKnown: e.attendeeCountKnown,
      viewerRsvp: null,
      nextInstanceStart: e.nextInstanceStart,
      hasLiveOccurrence: e.hasLiveOccurrence,
      cancellationsKnown: e.cancellationsKnown,
      parkCourse: e.parkCourse,
    );

class _GroupRunScreenState extends State<GroupRunScreen>
    with WidgetsBindingObserver {
  _Phase _phase = _Phase.loading;
  EventView? _event;
  String? _hostName;
  ({double lat, double lng})? _meetPoint;

  /// A read that worked no longer found the run this page is showing
  /// (decisions § 3480). What is on screen stays, and its writes are off.
  bool _gone = false;
  bool _rsvpBusy = false;
  bool _rereadingAnswers = false;
  bool _deleting = false;
  ApiClient? _api;
  List<({EventCourseTime time, String? name, String? avatarUrl})>?
      _courseTimes;
  bool _courseTimesFailed = false;
  int _courseTimesSeq = 0;
  bool _loadingCourseRun = false;
  DateTime? _startedOccurrence;
  bool _goingStarted = false;
  final _open = SingleFlight();

  /// Asks now and then whether the run is still there (decisions § 3770).
  late final RaceResultsPoll _runCheck =
      RaceResultsPoll(ask: _checkStillThere, onNote: () {});

  ApiClient get _client => _api ??= widget.api ?? ApiClient();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _runCheck.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _runCheck.covered = ModalRoute.of(context)?.isCurrent == false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_checkStillThere());
  }

  /// Asked on the way back to the app, after a refused write and by
  /// [_runCheck]. A check that fails is no answer, says nothing and returns
  /// false.
  Future<bool> _checkStillThere() async {
    final e = _event;
    if (e == null) return true;
    _runCheck.askedElsewhere();
    final landed = _landedSeq;
    try {
      final there = await widget.social
          .canReadEvent(e.row.id)
          .timeout(kBackendLoadTimeout);
      if (!mounted || landed != _landedSeq) return true;
      if (!there) {
        setState(() => _gone = true);
      } else if (_gone) {
        await _load();
      }
      return true;
    } catch (err) {
      debugPrint('GroupRunScreen run check failed: $err');
      return !mounted || landed != _landedSeq;
    }
  }

  Future<void> _checkGoneAgain() async {
    final landed = _landedSeq;
    await _load();
    if (mounted && _gone && landed != _landedSeq) {
      showTopBanner(context, AppLocalizations.of(context).eventGone);
    }
  }

  int _landedSeq = 0;

  void _runMissing() {
    _landedSeq++;
    setState(() {
      _gone = _event != null;
      _phase = _gone ? _Phase.run : _Phase.missing;
    });
  }

  Future<void> _load() async {
    _runCheck.askedElsewhere();
    if (_event == null) setState(() => _phase = _Phase.loading);
    try {
      final ref = await widget.social
          .fetchEventClubRef(widget.eventId)
          .timeout(kBackendLoadTimeout);
      if (!mounted) return;
      if (ref == null) {
        _runMissing();
        return;
      }
      if (ref.kind == 'club') {
        // single-flight: the page's own load replacing itself, not a tap
        await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
          settings: ScreenName.eventDetail.settings,
          builder: (_) => EventDetailScreen(
            social: widget.social,
            clubSlug: ref.slug,
            eventId: widget.eventId,
            api: widget.api,
          ),
        ));
        return;
      }
      // The page, and with it Edit, appears only once the meeting point is
      // in: an edit opened before it would carry no pin and could not save.
      final (event, point) = await (
        widget.social.fetchEventById(widget.eventId),
        widget.social.fetchEventMeetPoint(widget.eventId),
      ).wait.timeout(kBackendLoadTimeout);
      if (!mounted) return;
      if (event == null) {
        _runMissing();
        return;
      }
      _landedSeq++;
      setState(() {
        _event = event;
        _gone = false;
        _hostName = ref.name.isEmpty ? null : ref.name;
        _meetPoint = point;
        _phase = _Phase.run;
      });
      if (event.parkCourse != null) {
        unawaited(_loadCourseTimes(event));
        unawaited(_loadGoingStarted(event));
      }
    } catch (e) {
      debugPrint('GroupRunScreen load failed: $e');
      if (!mounted) return;
      if (_event == null) {
        setState(() => _phase = _Phase.failed);
        return;
      }
      final l10n = AppLocalizations.of(context);
      showTopBanner(
        context,
        l10n.eventLoadError,
        duration: const Duration(seconds: 6),
        actionLabel: l10n.errorStateRetry,
        onAction: _load,
      );
    }
  }

  /// Whether the runner is going to the occurrence that has already started
  /// (issue #1627), for Run this course. An auxiliary read: a failure leaves
  /// the button off.
  Future<void> _loadGoingStarted(EventView e) async {
    final started =
        eventCourseStartedOccurrence(e.toRecurrence(), DateTime.now());
    var going = false;
    if (started != null) {
      try {
        going = await widget.social
            .fetchViewerGoingTo(e.row.id, started)
            .timeout(kBackendLoadTimeout);
      } catch (err) {
        debugPrint('group run course run: going read failed: $err');
      }
    }
    if (!mounted) return;
    setState(() {
      _startedOccurrence = started;
      _goingStarted = going;
    });
  }

  /// An auxiliary read: a failure is a line with Retry inside the course block.
  Future<void> _loadCourseTimes(EventView e) async {
    final instance = courseTimesOccurrence(
      e.toRecurrence(),
      e.hasLiveOccurrence ? e.nextInstanceStart : null,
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
          : await _client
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
      debugPrint('group run course times: read failed: $err');
      if (!mounted || seq != _courseTimesSeq) return;
      setState(() => _courseTimesFailed = true);
    }
  }

  Future<void> _openParkCourse(EventParkCourse course) async {
    final l10n = AppLocalizations.of(context);
    final navigator = Navigator.of(context);
    final api = _client;
    ({ParkListing park, ParkCourseListing course})? found;
    try {
      found =
          await api.fetchParkCourseById(course.id).timeout(kBackendLoadTimeout);
    } catch (e) {
      debugPrint('group run park course: open failed: $e');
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

  Future<void> _toggleGoing(EventView e) async {
    // The press drops out or joins by the answer on screen, so one that was
    // not read sends nothing (decisions § 3634).
    if (_rsvpBusy || _gone || !e.hasLiveOccurrence || !e.viewerRsvpKnown) {
      return;
    }
    setState(() => _rsvpBusy = true);
    var calledOff = false;
    var dateGone = false;
    final dropped = e.viewerRsvp == 'going';
    var wrote = false;
    String? stored;
    try {
      if (dropped) {
        await widget.social.clearRsvp(e.row.id, e.nextInstanceStart);
        wrote = true;
      } else {
        calledOff = !e.cancellationsKnown &&
            await widget.social
                .isOccurrenceCalledOff(e.row.id, e.nextInstanceStart)
                .timeout(kBackendLoadTimeout);
        if (!calledOff) {
          try {
            stored = await widget.social
                    .rsvpEvent(e.row.id, 'going', e.nextInstanceStart) ??
                'going';
            wrote = true;
          } catch (err) {
            calledOff = isCalledOffRefusal(err);
            dateGone = isDateGoneRefusal(err);
            if (!calledOff && !dateGone) rethrow;
          }
        }
        if ((calledOff || dateGone) && mounted) {
          final l10n = AppLocalizations.of(context);
          showTopBanner(
            context,
            dateGone ? l10n.eventOccurrenceMoved : l10n.eventOccurrenceCancelled,
            duration: const Duration(seconds: 6),
          );
        }
      }
      EventView? fresh;
      var reread = true;
      try {
        fresh = await widget.social
            .fetchEventById(e.row.id)
            .timeout(kBackendLoadTimeout);
      } catch (err) {
        if (!wrote) rethrow;
        debugPrint('GroupRunScreen read after rsvp failed: $err');
        reread = false;
      }
      // The write answered, so the answer is known whatever the read after it
      // could learn; that read only adds the count.
      if (wrote && (fresh == null ? !reread : !fresh.viewerRsvpKnown)) {
        fresh = (fresh ?? e).withAnswers(
          goingCount: fresh?.goingCount,
          viewerRsvp: stored,
          viewerRsvpKnown: true,
        );
      }
      if (mounted) {
        _landedSeq++;
        setState(() {
          // A blocked runner's RSVP is what kept the run readable (decisions
          // § 3367), so dropping out can leave no run to read. The answer went
          // in either way.
          _gone = fresh == null;
          _event = fresh ?? (dropped ? _withoutMyAnswer(e) : e);
        });
      }
    } catch (err) {
      debugPrint('GroupRunScreen rsvp failed: $err');
      // A reload that fails after a refusal's banner must not replace it.
      if (mounted && !calledOff && !dateGone) {
        final l10n = AppLocalizations.of(context);
        final paid = isPaidPlaceRefusal(err);
        showTopBanner(
          context,
          paid
              ? l10n.eventPaidCancelOnWeb
              : l10n.eventRsvpFailed(friendlyError(l10n, err)),
          duration: Duration(seconds: paid ? 6 : 3),
        );
        unawaited(_checkStillThere());
      }
    } finally {
      if (mounted) setState(() => _rsvpBusy = false);
    }
  }

  /// Reads the going count and the viewer's answer again, and nothing else.
  Future<void> _rereadAnswers(EventView e) async {
    if (_rereadingAnswers) return;
    _rereadingAnswers = true;
    final landed = _landedSeq;
    try {
      final fresh = await widget.social.rereadEventAnswers(e);
      if (!mounted || landed != _landedSeq) return;
      setState(() => _event = fresh);
    } catch (err) {
      debugPrint('GroupRunScreen answers reread failed: $err');
    } finally {
      _rereadingAnswers = false;
    }
  }

  Future<void> _edit(EventView e) async {
    final point = _meetPoint;
    if (point == null) return;
    final saved = await showGroupRunForm(
      context,
      social: widget.social,
      existing: GroupRunExisting(
        id: e.row.id,
        title: e.row.title,
        startsAt: e.row.startsAt,
        timezone: e.row.timezone,
        recurrenceFreq: e.row.recurrenceFreq,
        place: e.row.meetLabel ?? '',
        lat: point.lat,
        lng: point.lng,
        distanceM: e.row.distanceM,
        paceTargetSec: e.row.paceTargetSec,
        parkCourseId: e.row.parkCourseId,
      ),
    );
    if (saved == null || !mounted) return;
    showTopBanner(context, AppLocalizations.of(context).groupRunSaved);
    await _load();
  }

  Future<void> _delete(EventView e) async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirmDestructive(
      context,
      title: l10n.groupRunDeleteTitle,
      body: l10n.groupRunDeleteBody(e.row.title),
      confirmLabel: l10n.groupRunDelete,
    );
    if (!ok || !mounted) return;
    setState(() => _deleting = true);
    try {
      await widget.social.deleteEvent(e.row.id);
    } catch (err) {
      debugPrint('GroupRunScreen delete failed: $err');
      if (mounted) {
        setState(() => _deleting = false);
        // guard_paid_event_delete: a run that took money keeps its records.
        final paid = err is PostgrestException &&
            err.message == 'paid_event_has_orders';
        showTopBanner(
          context,
          paid ? l10n.groupRunDeleteHasPayments : l10n.groupRunDeleteFailed,
        );
        unawaited(_checkStillThere());
      }
      return;
    }
    if (!mounted) return;
    showTopBanner(context, l10n.groupRunDeleted);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    _runCheck.follow(_gone || _deleting ? null : _event?.row.id,
        finished: false);
    final l10n = AppLocalizations.of(context);
    switch (_phase) {
      case _Phase.loading:
        return DetailPage.placeholder(
          child: contentColumn(
            context,
            SectionedDetailSkeleton(label: l10n.commonLoading, hasAction: true),
          ),
        );
      case _Phase.failed:
        return DetailPage.placeholder(
          child: AppErrorState(
            key: const ValueKey('group-run-load-error'),
            message: l10n.eventLoadError,
            onRetry: _load,
          ),
        );
      case _Phase.missing:
        return DetailPage.placeholder(
          child: EmptyState(
            key: const ValueKey('group-run-missing'),
            icon: Icons.event_busy,
            title: l10n.eventNotFound,
          ),
        );
      case _Phase.run:
        return _page(context, l10n, _event!);
    }
  }

  Widget _page(BuildContext context, AppLocalizations l10n, EventView e) {
    final theme = Theme.of(context);
    final viewerId = widget.social.currentUserId;
    final isHost = viewerId != null && e.row.authorId == viewerId;
    final going = e.viewerRsvp == 'going';
    final locale = localeToTag(Localizations.localeOf(context));
    final meetPoint = _meetPoint;
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    // Run this course is the page's filled button while it shows, so I'm
    // going, which then answers the next occurrence, is outlined beside it.
    final courseRunOffered = switch (e.parkCourse) {
      final course? =>
        eventCourseClosure(course) == null &&
            eventCourseRunOffered(
              nextLive: e.confirmedNextStart,
              goingNext: going,
              started: _startedOccurrence,
              goingStarted: _goingStarted,
              now: DateTime.now(),
            ),
      null => false,
    };
    return DetailPage(
      title: e.row.title,
      moreTooltip: l10n.commonMore,
      busyLabel: _deleting ? l10n.commonLoading : null,
      actions: [
        if (isHost) ...[
          AppBarAction(
            key: const ValueKey('group-run-edit'),
            icon: const Icon(Icons.edit_outlined),
            label: l10n.groupRunEdit,
            menuOnly: true,
            onPressed:
                meetPoint == null || _deleting || _gone ? null : () => _edit(e),
          ),
          AppBarAction(
            key: const ValueKey('group-run-delete'),
            icon: const Icon(Icons.delete_outline),
            label: l10n.groupRunDelete,
            destructive: true,
            menuOnly: true,
            onPressed: _deleting || _gone ? null : () => _delete(e),
          ),
        ] else if (viewerId != null)
          AppBarAction(
            key: const ValueKey('group-run-report'),
            icon: const Icon(Icons.flag_outlined),
            label: l10n.reportTitleEvent,
            destructive: true,
            menuOnly: true,
            onPressed: () => showReportSheet(
              context,
              api: _client,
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
                key: const ValueKey('group-run-gone'),
                icon: Icons.event_busy,
                message: l10n.eventGone,
                onRetry: _checkGoneAgain,
              ),
            ],
            DetailHero(
              key: const ValueKey('group-run-hero'),
              title: e.row.title,
              padding: const EdgeInsets.only(top: 12, bottom: 4),
              badges: const [UnverifiedTag(key: ValueKey('group-run-unverified'))],
              meta: [
                if (e.freq != null)
                  DetailMeta(
                      icon: Icons.autorenew,
                      text: describeRecurrence(e.freq, e.byday, l10n, locale)),
                DetailMeta(
                  icon: Icons.calendar_today,
                  text: e.hasLiveOccurrence
                      ? fmtEventDate(e.nextInstanceStart, locale)
                      : l10n.groupRunEnded,
                ),
                if (_hostName case final name?)
                  DetailMeta(
                    key: const ValueKey('group-run-host'),
                    icon: Icons.person_outline,
                    text: l10n.groupRunHostedBy(name),
                  ),
                if (e.row.distanceM case final d?)
                  DetailMeta(
                      icon: Icons.straighten, text: formatDistanceForPref(d)),
                if (e.row.paceTargetSec case final p? when p > 0)
                  DetailMeta(
                      icon: Icons.speed,
                      text: formatPaceForPref(p)),
              ],
              description: Text(
                l10n.groupRunPostedByRunner,
                key: const ValueKey('group-run-posted-by'),
                style: muted,
              ),
              cta: e.hasLiveOccurrence
                  ? HeroCta(
                      key: const ValueKey('group-run-going'),
                      label: l10n.groupRunImGoing,
                      icon: going ? Icons.check_circle : Icons.directions_run,
                      outlined: going || courseRunOffered,
                      busy: _rsvpBusy,
                      onPressed: _gone || !e.viewerRsvpKnown
                          ? null
                          : () => _toggleGoing(e),
                    )
                  : null,
              status: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (e.goingCount case final n?)
                    Text(
                      l10n.groupRunGoingCount(n),
                      key: const ValueKey('group-run-going-count'),
                      style: muted,
                    ),
                  if (!e.attendeeCountKnown || !e.viewerRsvpKnown)
                    AppErrorState.inline(
                      key: const ValueKey('group-run-going-unread'),
                      message: l10n.clubDetailGoingUnread,
                      onRetry: () => _rereadAnswers(e),
                    ),
                  if (!e.cancellationsKnown && e.hasLiveOccurrence && !_gone)
                    AppErrorState.inline(
                      key: const ValueKey('group-run-dates-unread'),
                      message: l10n.clubDetailCancellationsUnread,
                      onRetry: _load,
                    ),
                ],
              ),
            ),
            if (e.parkCourse case final course?) ...[
              const SizedBox(height: 8),
              EventParkCourseBlock(
                course: course,
                ownDistanceM: e.row.distanceM,
                onOpen: () => _open.openOnce(() => _openParkCourse(course)),
                onRun: courseRunOffered
                    ? () => loadEventParkCourseIntoRecorder(
                          context,
                          api: _client,
                          courseId: course.id,
                          busy: (v) {
                            if (mounted) setState(() => _loadingCourseRun = v);
                          },
                        )
                    : null,
                runBusy: _loadingCourseRun,
                times: _courseTimes,
                timesFailed: _courseTimesFailed,
                onRetryTimes: () => _loadCourseTimes(e),
                onOpenRun: (runId) => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    settings: ScreenName.publicRun.settings,
                    builder: (_) =>
                        PublicRunScreen(api: _client, runId: runId),
                  ),
                ),
              ),
            ],
            SectionHeader(label: l10n.groupRunPlaceLabel),
            if (e.row.meetLabel case final label?)
              Text(label,
                  key: const ValueKey('group-run-meet-label'),
                  style: theme.textTheme.bodyLarge),
            if (meetPoint != null) ...[
              const SizedBox(height: 4),
              Text(l10n.groupRunMeetPublicNote,
                  key: const ValueKey('group-run-meet-public'), style: muted),
              const SizedBox(height: 10),
              EventMeetPoint(
                  lat: meetPoint.lat,
                  lng: meetPoint.lng,
                  label: e.row.meetLabel),
            ],
          ],
        ),
      ),
    );
  }
}
