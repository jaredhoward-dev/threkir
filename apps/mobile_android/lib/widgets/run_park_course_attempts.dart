import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../activity_type_labels.dart';
import '../backend_timeout.dart';
import '../board_prompt.dart';
import '../course_time_status.dart';
import '../course_timing_note.dart';
import '../l10n/gen/app_localizations.dart';
import '../park_courses.dart' show RunParkCourseTime;
import '../preferences.dart' show UnitFormat, formatEffortTime;
import '../screens/park_courses_screen.dart';
import 'park_course_fix_dialogs.dart';
import 'single_flight.dart';
import 'top_banner.dart';
import '../screen_names.dart';

/// The owner's park courses on run detail that the run started but got no
/// time on, one card each saying which rule it missed and how far along it
/// got, opening the course. The same words as web run detail.
/// Nothing while loading, for a run with no attempt, or signed out; a failed
/// read leaves the section out, so run detail never depends on it.
///
/// Above them, the notes saying why a time the run did set is off the board
/// (issue #1455): an excluded or under-review time, or an `ok` time the
/// server says does not count, worded from [activityType] and [metadata].
class RunParkCourseAttempts extends StatefulWidget {
  final ApiClient api;
  final String runId;
  final DistanceUnit unit;

  /// The run's stored activity type (`metadata.activity_type`); null is a run.
  final String? activityType;

  /// The run's metadata, for `import_provenance`.
  final Map<String, dynamic>? metadata;

  /// When the run ended, for how long its course time can be called pending.
  final DateTime? endedAt;

  /// The clock, for tests.
  final DateTime Function() now;

  /// How often the reads are made again while the course time is pending.
  final Duration recheckInterval;

  /// Called when a later read finds a changed list of times, an unclaimed one
  /// on another course included, or an attempt, so the chips can read again.
  final VoidCallback? onCourseTimeLanded;

  /// Bumped by run detail when Add to board moved a time, so the standing
  /// notes read the times again.
  final int timesRefresh;

  /// Bumped by run detail when the times were read again after the runner
  /// linked the run to a route: the pass that settles them writes attempts too.
  final int linkRefresh;

  /// Saves the run under a new on-foot activity type (the run edit path);
  /// true when it was saved. Absent, the activity note offers no change.
  final Future<bool> Function(String activityType)? onChangeActivityType;

  /// The run's audience is Only me; false for any wider one and while it is
  /// unknown. With [onMakePublic] and [onDismissBoardPrompt] it is what lets
  /// the "Show this run on the board?" prompt show (`boardPromptTime`,
  /// issue #1588).
  final bool isPrivate;

  /// The owner answered "Not now" for this run on this device.
  final bool boardPromptDismissed;

  /// Opens the screen's own make-public confirm; absent, no prompt.
  final VoidCallback? onMakePublic;
  final VoidCallback? onDismissBoardPrompt;

  const RunParkCourseAttempts({
    super.key,
    required this.api,
    required this.runId,
    required this.unit,
    this.activityType,
    this.metadata,
    this.endedAt,
    this.now = DateTime.now,
    this.recheckInterval = kCourseTimeRecheckInterval,
    this.onCourseTimeLanded,
    this.timesRefresh = 0,
    this.linkRefresh = 0,
    this.onChangeActivityType,
    this.isPrivate = false,
    this.boardPromptDismissed = false,
    this.onMakePublic,
    this.onDismissBoardPrompt,
  });

  @override
  State<RunParkCourseAttempts> createState() => _RunParkCourseAttemptsState();
}

