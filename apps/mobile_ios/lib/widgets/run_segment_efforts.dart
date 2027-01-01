import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppInsets,
        AppSemanticColors,
        AppSpace,
        AppTheme,
        ListCard,
        StatusPill;

import '../backend_timeout.dart';
import '../course_timing_note.dart';
import '../fitness_surface_requests.dart';
import '../l10n/gen/app_localizations.dart';
import '../preferences.dart';
import '../screens/global_segments_screen.dart';
import '../screen_names.dart';

/// Per-run segment-effort chips on `run_detail_screen`. Mirrors the
/// web `RunSegmentEfforts.svelte` component (decisions §37), including its
/// second list: the efforts this run earned on the free-standing famous-segment
/// catalogue (decisions §233), each row opening that segment's catalogue page.
/// It only reads: the server times a run over its linked route's segments by
/// its position on the route and is their one writer (decisions § 3011).
class RunSegmentEfforts extends StatefulWidget {
  final ApiClient api;
  final String runId;
  final String? routeId;

  /// Bumped by run detail when the run's course times were read again or one
  /// was added to the board, so the list does not go on saying what they were.
  final int refresh;

  /// Bumped by run detail when the runner linked the run to a route.
  final int routeLinks;

  /// Whether the run has a track, on the device or stored. Without one it is
  /// never timed.
  final bool hasTrack;

  /// When the server could first have timed the run.
  final DateTime? dueFrom;

  /// How often the server is asked again whether it has timed the run.
  final Duration recheckInterval;

  const RunSegmentEfforts({
    super.key,
    required this.api,
    required this.runId,
    required this.routeId,
    this.refresh = 0,
    this.routeLinks = 0,
    this.hasTrack = true,
    this.dueFrom,
    this.recheckInterval = kCourseTimeRecheckInterval,
  });

  @override
  State<RunSegmentEfforts> createState() => _RunSegmentEffortsState();
}

class _RunSegmentEffortsState extends State<RunSegmentEfforts> {
  bool _loading = true;
  bool _readFailed = false;
  bool _globalsPending = true;
  bool _globalsFailed = false;
  List<SegmentEffortWithSegment> _efforts = const [];
  List<GlobalSegmentEffortWithSegment> _globalEfforts = const [];

  /// Two reads can be out at once (the first one and a refresh). Each is
  /// numbered as it starts, and one that answers late never replaces what a
  /// newer one put on screen.
  int _readsStarted = 0;
  int _effortsShown = 0;
  int _globalsShown = 0;

