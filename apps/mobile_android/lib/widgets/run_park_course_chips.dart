import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:ui_kit/ui_kit.dart' show AppInsets;

import '../backend_timeout.dart';
import '../course_timing_note.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../park_courses.dart' show BoardPeriod, RunParkCourseTime;
import '../preferences.dart' show formatEffortTime;
import '../screens/park_course_board_screen.dart';
import 'single_flight.dart';
import 'top_banner.dart';
import '../screen_names.dart';

/// The owner's park course chips on run detail: one per park course the run
/// completed, with the time and its places on that month's and that season's
/// fastest boards, each opening that month's board. Mirrors web `RunParkCourseChips.svelte`. Nothing
/// while loading or when the run completed no course; a failed read is a quiet
/// line with Retry, so run detail never depends on it.
///
/// A time the run did not choose its course for (`unclaimed`, issue #1661) is
/// no chip: it is a line, "You also ran <course> in <time>", with Add to
/// board. Leaving it keeps the time off every board.
class RunParkCourseChips extends StatefulWidget {
  final ApiClient api;
  final String runId;

  /// Bumped by run detail when a later read found a course time, so the
  /// chips read again.
  final int refresh;

  /// Called after Add to board moved a time, so the standing notes beside
  /// this widget can read again.
  final VoidCallback? onClaimed;

  /// Bumped by run detail when the runner linked the run to a route, which
  /// can put one of its times on the board (decisions § 3498).
  final int routeLinks;

  /// Called after each read that follows a link, so what run detail shows
  /// beside the times can read again.
  final VoidCallback? onLinkCheck;

  /// How often the reads are made again while the server has still to score
  /// a run that was just linked.
  final Duration recheckInterval;

  const RunParkCourseChips({
    super.key,
    required this.api,
    required this.runId,
    this.refresh = 0,
    this.onClaimed,
    this.routeLinks = 0,
    this.onLinkCheck,
    this.recheckInterval = kCourseTimeRecheckInterval,
  });

  @override
  State<RunParkCourseChips> createState() => _RunParkCourseChipsState();
}