class _RunParkCourseAttemptsState extends State<RunParkCourseAttempts> {
  List<ParkCourseAttempt> _attempts = const [];
  List<RunParkCourseTime> _times = const [];
  bool? _serverScored;
  bool _timesRead = false;
  bool _attemptsRead = false;
  Timer? _recheckTimer;
  int _rechecks = 0;
  bool _recheckReading = false;
  final _opening = SingleFlight();
  final Set<String> _appealed = {};
  bool _changingActivity = false;
  late final AppLifecycleListener _lifecycle;
  Map<String, String?>? _stampsBefore;
  Timer? _rescoreTimer;
  bool _rescoreWatched = false;
  bool _rescoreReading = false;
  int _rescoreChecks = 0;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _recheckTimer?.cancel();
        _recheckTimer = null;
        _rescoreTimer?.cancel();
        _rescoreTimer = null;
      },
      onShow: () {
        if (_recheckOwed && _recheckTimer == null) unawaited(_recheck());
        if (!_rescorePending || _rescoreTimer != null) return;
        _startRescoreTimer();
        unawaited(_checkRescore());
      },
    );
    _readBoth();
  }

  @override
  void didUpdateWidget(RunParkCourseAttempts oldWidget) {
    super.didUpdateWidget(oldWidget);
    final afterLink = oldWidget.linkRefresh != widget.linkRefresh;
    if (afterLink) _load();
    if (afterLink || oldWidget.timesRefresh != widget.timesRefresh) {
      _loadTimes();
    }
    _syncRescoreWatch();
  }

  @override
  void dispose() {
    _recheckTimer?.cancel();
    _rescoreTimer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _readBoth() async {
    await _readAll();
    if (mounted) _scheduleRecheck();
  }

  /// The server's "scored" answer is read before the times and attempts it
  /// vouches for: read after them, it could say scored for an attempt that
  /// was written in between and is not on screen.
  Future<void> _readAll() async {
    await _loadScored();
    await Future.wait([_load(), _loadTimes()]);
  }

  /// L4: a failed read leaves the answer unknown, never "not scored". The
  /// times and attempts wait on this read, so it gives up early.
  Future<void> _loadScored() async {
    if (widget.api.userId == null) return;
    if (!courseTimeNeedsScoredRead(readCourseTiming(widget.metadata))) return;
    if (_serverScored == true) return;
    try {
      final scored = await widget.api
          .fetchRunParkCoursesScored(widget.runId)
          .timeout(kCourseScoredReadTimeout);
      if (!mounted) return;
      setState(() => _serverScored = scored);
    } catch (e) {
      debugPrint('run park courses scored read failed: $e');
    }
  }

  CourseTimeStatus get _courseTimeStatus => courseTimeStatus(
        timing: readCourseTiming(widget.metadata),
        read: _timesRead && _attemptsRead,
        scored: courseTimeTreatedAsScored(
          serverScored: _serverScored,
          endedAt: widget.endedAt,
          now: widget.now(),
        ),
        times: _times,
        attempts: _attempts.length,
      );

  bool get _inBackground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused;
  }

  bool get _recheckOwed =>
      !_recheckReading &&
      _rechecks < kCourseTimeRecheckCap &&
      _courseTimeStatus == CourseTimeStatus.pending;

  /// One read later while the line says pending: never more than
  /// [kCourseTimeRecheckCap], none once it stops being pending, none in the
  /// background (the return reads at once), none after dispose. L4: a failure
  /// here only ends the rechecks.
  void _scheduleRecheck() {
    try {
      _recheckTimer?.cancel();
      _recheckTimer = null;
      if (_inBackground || !_recheckOwed) return;
      _recheckTimer = Timer(widget.recheckInterval, _recheck);
    } catch (e) {
      debugPrint('run course time recheck not scheduled: $e');
    }
  }

  /// What the last read listed. An unclaimed time leaves the line pending, so
  /// a later read reports only a change, not that there is a time at all.
  String get _timesShown =>
      [for (final t in _times) '${t.effortId}:${t.state}'].join(',');

  Future<void> _recheck() async {
    _recheckTimer = null;
    if (!mounted) return;
    _rechecks++;
    _recheckReading = true;
    final before = _timesShown;
    try {
      await _readAll();
      if (!mounted) return;
      if (_timesShown != before || _attempts.isNotEmpty) {
        widget.onCourseTimeLanded?.call();
      }
    } catch (e) {
      debugPrint('run course time recheck failed: $e');
    } finally {
      _recheckReading = false;
    }
    if (mounted) _scheduleRecheck();
  }

  bool get _rechecking => parkCourseTimesRechecking(
        _times,
        widget.metadata,
        widget.activityType,
      );

  bool get _rescorePending =>
      _rescoreWatched && _rechecking && _rescoreChecks < kCourseTimeRecheckCap;

  /// The run note says the times are being checked again: look for the
  /// re-score on the pending line's cadence, once per time the note shows.
  void _syncRescoreWatch() {
    if (!_rechecking) {
      _rescoreTimer?.cancel();
      _rescoreTimer = null;
      _rescoreWatched = false;
      return;
    }
    if (_rescoreWatched) return;
    _rescoreWatched = true;
    _rescoreChecks = 0;
    if (_inBackground) return;
    _startRescoreTimer();
  }

  void _startRescoreTimer() {
    _rescoreTimer = Timer.periodic(
      widget.recheckInterval,
      (_) => unawaited(_checkRescore()),
    );
  }

  Future<Map<String, String?>?> _readStamps() async {
    try {
      return await widget.api
          .fetchRunEffortStamps(widget.runId)
          .timeout(kBackendLoadTimeout);
    } catch (e) {
      debugPrint('run effort stamps read failed: $e');
      return null;
    }
  }

  /// Reads the times again once the re-score has written them, or at
  /// [kCourseTimeRecheckCap], when they show what reopening the run would. A
  /// times read that fails before the cap leaves the next check to try again.
  Future<void> _checkRescore() async {
    if (_rescoreReading || !_rescorePending) return;
    _rescoreReading = true;
    var done = ++_rescoreChecks >= kCourseTimeRecheckCap;
    try {
      final now = await _readStamps();
      final before = _stampsBefore;
      if (before == null) {
        _stampsBefore = now;
      } else if (now != null && courseStampsChanged(before, now)) {
        done = await widget.api
                .fetchRunParkCoursesScored(widget.runId)
                .timeout(kCourseScoredReadTimeout) ||
            done;
      }
      if (!done || !mounted || !_rescoreWatched) return;
      final (_, landed) = await (_load(), _loadTimes()).wait;
      if (!mounted) return;
      if (!landed && _rescoreChecks < kCourseTimeRecheckCap) return;
      _rescoreTimer?.cancel();
      _rescoreTimer = null;
      _rescoreChecks = kCourseTimeRecheckCap;
      widget.onCourseTimeLanded?.call();
    } catch (e) {
      debugPrint('run course re-score check failed: $e');
    } finally {
      _rescoreReading = false;
    }
  }

  /// True when the read landed.
  Future<bool> _loadTimes() async {
    if (widget.api.userId == null) return false;
    try {
      final rows = await widget.api
          .fetchRunParkCourseTimes(widget.runId)
          .timeout(kBackendLoadTimeout);
      if (!mounted) return false;
      setState(() {
        _times = [for (final r in rows) RunParkCourseTime.fromRow(r)];
        _timesRead = true;
      });
      _syncRescoreWatch();
      return true;
    } catch (e) {
      debugPrint('run park course attempts: times read failed: $e');
      return false;
    }
  }

  Future<void> _load() async {
    if (widget.api.userId == null) return;
    try {
      final rows = await widget.api
          .fetchParkCourseAttempts(widget.runId)
          .timeout(kBackendLoadTimeout);
      if (!mounted) return;
      setState(() {
        _attempts = rows;
        _attemptsRead = true;
      });
    } catch (e) {
      debugPrint('run park course attempts: read failed: $e');
    }
  }

  Future<void> _open(ParkCourseAttempt a) => _opening.openOnce(() async {
    try {
      final found = await widget.api
          .fetchParkCourseBySlugs(a.parkSlug, a.courseSlug)
          .timeout(kBackendLoadTimeout);
      if (!mounted) return;
      if (found == null) {
        showTopBanner(
          context,
          AppLocalizations.of(context).runDetailParkCourseOpenFailed,
        );
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: ScreenName.parkCourse.settings,
          builder: (_) => ParkCourseScreen(
            api: widget.api,
            listing: found.park,
            course: found.course,
          ),
        ),
      );
    } catch (e) {
      debugPrint('run park course attempts: open failed: $e');
      if (!mounted) return;
      showTopBanner(
        context,
        AppLocalizations.of(context).runDetailParkCourseOpenFailed,
      );
    }
  });

  Future<void> _appeal(StandingAction action) async {
    final effortId = action.effortId;
    if (effortId == null) return;
    final sent = await showParkCourseAppealDialog(
      context,
      label: action.label ?? '',
      submit: (note) =>
          widget.api.appealSegmentEffort(effortId: effortId, notes: note),
    );
    if (!sent || !mounted) return;
    setState(() => _appealed.add(effortId));
    showTopBanner(
      context,
      AppLocalizations.of(context).runDetailParkCourseAppealSent,
    );
  }

  Future<void> _changeActivity() async {
    final change = widget.onChangeActivityType;
    if (change == null || _changingActivity) return;
    unawaited(_readStamps().then((stamps) => _stampsBefore = stamps));
    final to = await showParkCourseActivityDialog(context);
    if (to == null || !mounted) return;
    setState(() => _changingActivity = true);
    bool saved;
    try {
      saved = await change(to);
    } catch (e) {
      debugPrint('run park course attempts: activity change failed: $e');
      saved = false;
    }
    if (!mounted) return;
    setState(() => _changingActivity = false);
    final l10n = AppLocalizations.of(context);
    showTopBanner(
      context,
      saved
          ? l10n.runDetailParkCourseActivitySaved
          : l10n.runDetailParkCourseActivityFailed,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cards = _cards(l10n);
    final line = _courseTimeLine(l10n);
    final prompt = _boardPrompt(l10n);
    if (line == null && prompt == null) return cards;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (line != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppInsets.gutter,
              AppSpace.sm,
              AppInsets.gutter,
              0,
            ),
            child: Text(
              line,
              key: const Key('run-course-time-line'),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ),
        if (prompt != null) prompt,
        cards,
      ],
    );
  }

  /// L4: the prompt is additive, so a failure leaves it out and nothing else.
  Widget? _boardPrompt(AppLocalizations l10n) {
    final makePublic = widget.onMakePublic;
    final dismiss = widget.onDismissBoardPrompt;
    if (makePublic == null || dismiss == null) return null;
    try {
      final time = boardPromptTime(
        owner: widget.api.userId != null,
        isPrivate: widget.isPrivate,
        dismissed: widget.boardPromptDismissed,
        times: _times,
      );
      if (time == null) return null;
      return BoardPromptCard(
        body: l10n.runDetailBoardPromptBody(
          time.courseName,
          formatEffortTime(time.timeSeconds.toDouble()),
        ),
        onMakePublic: makePublic,
        onDismiss: dismiss,
      );
    } catch (e) {
      debugPrint('run board prompt failed: $e');
      return null;
    }
  }

  /// L4: the line is additive, so a failure leaves it out and nothing else.
  String? _courseTimeLine(AppLocalizations l10n) {
    try {
      return courseTimeLine(_courseTimeStatus, l10n);
    } catch (e) {
      debugPrint('run course time line failed: $e');
      return null;
    }
  }

  Widget _cards(AppLocalizations l10n) {
    return ParkCourseAttemptCards(
      attempts: _attempts,
      notes: parkCourseStandingNotes(
        l10n,
        _times,
        widget.metadata,
        widget.activityType,
        activityTypeLabelFor(l10n, widget.activityType),
      ),
      unit: widget.unit,
      onOpen: _open,
      appealed: _appealed,
      onAppeal: widget.api.userId == null ? null : _appeal,
      onActivity: widget.onChangeActivityType == null || _changingActivity
          ? null
          : _changeActivity,
    );
  }
}