  CourseLinkCheck _linkCheck = CourseLinkCheck.settled;
  int _linkChecks = 0;
  int _linkPass = 0;
  bool _linkReading = false;
  bool _afterLink = false;
  bool _passSeen = false;
  bool _untimed = false;
  bool _checkFailed = false;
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
    unawaited(_read());
    // The page is a lazy list: this can be built only after the link.
    if (widget.routeLinks > 0) _startLinkCheck();
  }

  @override
  void dispose() {
    _linkTimer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(RunSegmentEfforts oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refresh != widget.refresh) unawaited(_read());
    if (oldWidget.routeLinks != widget.routeLinks) {
      _startLinkCheck();
    } else if (oldWidget.hasTrack &&
        !widget.hasTrack &&
        _linkCheck != CourseLinkCheck.settled) {
      _startLinkCheck(afterLink: _afterLink);
    }
  }

  /// Until the server says it scored the run on its route, the list is not
  /// finished and an empty one says nothing about the run (decisions § 3515).
  /// The server says whether a pass is on its way, and the wait ends when
  /// none is: a run it could not judge on the route is never scored
  /// (decisions § 3541). Where it cannot say, a run opened with no times waits
  /// only while the pass over its track is still to come (decisions § 3520).
  void _startLinkCheck({bool afterLink = true}) {
    _linkTimer?.cancel();
    _linkTimer = null;
    _linkPass++;
    _linkChecks = 0;
    _afterLink = afterLink;
    _passSeen = false;
    _untimed = false;
    _checkFailed = false;
    if (widget.routeId == null || !widget.hasTrack) {
      _untimed = widget.routeId != null;
      _linkCheck = CourseLinkCheck.settled;
      return;
    }
    _linkCheck = CourseLinkCheck.checking;
    unawaited(_checkLink(_linkPass));
  }

  Future<void> _checkLink(int pass) async {
    final routeId = widget.routeId;
    if (routeId == null) return;
    _linkTimer = null;
    _linkReading = true;
    var scored = false;
    var timesRead = false;
    var never = false;
    try {
      final attempt = await _attemptOn(routeId);
      if (!mounted || pass != _linkPass) return;
      scored = attempt?.scored ?? false;
      final pending = scored || attempt == null
          ? null
          : await widget.api
              .fetchRunTimingPassPending(widget.runId)
              .timeout(kCourseScoredReadTimeout);
      if (!mounted || pass != _linkPass) return;
      if (pending == false) {
        // The pass can land between the two reads.
        scored = (await _attemptOn(routeId))?.scored ?? false;
        if (!mounted || pass != _linkPass) return;
        never = !scored;
      } else if (pending == null && !scored && !_afterLink) {
        final passRan = attempt != null &&
            await widget.api
                .fetchRunParkCoursesScored(widget.runId)
                .timeout(kCourseScoredReadTimeout);
        // The pass can land between the two reads, and it writes the route's
        // times a moment after the answer read here.
        if (passRan && _linkChecks == 0) {
          scored = (await _attemptOn(routeId))?.scored ?? false;
        }
        if (!mounted || pass != _linkPass) return;
        never = !scored &&
            (attempt == null ||
                (passRan && _passSeen) ||
                courseTimeTreatedAsScored(
                  serverScored: false,
                  endedAt: widget.dueFrom,
                  now: DateTime.now(),
                ));
        _passSeen = passRan;
      }
      if (scored) timesRead = await _read().timeout(kBackendLoadTimeout);
    } catch (e) {
      debugPrint('run_segment_efforts: route score check failed: $e');
      if (!mounted || pass != _linkPass) return;
      if (!scored && !_afterLink && _linkChecks == 0) {
        _linkReading = false;
        setState(() {
          _checkFailed = true;
          _linkCheck = CourseLinkCheck.settled;
        });
        return;
      }
    }
    if (!mounted || pass != _linkPass) return;
    _linkReading = false;
    if (never) {
      setState(() {
        _untimed = true;
        _linkCheck = CourseLinkCheck.settled;
      });
      return;
    }
    setState(() {
      _linkCheck = courseLinkCheckAfter(
        scored: scored,
        timesRead: timesRead,
        checks: ++_linkChecks,
      );
    });
    if (_linkCheck != CourseLinkCheck.checking || _inBackground) return;
    _linkTimer = Timer(widget.recheckInterval, () => _checkLink(pass));
  }

  Future<RouteAttempt?> _attemptOn(String routeId) async {
    final attempts = await widget.api
        .fetchRouteAttempts(routeId)
        .timeout(kBackendLoadTimeout);
    return attempts[widget.runId];
  }

  bool get _inBackground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused;
  }

  void _retry() {
    setState(() {
      _loading = true;
      _readFailed = false;
      _globalsPending = _globalsShown == 0;
      _globalsFailed = false;
    });
    unawaited(_read());
  }

  /// Reads both lists without clearing them: a failure keeps what they
  /// showed, and is said only while no read has answered. True when the
  /// route's times on screen are this read's or a newer one's.
  Future<bool> _read() async {
    final read = ++_readsStarted;
    var landed = false;
    try {
      final efforts =
          await widget.api.fetchEffortsForRunWithSegments(widget.runId);
      if (!mounted) return false;
      landed = true;
      if (read > _effortsShown) {
        final opening = _loading || _readFailed;
        setState(() {
          _effortsShown = read;
          _efforts = efforts;
          _loading = false;
          _readFailed = false;
          if (opening &&
              efforts.isEmpty &&
              _linkCheck == CourseLinkCheck.settled) {
            _startLinkCheck(afterLink: _afterLink);
          }
        });
      }
    } catch (e) {
      debugPrint('run_segment_efforts: read failed: $e');
      if (!mounted) return false;
      if (_loading && read == _readsStarted) {
        setState(() {
          _loading = false;
          _readFailed = true;
        });
      }
    }
    await _readCatalogueEfforts(read);
    return landed;
  }

  /// Catalogue efforts are read in their own guarded pass so a failure there
  /// cannot cost the run its route-segment chips — the catalogue list is the
  /// additive layer of this panel, not its floor.
  Future<void> _readCatalogueEfforts(int read) async {
    if (widget.api.userId == null) {
      if (_globalsPending) setState(() => _globalsPending = false);
      return;
    }
    try {
      final globals = await widget.api.fetchGlobalEffortsForRun(widget.runId);
      if (!mounted || read < _globalsShown) return;
      setState(() {
        _globalsShown = read;
        _globalEfforts = globals;
        _globalsPending = false;
        _globalsFailed = false;
      });
    } catch (e) {
      debugPrint('run_segment_efforts: catalogue efforts unavailable: $e');
      if (!mounted || _globalsShown > 0) return;
      setState(() {
        _globalsPending = false;
        _globalsFailed = true;
      });
    }
  }

  /// The catalogue is Routes → Explore on its Segments chip, so this selects
  /// that tab and view rather than pushing a copy (issue #1374).
  void _openCatalogue() {
    openFitnessSurface(
      context,
      FitnessTab.routes,
      routesShow: RoutesShow.segments,
      fallbackName: ScreenName.segments,
      fallback: () => GlobalSegmentsScreen(api: widget.api),
    );
  }

  void _openCatalogueSegment(String segmentId) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      settings: ScreenName.segmentDetail.settings,
      builder: (_) => GlobalSegmentDetailScreen(
        api: widget.api,
        segmentId: segmentId,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);

    if (_loading) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 8, AppInsets.gutter, 8),
        child: Text(
          l10n.runSegEffortsChecking,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    final linkNote = switch (_linkCheck) {
      CourseLinkCheck.settled => null,
      CourseLinkCheck.checking => l10n.runSegEffortsChecking,
      CourseLinkCheck.slow => l10n.runSegEffortsCheckSlow,
    };

    final failed = _readFailed ||
        _globalsFailed ||
        (_checkFailed && _efforts.isEmpty);

    if (_efforts.isEmpty && _globalEfforts.isEmpty && !failed) {
      final hint = linkNote ??
          (_globalsPending
              ? l10n.runSegEffortsChecking
              : _untimed
                  ? l10n.runSegEffortsUntimed
                  : widget.routeId == null
                      ? l10n.runSegEffortsNoRoute
                      : l10n.runSegEffortsEmpty);
      return Padding(
        padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 8, AppInsets.gutter, 8),
        child: Text(
          hint,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 4, AppInsets.gutter, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final e in _efforts) _EffortRow(entry: e),
          if (linkNote != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
              child: Text(
                linkNote,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          if (failed)
            // Long words at large text put Retry on its own line.
            Wrap(
              key: const Key('run-segment-efforts-error'),
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppSpace.sm,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    l10n.segmentsPanelLoadError,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _retry,
                  child: Text(l10n.errorStateRetry),
                ),
              ],
            ),
          if (_globalEfforts.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.segmentCatalogueTitle,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _openCatalogue,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(l10n.segmentCatalogueBrowseAll),
                  ),
                ],
              ),
            ),
            for (final e in _globalEfforts)
              _CatalogueEffortRow(
                entry: e,
                onTap: () => _openCatalogueSegment(e.segment.id),
              ),
          ],
        ],
      ),
    );
  }
}