class _RunParkCourseChipsState extends State<RunParkCourseChips> {
  List<RunParkCourseTime> _times = const [];
  bool _loading = true;
  bool _failed = false;
  final _opening = SingleFlight();
  String? _claiming;
  final Map<String, String> _claimErrors = {};
  int _latestLoad = 0;
  CourseLinkCheck _linkCheck = CourseLinkCheck.settled;
  int _linkChecks = 0;
  int _linkPass = 0;
  bool _linkReading = false;
  Timer? _linkTimer;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _linkTimer?.cancel();
        _linkTimer = null;
      },
      onShow: () {
        if (_linkCheck != CourseLinkCheck.checking) return;
        if (_linkReading || _linkTimer != null) return;
        unawaited(_checkLink(_linkPass));
      },
    );
    _load();
    // The page is a lazy list: these can be built only after the link.
    if (widget.routeLinks > 0) _startLinkCheck();
  }

  @override
  void dispose() {
    _linkTimer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(RunParkCourseChips oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refresh != widget.refresh) _load();
    if (oldWidget.routeLinks != widget.routeLinks) _startLinkCheck();
  }

  /// The times read before the link may still offer Add to board on one the
  /// link has put there, so none is offered until a read is known to follow
  /// it.
  void _startLinkCheck() {
    _linkTimer?.cancel();
    _linkTimer = null;
    _linkCheck = CourseLinkCheck.checking;
    _linkChecks = 0;
    unawaited(_checkLink(++_linkPass));
  }

  Future<void> _checkLink(int pass) async {
    _linkTimer = null;
    _linkReading = true;
    var scored = false;
    try {
      scored = await widget.api
          .fetchRunParkCoursesScored(widget.runId)
          .timeout(kCourseScoredReadTimeout);
    } catch (e) {
      debugPrint('run park courses scored read failed after a link: $e');
    }
    if (!mounted || pass != _linkPass) return;
    final timesRead = await _load(quiet: true);
    if (!mounted || pass != _linkPass) return;
    _linkReading = false;
    setState(() {
      _linkCheck = courseLinkCheckAfter(
        scored: scored,
        timesRead: timesRead,
        checks: ++_linkChecks,
      );
    });
    widget.onLinkCheck?.call();
    if (_linkCheck != CourseLinkCheck.checking || _inBackground) return;
    _linkTimer = Timer(widget.recheckInterval, () => _checkLink(pass));
  }

  bool get _inBackground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused;
  }

  /// [quiet] keeps what is on screen until the read answers, so the line a
  /// claim just moved does not blink out and back. True when this read is the
  /// one on screen.
  Future<bool> _load({bool quiet = false}) async {
    if (widget.api.userId == null) {
      setState(() => _loading = false);
      return false;
    }
    final seq = ++_latestLoad;
    if (!quiet) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    try {
      final rows = await widget.api
          .fetchRunParkCourseTimes(widget.runId)
          .timeout(kBackendLoadTimeout);
      if (!mounted || seq != _latestLoad) return false;
      setState(() {
        _times = [for (final r in rows) RunParkCourseTime.fromRow(r)];
        _loading = false;
        _failed = false;
      });
      return true;
    } catch (e) {
      debugPrint('run park course chips: read failed: $e');
      if (!mounted || seq != _latestLoad) return false;
      if (quiet && !_loading) return false;
      setState(() {
        _failed = true;
        _loading = false;
      });
      return false;
    }
  }

  Future<void> _claim(RunParkCourseTime t) async {
    if (_claiming != null || _linkCheck != CourseLinkCheck.settled) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _claiming = t.effortId;
      _claimErrors.remove(t.effortId);
    });
    final (:state, :error, :reread) =
        await claimCourseTime(widget.api, l10n, t.effortId);
    if (!mounted) return;
    if (error != null) setState(() => _claimErrors[t.effortId] = error);
    if (reread) await _load(quiet: true);
    if (!mounted) return;
    setState(() => _claiming = null);
    if (state == null) return;
    widget.onClaimed?.call();
    showTopBanner(
      context,
      claimedCourseBanner(l10n, state, t, _times, t.courseName),
    );
  }

  Future<void> _open(RunParkCourseTime t) => _opening.openOnce(() async {
    try {
      final found = await widget.api
          .fetchParkCourseBySlugs(t.parkSlug, t.courseSlug)
          .timeout(kBackendLoadTimeout);
      if (!mounted) return;
      if (found == null) {
        showTopBanner(
            context, AppLocalizations.of(context).runDetailParkCourseOpenFailed);
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute<void>(
        settings: ScreenName.parkCourseBoard.settings,
        builder: (_) => ParkCourseBoardScreen(
          api: widget.api,
          listing: found.park,
          course: found.course,
          initialPeriod: BoardPeriod.month(t.season, t.month),
        ),
      ));
    } catch (e) {
      debugPrint('run park course chips: open failed: $e');
      if (!mounted) return;
      showTopBanner(
          context, AppLocalizations.of(context).runDetailParkCourseOpenFailed);
    }
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    if (_loading) return const SizedBox.shrink();
    if (_failed) {
      return Padding(
        key: const Key('run-park-courses-error'),
        padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 8, 12, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(
                l10n.runDetailParkCoursesLoadFailed,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            TextButton(onPressed: _load, child: Text(l10n.parksRetry)),
          ],
        ),
      );
    }
    if (_times.isEmpty) return const SizedBox.shrink();
    final onBoard = [for (final t in _times) if (!t.unclaimed) t];
    final unclaimed = [for (final t in _times) if (t.unclaimed) t];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onBoard.isNotEmpty) _chips(l10n, theme, onBoard),
        for (final t in unclaimed) _claimLine(l10n, theme, t),
      ],
    );
  }

  Widget _claimLine(AppLocalizations l10n, ThemeData theme, RunParkCourseTime t) {
    final linkNote = switch (_linkCheck) {
      CourseLinkCheck.settled => null,
      CourseLinkCheck.checking => l10n.courseClaimChecking,
      CourseLinkCheck.slow => l10n.courseClaimCheckSlow,
    };
    return Padding(
      key: Key('run-park-course-claim-${t.effortId}'),
      padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 8, 12, 0),
      child: CourseClaimLine(
        courseName: t.courseShortName ?? t.courseName,
        time: formatEffortTime(t.timeSeconds.toDouble()),
        busy: _claiming == t.effortId,
        onAdd: _claiming != null ? null : () => _claim(t),
        showAdd: linkNote == null,
        standing: linkNote,
        note: linkNote == null ? l10n.courseClaimPrivateNote : null,
        error: linkNote == null ? _claimErrors[t.effortId] : null,
        errorKey: Key('run-park-course-claim-error-${t.effortId}'),
      ),
    );
  }

  Widget _chips(
    AppLocalizations l10n,
    ThemeData theme,
    List<RunParkCourseTime> times,
  ) {
    // semantics-children: a group name, read once before the controls inside it
    return Semantics(
      container: true,
      label: l10n.runDetailParkCourses,
      child: Padding(
        key: const Key('run-park-courses'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in times)
              ActionChip(
                key: Key('run-park-course-${t.effortId}'),
                avatar: Icon(Icons.park_outlined,
                    size: 18, color: theme.colorScheme.primary),
                label: Text(
                  [
                    t.courseShortName ?? t.courseName,
                    formatEffortTime(t.timeSeconds.toDouble()),
                    ?parkCourseRankText(
                      l10n,
                      t,
                      localeToTag(Localizations.localeOf(context)),
                    ),
                  ].join(' · '),
                  overflow: TextOverflow.ellipsis,
                ),
                onPressed: () => _open(t),
              ),
          ],
        ),
      ),
    );
  }
}