/// "Show this run on the board?": the sentence naming the course time and
/// what making the run public does, Make public (the screen's own confirm)
/// and Not now. The same words as web run detail.
class BoardPromptCard extends StatelessWidget {
  final String body;
  final VoidCallback onMakePublic;
  final VoidCallback onDismiss;

  const BoardPromptCard({
    super.key,
    required this.body,
    required this.onMakePublic,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return ListCard(
      key: const Key('run-board-prompt'),
      margin: const EdgeInsets.fromLTRB(
        AppInsets.gutter,
        AppSpace.sm,
        AppInsets.gutter,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              l10n.runDetailBoardPromptTitle,
              style: theme.textTheme.titleSmall,
            ),
          ),
          const SizedBox(height: AppSpace.xs),
          Text(body, style: theme.textTheme.bodyLarge),
          const SizedBox(height: AppSpace.sm),
          Wrap(
            spacing: AppSpace.sm,
            runSpacing: AppSpace.xs,
            children: [
              FilledButton(
                key: const Key('run-board-prompt-make-public'),
                onPressed: onMakePublic,
                child: Text(l10n.runDetailMakePublic),
              ),
              TextButton(
                key: const Key('run-board-prompt-dismiss'),
                onPressed: onDismiss,
                child: Text(l10n.runDetailBoardPromptNotNow),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One card per attempt: the sentence saying why there is no time, then a bar
/// of how far along the course the run got with "2.10 km of 5.00 km" under
/// it. The reason is always words, never a colour.
class ParkCourseAttemptCards extends StatelessWidget {
  final List<ParkCourseAttempt> attempts;
  final List<StandingNote> notes;
  final DistanceUnit unit;
  final void Function(ParkCourseAttempt attempt) onOpen;

  /// Efforts the runner asked for a review of on this screen.
  final Set<String> appealed;

  /// The notes' self-fixes (decisions § 2635); absent, a note offers nothing.
  final void Function(StandingAction action)? onAppeal;
  final VoidCallback? onActivity;

  const ParkCourseAttemptCards({
    super.key,
    required this.attempts,
    this.notes = const [],
    required this.unit,
    required this.onOpen,
    this.appealed = const {},
    this.onAppeal,
    this.onActivity,
  });

  @override
  Widget build(BuildContext context) {
    if (attempts.isEmpty && notes.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (notes.isNotEmpty)
          _StandingNotes(
            notes: notes,
            appealed: appealed,
            onAppeal: onAppeal,
            onActivity: onActivity,
          ),
        if (attempts.isNotEmpty) _attemptCards(context),
      ],
    );
  }

  Widget _attemptCards(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // semantics-children: a group name, read once before the cards inside it
    return Semantics(
      container: true,
      label: l10n.runDetailParkCourseAttempts,
      child: Column(
        key: const Key('run-park-course-attempts'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final a in attempts)
            ListCard(
              key: Key('run-park-course-attempt-${a.parkCourseId}'),
              margin: const EdgeInsets.fromLTRB(
                AppInsets.gutter,
                AppSpace.sm,
                AppInsets.gutter,
                0,
              ),
              onTap: () => onOpen(a),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    parkCourseAttemptText(l10n, a, unit),
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: AppSpace.sm),
                  _ProgressLine(attempt: a, unit: unit),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// One card per note saying why a time the run set is off the board, with
/// the fix it offers: ask for a review, or change the activity type.
class _StandingNotes extends StatelessWidget {
  final List<StandingNote> notes;
  final Set<String> appealed;
  final void Function(StandingAction action)? onAppeal;
  final VoidCallback? onActivity;

  const _StandingNotes({
    required this.notes,
    required this.appealed,
    this.onAppeal,
    this.onActivity,
  });

  Widget? _fix(AppLocalizations l10n, ThemeData theme, StandingNote n) {
    final action = n.action;
    if (action == null) return null;
    switch (action.kind) {
      case StandingActionKind.appeal:
        final appeal = onAppeal;
        if (appeal == null) return null;
        final muted = theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        );
        switch (appealView(n, appealed)) {
          case AppealView.reviewed:
            return Text(
              l10n.runDetailParkCourseAppealReviewed,
              key: Key('run-park-course-appeal-reviewed-${n.id}'),
              style: muted,
            );
          case AppealView.requested:
            return Text(
              l10n.runDetailParkCourseAppealRequested,
              key: Key('run-park-course-appeal-requested-${n.id}'),
              style: muted,
            );
          case AppealView.ask:
            break;
        }
        return OutlinedButton(
          key: Key('run-park-course-appeal-${n.id}'),
          onPressed: () => appeal(action),
          child: Text(l10n.runDetailParkCourseAppealAction),
        );
      case StandingActionKind.activity:
        if (onActivity == null) return null;
        return OutlinedButton(
          key: const Key('run-park-course-activity'),
          onPressed: onActivity,
          child: Text(l10n.runDetailParkCourseActivityAction),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // semantics-children: a group name, read once before the notes inside it
    return Semantics(
      container: true,
      label: l10n.runDetailParkCourseStanding,
      child: Column(
        key: const Key('run-park-course-standing'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final n in notes)
            ListCard(
              key: Key('run-park-course-standing-${n.id}'),
              margin: const EdgeInsets.fromLTRB(
                AppInsets.gutter,
                AppSpace.sm,
                AppInsets.gutter,
                0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(n.text, style: theme.textTheme.bodyLarge),
                  if (_fix(l10n, theme, n) case final fix?) ...[
                    const SizedBox(height: AppSpace.sm),
                    fix,
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ProgressLine extends StatelessWidget {
  final ParkCourseAttempt attempt;
  final DistanceUnit unit;

  const _ProgressLine({required this.attempt, required this.unit});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final text = parkCourseAttemptProgressText(l10n, attempt, unit);
    return Semantics(
      container: true,
      label: l10n.runDetailParkCourseAttemptProgressLabel,
      value: text,
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ProgressBar(value: parkCourseAttemptFraction(attempt)),
            const SizedBox(height: AppSpace.xs),
            Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// How far along the course the run got, 0..1.
double parkCourseAttemptFraction(ParkCourseAttempt a) =>
    a.courseM <= 0 ? 0 : (a.progressM / a.courseM).clamp(0.0, 1.0);

/// "2.10 km of 5.00 km" in the runner's unit.
String parkCourseAttemptProgressText(
  AppLocalizations l10n,
  ParkCourseAttempt a,
  DistanceUnit unit,
) => l10n.runDetailParkCourseAttemptProgress(
  UnitFormat.shortDistance(a.progressM.toDouble(), unit),
  UnitFormat.shortDistance(a.courseM.toDouble(), unit),
);

/// The one sentence saying why [a] got no time and what to do next time.
String parkCourseAttemptText(
  AppLocalizations l10n,
  ParkCourseAttempt a,
  DistanceUnit unit,
) {
  switch (a.outcome) {
    case ParkCourseAttemptOutcome.stoppedShort:
      return l10n.runDetailParkCourseAttemptStoppedShort(
        a.courseName,
        UnitFormat.shortDistance(a.progressM.toDouble(), unit),
        UnitFormat.shortDistance(a.courseM.toDouble(), unit),
      );
    case ParkCourseAttemptOutcome.skippedCheckpoint:
      return l10n.runDetailParkCourseAttemptSkippedCheckpoint(
        a.courseName,
        a.missedCheckpoint ?? 1,
        a.checkpointCount,
      );
    case ParkCourseAttemptOutcome.offCourse:
      return l10n.runDetailParkCourseAttemptOffCourse(a.courseName);
    case ParkCourseAttemptOutcome.gpsGap:
      return l10n.runDetailParkCourseAttemptGpsGap(a.courseName);
    case ParkCourseAttemptOutcome.wrongDirection:
      return l10n.runDetailParkCourseAttemptWrongDirection(a.courseName);
    case ParkCourseAttemptOutcome.mockedLocation:
      return l10n.runDetailParkCourseAttemptMockedLocation(a.courseName);
  }
}

/// Why the run-level rule leaves an `ok` time off the boards (issue #1455).
enum RunBoardBlock { activity, manual, trainer, flagged, imported }

/// Words the server's "does not count" for an `ok` time: a provenance other
/// than absent or `recorded` names its own reason (decisions § 2623), and
/// otherwise the activity type (§ 2617) is the one left. Whether it counts
/// comes from `run_park_course_times.counts_on_boards` (§ 2629), so the rule
/// itself lives only in SQL. Mirrors `runBoardBlock` in
/// `apps/web/src/lib/parks/park_course_standing.ts`.
RunBoardBlock runBoardBlock(Map<String, dynamic>? metadata) {
  final raw = metadata?[MetadataKeys.importProvenance];
  if (raw == null || raw == 'recorded') return RunBoardBlock.activity;
  return switch (raw) {
    'manual' => RunBoardBlock.manual,
    'trainer' => RunBoardBlock.trainer,
    'flagged' => RunBoardBlock.flagged,
    _ => RunBoardBlock.imported,
  };
}

/// The activity types the boards count, as `private.is_on_foot_activity`
/// lists them (decisions § 2617); `scripts/check_shared_constants.mjs` holds
/// this copy to the SQL. The activity self-fix offers these and nothing else.
/// Mirrors `ON_FOOT_ACTIVITY_TYPES` in
/// `apps/web/src/lib/parks/park_course_standing.ts`.
const List<String> kOnFootActivityTypes = ['run', 'walk', 'hike', 'stroller'];

/// Whether the boards count [activityType]; a missing one is a run.
bool isOnFootActivity(String? activityType) =>
    kOnFootActivityTypes.contains(activityType ?? 'run');

enum StandingActionKind { appeal, activity }

/// What a note offers the runner (decisions § 2635): ask for a review of an
/// excluded or under-review time ([effortId], [label] naming it), or change
/// the run's activity type.
class StandingAction {
  final StandingActionKind kind;
  final String? effortId;
  final String? label;
  const StandingAction.appeal(String this.effortId, String this.label)
    : kind = StandingActionKind.appeal;
  const StandingAction.activity()
    : kind = StandingActionKind.activity,
      effortId = null,
      label = null;
}

/// One note on run detail: the effort id (or `run`), its sentence, and the
/// fix it offers.
class StandingNote {
  final String id;
  final String text;
  final StandingAction? action;

  /// Where the runner's appeal on this time stands (decisions § 2669):
  /// `pending`, `reviewed`, or null.
  final String? appealStatus;
  const StandingNote(this.id, this.text, {this.action, this.appealStatus});
}

/// What an appeal note shows: the button, "Review requested" (waiting on the
/// server, or sent on this screen), or "Reviewed" (a person kept it off, and
/// the note's text carries their reason). Mirrors `appealView` in
/// `apps/web/src/lib/parks/park_course_standing.ts`.
enum AppealView { ask, requested, reviewed }

AppealView appealView(StandingNote note, Set<String> sentHere) {
  if (note.appealStatus == 'reviewed') return AppealView.reviewed;
  if (note.appealStatus == 'pending' || sentHere.contains(note.id)) {
    return AppealView.requested;
  }
  return AppealView.ask;
}

/// Whether the run note says the times are being checked again: an `ok` time
/// read as not counting, with nothing against the run but an activity type
/// that is already on foot. Mirrors `parkCourseTimesRechecking` in
/// `apps/web/src/lib/parks/park_course_standing.ts`.
bool parkCourseTimesRechecking(
  List<RunParkCourseTime> times,
  Map<String, dynamic>? metadata,
  String? activityType,
) =>
    times.any((t) => t.state == 'ok' && !t.countsOnBoards) &&
    runBoardBlock(metadata) == RunBoardBlock.activity &&
    isOnFootActivity(activityType);

/// One note per excluded or under-review time, with the reason the decider
/// wrote and an appeal, then one for the whole run when an `ok` time does not
/// count. A state this build does not know is left out. The run note offers
/// the activity change only when the activity type is what blocks it; a run
/// already on foot means the server's read predates a change just made, so
/// it says the times are being checked again and offers nothing. Mirrors
/// `parkCourseStandingNotes` in
/// `apps/web/src/lib/parks/park_course_standing.ts`.
List<StandingNote> parkCourseStandingNotes(
  AppLocalizations l10n,
  List<RunParkCourseTime> times,
  Map<String, dynamic>? metadata,
  String? activityType,
  String activityLabel,
) {
  final out = <StandingNote>[];
  var runBlocked = false;
  for (final t in times) {
    if (t.state == 'ok') {
      if (!t.countsOnBoards) runBlocked = true;
      continue;
    }
    final time = formatEffortTime(t.timeSeconds.toDouble());
    final reason = t.stateReason?.trim() ?? '';
    final String? text = switch (t.state) {
      'excluded' => reason.isEmpty
          ? l10n.runDetailParkCourseExcludedNoReason(t.courseName, time)
          : l10n.runDetailParkCourseExcluded(t.courseName, time, reason),
      'under_review' => reason.isEmpty
          ? l10n.runDetailParkCourseUnderReviewNoReason(t.courseName, time)
          : l10n.runDetailParkCourseUnderReview(t.courseName, time, reason),
      _ => null,
    };
    if (text != null) {
      out.add(
        StandingNote(
          t.effortId,
          text,
          action: StandingAction.appeal(t.effortId, '${t.courseName} · $time'),
          appealStatus: t.appealStatus,
        ),
      );
    }
  }
  if (runBlocked) {
    final block = runBoardBlock(metadata);
    if (parkCourseTimesRechecking(times, metadata, activityType)) {
      out.add(StandingNote('run', l10n.runDetailParkCourseRechecking));
    } else {
      out.add(
        StandingNote(
          'run',
          switch (block) {
            RunBoardBlock.activity =>
              l10n.runDetailParkCourseOffBoardActivity(activityLabel),
            RunBoardBlock.manual => l10n.runDetailParkCourseOffBoardManual,
            RunBoardBlock.trainer => l10n.runDetailParkCourseOffBoardTrainer,
            RunBoardBlock.flagged => l10n.runDetailParkCourseOffBoardFlagged,
            RunBoardBlock.imported => l10n.runDetailParkCourseOffBoardImported,
          },
          action: block == RunBoardBlock.activity
              ? const StandingAction.activity()
              : null,
        ),
      );
    }
  }
  return out;
}