class _EffortRow extends StatelessWidget {
  final SegmentEffortWithSegment entry;
  const _EffortRow({required this.entry});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final length = entry.segment.lengthM ??
        (entry.segment.endDistanceM - entry.segment.startDistanceM);
    return ListCard.row(
      margin: const EdgeInsets.symmetric(vertical: AppSpace.xs),
      dense: true,
      title: entry.segment.name,
      titleMaxLines: 1,
      badge: _RankPill(rank: entry.rank),
      subtitle: _fmtKm(length),
      trailing: Text(
        formatEffortTime(entry.effort.timeSeconds),
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  static String _fmtKm(double m) =>
      UnitFormat.shortDistance(m, activeDistanceUnit);
}

/// One catalogue-segment effort. Tappable, unlike the route-segment row above:
/// a famous segment has a page of its own to open.
class _CatalogueEffortRow extends StatelessWidget {
  final GlobalSegmentEffortWithSegment entry;
  final VoidCallback onTap;

  const _CatalogueEffortRow({required this.entry, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final region = entry.segment.region;
    final held = catalogueEffortHeld(entry.effort, AppLocalizations.of(context));
    return ListCard.row(
      margin: const EdgeInsets.symmetric(vertical: AppSpace.xs),
      dense: true,
      onTap: onTap,
      title: entry.segment.name,
      titleMaxLines: 1,
      badge: held == null
          ? _RankPill(rank: entry.rank)
          : StatusPill(
              label: held.label,
              foreground: theme.colorScheme.onSurfaceVariant,
              fill: theme.colorScheme.surfaceContainerHighest,
            ),
      subtitle: [
        formatDistanceForPref(entry.segment.distanceM),
        if (region != null && region.trim().isNotEmpty) region,
      ].join(' · '),
      subtitleMaxLines: 1,
      meta: held?.reason == null
          ? null
          : Text(
              held!.reason!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
      trailing: Text(
        formatEffortTime(entry.effort.timeSeconds),
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// What a held catalogue effort shows in place of its rank (issue #1494): the
/// state's label and the trimmed reason the decider wrote (null when none).
/// An `unclaimed` time (issue #1661) is on no board because the run did not
/// choose the course, which is a standing of its own and never "rank unknown".
/// A state this build does not know says the rank is unavailable, whatever
/// rank arrives with it (decisions § 3498). Null for an `ok` effort, which
/// keeps the rank pill. The owner is the only reader of a non-`ok` effort
/// (decisions § 2626). Mirrors the web `effortStanding`
/// (`apps/web/src/lib/segments/effort_state.ts`).
@visibleForTesting
({String label, String? reason})? catalogueEffortHeld(
  GlobalSegmentEffortRow effort,
  AppLocalizations l10n,
) {
  final label = switch (effort.state) {
    'excluded' => l10n.runSegEffortsStateExcluded,
    'under_review' => l10n.runSegEffortsStateUnderReview,
    'unclaimed' => l10n.courseClaimNotOnBoard,
    'ok' => null,
    _ => l10n.runSegEffortsRankUnknown,
  };
  if (label == null) return null;
  final decided = effort.state == 'excluded' || effort.state == 'under_review';
  final reason = decided ? effort.stateReason?.trim() ?? '' : '';
  return (label: label, reason: reason.isEmpty ? null : reason);
}

/// Shown in place of "#3" when the standing is unknown. Mirrors the web
/// `UNKNOWN_RANK_TEXT`.
@visibleForTesting
const String kUnknownRankText = '—';

/// Fill and foreground for a leaderboard rank pill, as `(background, text)`.
///
/// Both medal fills are fixed metal hues, so their foregrounds are fixed too —
/// the pill is opaque and what sits under it never reaches the text. Silver is
/// a LIGHT metal: it carries dark ink (6.87:1), not the white it shipped with
/// (2.56:1). Bronze is dark enough for white (5.02:1). Only the crown is
/// theme-aware, through [AppSemanticColors].
///
/// A NULL rank — the RPC did not answer for this effort — takes the same
/// neutral pair as an unplaced rank, never the crown. It is the whole point of
/// the nullable type: an absent standing used to arrive here as `1`, so the
/// most flattering claim the chip can make was what having no answer produced
/// (decisions §746).
@visibleForTesting
(Color, Color) rankPillColors(ThemeData theme, int? rank) {
  if (rank == 1) {
    final semantic = AppSemanticColors.ofTheme(theme);
    return (semantic.crown, semantic.onCrown);
  }
  if (rank != null && rank >= 1) {
    if (rank <= 3) return (const Color(0xFF94A3B8), AppTheme.ink);
    if (rank <= 10) return (const Color(0xFFB45309), Colors.white);
  }
  return (
    theme.colorScheme.surfaceContainerHighest,
    theme.colorScheme.onSurfaceVariant,
  );
}

/// Pill text: the ordinal, or the placeholder when the standing is unknown.
@visibleForTesting
String rankPillText(int? rank) =>
    rank == null || rank < 1 ? kUnknownRankText : '#$rank';

class _RankPill extends StatelessWidget {
  final int? rank;
  const _RankPill({required this.rank});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (bg, fg) = rankPillColors(theme, rank);
    final pill =
        StatusPill(label: rankPillText(rank), foreground: fg, fill: bg);
    if (rank != null && rank! >= 1) return pill;
    // The placeholder is a glyph, so the pill needs a real name spoken in
    // its place rather than an em dash read aloud.
    return Semantics(
      container: true,
      label: AppLocalizations.of(context).runSegEffortsRankUnknown,
      excludeSemantics: true,
      child: pill,
    );
  }
}