/// Add to board for one of the caller's own unclaimed times: the state the
/// server left it in, or the sentence to show when it did not go through.
/// [reread] is false when the time is certainly still unclaimed.
Future<({String? state, String? error, bool reread})> claimCourseTime(
  ApiClient api,
  AppLocalizations l10n,
  String effortId,
) async {
  try {
    final state =
        await api.claimParkCourseEffort(effortId).timeout(kBackendLoadTimeout);
    return (state: state, error: null, reread: true);
  } on PostgrestException catch (e) {
    debugPrint('course claim refused: ${e.code}');
    return (
      state: null,
      error: switch (e.code) {
        '55000' => l10n.courseClaimClosed,
        'P0002' => l10n.courseClaimRefused,
        _ => l10n.courseClaimFailed,
      },
      reread: e.code == 'P0002',
    );
  } catch (e) {
    debugPrint('course claim failed: $e');
    return (state: null, error: l10n.courseClaimFailed, reread: false);
  }
}

/// The banner after Add to board, by the state the claim left the time in and
/// whether the run lets it count. The banner is a live region, so it is also
/// what a screen reader hears.
String courseClaimBanner(
  AppLocalizations l10n,
  String state,
  String courseName,
  String time, {
  bool counts = true,
}) =>
    switch (state) {
      'under_review' =>
        l10n.runDetailParkCourseUnderReviewNoReason(courseName, time),
      'excluded' => l10n.runDetailParkCourseExcludedNoReason(courseName, time),
      _ => counts
          ? l10n.courseClaimAdded(courseName)
          : l10n.courseClaimAddedOffBoard(courseName),
    };

/// [courseClaimBanner] for a time just [claimed], worded from [times], the
/// run's times as read after the claim: "on the board" is true only of one
/// the run-level rule lets count. Times a failed read left as they were
/// still hold it unclaimed, so the claim's own answer, [state], stands.
String claimedCourseBanner(
  AppLocalizations l10n,
  String state,
  RunParkCourseTime claimed,
  List<RunParkCourseTime> times,
  String courseName,
) {
  final after =
      times.where((time) => time.effortId == claimed.effortId).firstOrNull;
  final unread = after != null && after.unclaimed;
  return courseClaimBanner(
    l10n,
    unread ? state : after?.state ?? 'ok',
    courseName,
    formatEffortTime(claimed.timeSeconds.toDouble()),
    counts: unread || (after?.countsOnBoards ?? false),
  );
}

/// "You also ran <course> in <time>" with Add to board (issue #1661), on run
/// detail and on the finished-run summary. A null [onAdd] disables the
/// button; [showAdd] false leaves it out.
class CourseClaimLine extends StatelessWidget {
  const CourseClaimLine({
    super.key,
    required this.courseName,
    required this.time,
    required this.onAdd,
    this.busy = false,
    this.showAdd = true,
    this.stacked = false,
    this.standing,
    this.note,
    this.error,
    this.errorKey,
  });

  final String courseName;
  final String time;
  final VoidCallback? onAdd;
  final bool busy;
  final bool showAdd;

  /// The button under the sentence at full width, for a narrow centred
  /// column at large text. Otherwise beside it where both fit on one line,
  /// and under it where they do not: the label is long in most languages.
  final bool stacked;

  /// Where the time stands, in place of "Not on the board".
  final String? standing;

  /// What the time does not count for until it is added, under where it
  /// stands.
  final String? note;
  final String? error;
  final Key? errorKey;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final align = stacked ? TextAlign.center : TextAlign.start;
    final line = Text(
      l10n.courseClaimLine(courseName, time),
      style: theme.textTheme.bodyMedium,
      textAlign: align,
    );
    final add = OutlinedButton(
      onPressed: onAdd,
      child: busy
          ? SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                semanticsLabel: l10n.courseClaimAdding,
              ),
            )
          : Text(l10n.courseClaimAdd, textAlign: TextAlign.center),
    );
    return Column(
      crossAxisAlignment:
          stacked ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
      children: [
        if (stacked)
          line
        else
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [line, if (showAdd) add],
          ),
        Text(
          standing ?? l10n.courseClaimNotOnBoard,
          textAlign: align,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (note != null && error == null)
          Text(
            note!,
            textAlign: align,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        if (error != null)
          Semantics(
            liveRegion: true,
            child: Text(
              error!,
              key: errorKey,
              textAlign: align,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        if (stacked && showAdd) ...[const SizedBox(height: 8), add],
      ],
    );
  }
}

/// "#2 in November, #9 in 2026": a park course time's place on its month's
/// board where the park is, then on its season's, each when it holds one;
/// null when it holds neither, and for a time in any state but `ok`, one this
/// build does not know included (decisions § 3498). Mirrors web
/// `RunParkCourseChips.rank`.
String? parkCourseRankText(
  AppLocalizations l10n,
  RunParkCourseTime t,
  String localeTag,
) {
  if (t.state != 'ok') return null;
  final month = formatMonthName(DateTime(t.season, t.month), localeTag);
  final monthRank = t.monthRank;
  final seasonRank = t.seasonRank;
  if (monthRank != null && seasonRank != null) {
    return l10n.runDetailParkCourseRanks(
        '$monthRank', month, '$seasonRank', '${t.season}');
  }
  if (monthRank != null) {
    return l10n.runDetailParkCourseMonthRank('$monthRank', month);
  }
  if (seasonRank != null) {
    return l10n.runDetailParkCourseRank('$seasonRank', '${t.season}');
  }
  return null;
}
