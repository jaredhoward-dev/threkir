import '../mascot.dart';
import '../widgets/grisnir_moments.dart';
import '../activity_type_labels.dart';
import '../elevation_profile.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:api_client/api_client.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter/material.dart' hide Route;
import 'package:flutter/services.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppBarAction,
        AppInsets,
        AppRadius,
        AppSemanticColors,
        ChartPalette,
        DetailHero,
        DetailPage,
        FieldColumn,
        KeepAliveChild,
        ListCard,
        MapOverlayChip,
        StatGrid,
        StatTile,
        StatusPill,
        StatusPillSize,
        wrappingActionChip,
        wrappingFilterChip;
import 'package:uuid/uuid.dart';

import '../adaptive_width.dart';
import '../auth_error.dart';
import '../age_grade.dart';
import '../backend_timeout.dart';
import '../calories.dart';
import '../column_limits.dart' show columnLength;
import '../detail_map_height.dart';
import '../distance_recompute.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../hr_zones.dart';
import '../route_history.dart';
import '../run_intensity.dart';
import '../local_route_store.dart';
import '../local_run_store.dart';
import '../manual_duration_input.dart';
import '../metrics.dart';
import '../missing_object.dart';
import '../restored_items.dart';
import '../run_deletion.dart';
import '../run_discipline.dart';
import '../deleted_items.dart';
import '../widgets/metric_label.dart';
import '../pace_analysis.dart';
import '../preferences.dart';
import '../privacy.dart';
import '../route_simplify.dart';
import '../grade_adjusted_pace.dart';
import '../guided_runs.dart';
import '../run_stats.dart';
import '../settings_sync.dart';
import '../share_sheet.dart';
import '../social_service.dart';
import '../streaks.dart' show computeRunStreaks;
import '../sync_service.dart' show pushPendingRunEdit;
import '../typed_decimal.dart';
import 'guided_runs_screen.dart';
import 'recently_deleted_screen.dart';
import 'settings_preferences_screen.dart';
import '../widgets/char_limit_counter.dart';
import '../widgets/confirm_destructive.dart';
import '../widgets/delete_runs_dialog.dart';
import '../widgets/elevation_chart.dart';
import '../widgets/error_state.dart';
import '../widgets/fundraiser_section.dart';
import '../widgets/head_to_head_card.dart' show showHeadToHeadSheet;
import '../widgets/live_run_map.dart';
import '../widgets/pace_segments.dart' show paceGradientRamp;
import '../widgets/track_segment.dart';
import '../race_service.dart';
import '../training_service.dart';
import '../widgets/run_gear_chips.dart';
import '../widgets/run_plan_link_prompt.dart';
import '../widgets/run_race_section.dart';
import '../widgets/run_park_course_attempts.dart';
import '../widgets/run_park_course_chips.dart';
import '../widgets/run_photos.dart';
import '../widgets/section_scroll_view.dart';
import '../widgets/single_flight.dart';
import '../widgets/run_segment_efforts.dart';
import '../widgets/audience_sheet.dart';
import '../audience_level.dart';
import '../pr_card.dart';
import '../widgets/run_share_card.dart';
import '../course_timing_note.dart' show courseRunEndedAt;
import '../park_courses.dart' show RunParkCourseTime, pickShareCourse;
import '../widgets/run_social_section.dart';
import '../widgets/pacing_strategy_section.dart';
import '../viewer_gender.dart';
import '../widgets/workout_review_section.dart';
import '../widgets/top_banner.dart';
import '../screen_names.dart';

/// Map a replay index that advances over the raw `run.track` onto the
/// track actually drawn on the map. They diverge when the map shows the
/// map-matched (road-snapped) line, which has a different length and
/// coordinates than the raw GPS track — indexing the displayed line with
/// a raw-track index drifts the replay dot off the polyline. A
/// proportional remap keeps the dot on whatever line is rendered; when
/// the two tracks are the same length (the no-match case) it round-trips
/// to the original index exactly.
int? replayDotIndex(int? replayIndex, int rawLength, int displayedLength) {
  if (replayIndex == null || rawLength < 2 || displayedLength < 1) return null;
  final frac = replayIndex / (rawLength - 1);
  return (frac * (displayedLength - 1)).round().clamp(0, displayedLength - 1);
}

/// Which polyline the run-detail map should draw. Prefers the matched
/// (road-snapped) line when the worker produced a renderable one, falling
/// back to the recorded track otherwise. The `showRaw` preference
/// (Settings → Show raw GPS track) forces the raw GPS fixes for
/// verification: no matched line, and no smoothed positions either, since
/// every drawing site reads [Waypoint.lineLat] / [Waypoint.lineLng] and
/// would otherwise draw the smoother's line under a "raw" label. Stats keep
/// deriving from the recorded track regardless — this only changes the
/// rendered geometry.
@visibleForTesting
List<Waypoint> displayedRunTrack(
  List<Waypoint> rawTrack,
  RunMatchInfo? matchInfo, {
  required bool showRaw,
}) {
  if (showRaw) return rawFixTrack(rawTrack);
  if (matchInfo?.hasRenderableTrack == true) {
    return matchInfo!.track!;
  }
  return rawTrack;
}

/// [track] with every smoothed position cleared, so its line runs through the
/// raw fixes. [track] itself when no waypoint carries one, so the common case
/// allocates nothing and keeps its identity.
@visibleForTesting
List<Waypoint> rawFixTrack(List<Waypoint> track) {
  if (!track.any((w) => w.hasSmoothedPosition)) return track;
  return List.unmodifiable([
    for (final w in track)
      w.hasSmoothedPosition ? w.withSmoothedPosition(null, null) : w,
  ]);
}

/// What reading a run again said of the track its page shows: still the run's,
/// another one (now on the page), or none that may leave the page.
enum _TrackCheck { unchanged, replaced, heldBack }

/// Detail view for a completed run, showing the route map, splits, and stats.
class RunDetailScreen extends StatefulWidget {
  final Run run;
  final LocalRunStore runStore;
  final LocalRouteStore routeStore;
  final Preferences preferences;
  /// Null only with no backend at all. Required, so a page that has a client
  /// cannot forget it: without one the run has no comments, photos, gear,
  /// segments or cloud track.
  final ApiClient? apiClient;
  final SettingsSyncService? settingsSync;

  /// Open the share sheet on the PR card once the run's records are known:
  /// the personal_record notification's link (web's `?share=pr`).
  final bool openPrCard;

  /// Overridden in tests.
  final DeletedItemsApi? deletedItemsApi;

  const RunDetailScreen({
    super.key,
    required this.run,
    required this.runStore,
    required this.routeStore,
    required this.preferences,
    required this.apiClient,
    this.settingsSync,
    this.openPrCard = false,
    this.deletedItemsApi,
  });

  @override
  State<RunDetailScreen> createState() => _RunDetailScreenState();
}

class _RunDetailScreenState extends State<RunDetailScreen>
    with SingleTickerProviderStateMixin {
  late Run run = widget.run;

  /// Who was signed in when the run was opened: a route made from it is
  /// theirs (decisions § 3490).
  late final String? _openedBy;
  int _parkCourseRefresh = 0;
  int _parkCourseClaims = 0;
  int _routeLinks = 0;
  int _courseLinkChecks = 0;
  late final SocialService _social = SocialService();
  final RaceService _raceService = RaceService();
  late final TrainingService _training = TrainingService();
  bool _loadingTrack = false;
  bool _trackFetchFailed = false;

  /// The stored track came back with no points: there is no map to wait for.
  bool _trackEmpty = false;

  /// The run has a track in the cloud that is not on this phone, so the map's
  /// place is kept from the first frame: it used to arrive over the stats and
  /// push the page down, or never arrive and say nothing.
  bool get _awaitsTrack =>
      run.track.isEmpty &&
      !_trackEmpty &&
      widget.apiClient != null &&
      run.metadata?[MetadataKeys.trackUrl] is String;

  /// The run names a map whose file is gone from Storage.
  bool _mapLost = false;

  /// Indoor/treadmill HR sidecar samples (bpm + timestamp, no coordinates),
  /// fetched lazily when the GPS track has no per-point bpm but the run has an
  /// `hr_series_url`. Feeds the HR-zone breakdown so trackless runs still show
  /// zones (decisions §116). Empty when not applicable / not yet loaded.
  List<Waypoint> _hrSeries = const [];
  Route? _linkedRoute;
  /// Map-match metadata + matched track. L4 per docs/architecture/conventions.md
  /// § Layered resilience — the raw `run.track` keeps rendering on
  /// first paint; this lands in the background and the map widget
  /// switches to it when present. A failure here cannot break the
  /// page.
  RunMatchInfo? _matchInfo;
  /// The job_worker's smoothed-position sidecar merged onto a track this
  /// device holds, for the map line only, and the [Run.track] it was merged
  /// over ([_maybeMergeLocalSidecar]). Ignored once `run.track` is another
  /// list (a dropped track).
  List<Waypoint>? _sidecarLine;
  List<Waypoint>? _sidecarLineSource;
  /// The last map-match read couldn't reach the backend/network (the
  /// PostgREST row query threw a transport error, or a `matched` row's
  /// gz wouldn't download). The raw track still renders; the status pill
  /// shows an honest "offline / will retry" rather than a hard error,
  /// and a connectivity return re-fetches. Distinct from a terminal
  /// `failed`/`skipped` server verdict.
  bool _matchOffline = false;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  /// True while an owner-initiated re-match RPC is in flight. Drives
  /// the disabled state on the Re-match button so a rapid double-tap
  /// can't fire two redundant enqueues (the unique-index dedupe would
  /// catch it server-side anyway, but the UI feedback matters).
  bool _rematchBusy = false;
  bool _recomputeBusy = false;
  /// Set once the distance recompute is queued so the action stops offering
  /// itself; the new distance lands only after the background job runs.
  bool _recomputeRequested = false;
  /// Auto-link suggestion: when run.routeId is null AND the track
  /// confidently overlaps one of the runner's saved routes, surface
  /// a one-tap "Looks like you ran X — link?" banner. Stays null
  /// (and the banner doesn't render) until that confidence test
  /// passes; same conservative thresholds as the web version.
  RouteLinkCandidate? _suggestedRoute;

  /// The saved routes an unlinked run fits when there is more than one: the
  /// runner is asked which rather than the run being filed under the first.
  List<RouteLinkCandidate> _routeChoices = const [];
  bool _linkingRoute = false;

  /// The server's verdict on each of the runner's runs linked to this run's
  /// route, by run id. Null until read, and when the read fails: the route
  /// comparison is then not drawn, because which runs are attempts is unknown.
  Map<String, RouteAttempt>? _routeAttempts;

  /// This run judged on the phone by the same measure, for the moments
  /// before the server has scored it. Null when it was not judged here.
  bool? _coversRouteHere;
  bool _sharing = false;
  final _editFlight = SingleFlight();
  final _routeFlight = SingleFlight();

  /// Linked-cursor index — fed by `ElevationChart.onHoverIdx`,
  /// consumed by `LiveRunMap.hoverIdx`. Null when the chart pointer
  /// is released. Mirrors the web `chartHoverIdx` on /runs/[id].
  int? _chartHoverIdx;
  bool _colourByPace = false;

  /// Animation state for the "replay" feature. `null` index = not
  /// replaying. Non-null = the current step into `run.track`. Held in a
  /// ValueNotifier so the 60 Hz controller tick only rebuilds the map
  /// subtree (wrapped in ValueListenableBuilder below) instead of the
  /// whole ListView and its O(n) splits / best-efforts / HR-zone math.
  AnimationController? _replayController;
  final ValueNotifier<int?> _replayIndex = ValueNotifier<int?>(null);

  /// Currently-tapped segment of the track. Drives the floating stats
  /// card overlaid on the map. Null when nothing is selected.
  SelectedSegment? _selectedSegment;

  // Memoised derived stats. The recorder only ever appends to a run's
  // track (or a fresh fetch swaps the whole `run` object), so a matching
  // (id, length) pair guarantees the underlying waypoints are unchanged
  // and any O(n) walk over them can be reused.
  String? _statsCacheRunId;
  int _statsCacheTrackLen = -1;
  DistanceUnit? _statsCacheSplitsUnit;
  double? _cachedElevationGain;
  double? _cachedElevationLoss;
  List<Waypoint>? _cachedAltitudeTrack;
  Duration? _cachedMovingTime;
  int? _cachedGap;
  bool _gapCacheChecked = false;
  List<MapEntry<String, Duration>>? _cachedBestEfforts;
  List<_Split>? _cachedSplits;
  PacingAnalysis? _cachedPacing;
  bool _pacingCacheChecked = false;
  List<int?>? _cachedSplitGap;
  DistanceUnit? _statsCacheSplitGapUnit;
  ({int min, int max, int avg})? _cachedBpmStats;
  List<HrZoneBucket>? _cachedHrBuckets;
  bool _hrCacheChecked = false;
  /// Persona-hunt Round 3 finding Woman #5. Loaded once on mount
  /// from `user_profiles.gender`. Null when unset → calorie
  /// estimate uses the unmodified (male-derived) curve.
  CalorieGender _viewerGender;
  bool _sexUnread = false;
  bool _dobUnread = false;

  void _resetStatsCacheIfStale() {
    if (_statsCacheRunId == run.id &&
        _statsCacheTrackLen == run.track.length) {
      return;
    }
    _statsCacheRunId = run.id;
    _statsCacheTrackLen = run.track.length;
    _cachedElevationGain = null;
    _cachedElevationLoss = null;
    _cachedAltitudeTrack = null;
    _cachedMovingTime = null;
    _cachedGap = null;
    _gapCacheChecked = false;
    _cachedBestEfforts = null;
    _cachedSplits = null;
    _statsCacheSplitsUnit = null;
    _cachedPacing = null;
    _pacingCacheChecked = false;
    _cachedSplitGap = null;
    _statsCacheSplitGapUnit = null;
    _cachedBpmStats = null;
    _cachedHrBuckets = null;
    _hrCacheChecked = false;
  }

  @override
  void initState() {
    super.initState();
    _openedBy = widget.routeStore.account;
    _loadLinkedRoute();
    _loadRouteAttempts();
    _maybeFetchTrack();
    _maybeReplaceOutdatedTrack();
    _maybeMergeLocalSidecar();
    _maybeFetchHrSeries();
    _maybeFetchMatchedTrack();
    _maybeSuggestRoute();
    _loadViewerInputs();
    _loadRunRecords();
    _loadVisibility();
    unawaited(recentlyDeletedRunsSwitch.ask(widget.apiClient));
    _connectivitySub =
        Connectivity().onConnectivityChanged.listen(_onConnectivityChanged);
  }

  /// Retry the map-match read when connectivity returns, but only when
  /// the current state is one a re-fetch could improve (offline-on-open,
  /// still-pending, or a matched row whose gz we couldn't download).
  /// Bounded + idempotent: a terminal/already-rendered run never re-hits
  /// the backend, so a flapping connection can't spam the read.
  void _onConnectivityChanged(List<ConnectivityResult> results) {
    final online =
        results.any((r) => r != ConnectivityResult.none) && results.isNotEmpty;
    if (!online) return;
    if (!shouldRetryMatchFetch(_matchInfo, offline: _matchOffline)) return;
    _maybeFetchMatchedTrack();
  }

  /// Whether the run is public, read from the server because the mobile Run
  /// model does not carry `is_public`. Null until known; the visibility chip
  /// and the overflow's Make public / Make private wait for a known value, as
  /// on web. L4: a failed read leaves them hidden and nothing else.
  bool? _isPublic;
  bool _followersOnly = false;
  int _shareCount = 0;
  bool _sharesFailed = false;

  /// Whether the read of who else may open the run has answered, either way.
  /// Until it has, [_afterPrivate] is not known, so no control offers to make
  /// the run private.
  bool _audienceRead = false;
  int _visibilityLoads = 0;

  /// Whether audience sharing is live (decisions § 1874). When it is, the
  /// visibility chip opens the "Who can see this" sheet instead of flipping
  /// public / private itself.
  bool _audienceOn = false;

  Future<void> _loadVisibility() async {
    final api = widget.apiClient;
    if (api == null || api.userId == null) return;
    final load = ++_visibilityLoads;
    bool current() => load == _visibilityLoads;
    if (_audienceRead) setState(() => _audienceRead = false);
    final ({bool isPublic, bool followersOnly})? cols;
    try {
      cols = await api
          .fetchAudienceColumns(ShareableKind.run, run.id)
          .timeout(kBackendLoadTimeout);
    } catch (e) {
      debugPrint('run visibility fetch failed: $e');
      if (mounted && current()) {
        setState(() {
          _sharesFailed = true;
          _audienceRead = true;
        });
      }
      return;
    }
    if (!mounted || !current()) return;
    final isPublic = cols?.isPublic ?? false;
    final followersOnly = cols?.followersOnly ?? false;
    final before = _isPublic;
    // A run that is not public may still be shared, so it waits for the rest.
    if (isPublic) {
      setState(() {
        _isPublic = true;
        _followersOnly = followersOnly;
      });
    }
    bool? audienceOn;
    var shareCount = 0;
    var sharesFailed = false;
    try {
      audienceOn =
          await api.audienceSharingEnabled().timeout(kBackendLoadTimeout);
      sharesFailed = audienceOn == null;
      if (audienceOn == true) {
        shareCount = (await api
                .fetchShares(ShareableKind.run, run.id)
                .timeout(kBackendLoadTimeout))
            .length;
      }
    } catch (e) {
      sharesFailed = true;
      debugPrint('run shares fetch failed: $e');
    }
    if (!mounted || !current()) return;
    setState(() {
      if (!isPublic && _isPublic == before) {
        _isPublic = false;
        _followersOnly = followersOnly;
      }
      _audienceOn = audienceOn != false;
      _shareCount = shareCount;
      _sharesFailed = sharesFailed;
      _audienceRead = true;
    });
  }

  AudienceLevel? get _visibility => _isPublic == null
      ? null
      : audienceOf(
          isPublic: _isPublic,
          followersOnly: _followersOnly,
          shareCount: _shareCount,
        );

  /// Named people could still open a run that reads as private.
  bool get _audienceUnknown =>
      _sharesFailed && _visibility == AudienceLevel.private;

  /// What a public run is once it stops being public, or null when that is
  /// plainly private. Only an answer once [_audienceRead].
  String? _afterPrivate(AppLocalizations l10n) => _sharesFailed
      ? l10n.audienceLoadFailed
      : _shareCount > 0
          ? l10n.audienceLevelSpecificHint
          : null;

  /// The personal records this run set, for the PR card. L4: a failed read
  /// leaves the PR card unoffered and nothing else.
  List<PrCardEntry> _runRecords = const [];

  Future<void> _loadRunRecords() async {
    final api = widget.apiClient;
    if (api == null || api.userId == null) return;
    try {
      final rows = await api.fetchRunPersonalRecords(run.id);
      final entries = prCardEntries(
        [
          for (final r in rows.improvements)
            PrImprovementRow(r.distance, r.bestTimeS, r.previousTimeS),
        ],
        [for (final r in rows.held) PrHeldRow(r.distance, r.bestTimeS)],
      );
      if (!mounted) return;
      setState(() => _runRecords = entries);
      if (widget.openPrCard && entries.isNotEmpty) unawaited(_sharePrCard());
      unawaited(_loadMilestone(api, entries));
    } catch (e) {
      debugPrint('run personal records fetch failed: $e');
    }
  }

  /// The one milestone this run earned, for Grisnir's hop above the stats.
  MilestoneKind? _milestone;

  /// L4: the milestone is decoration; a failed badge read shows none. The
  /// run counts come from the local store, which holds every run the phone
  /// has synced.
  Future<void> _loadMilestone(ApiClient api, List<PrCardEntry> entries) async {
    try {
      final runId = run.id;
      final badges = await api.fetchMyBadges();
      final runs = widget.runStore.runs;
      var longest = 0.0;
      for (final r in runs) {
        if (r.distanceMetres > longest) longest = r.distanceMetres;
      }
      final kind = pickMilestone(
        totalRuns: runs.length,
        runDistanceM: run.distanceMetres,
        longestRunM: longest,
        records: [for (final e in entries) (e.distance, e.kind)],
        badgeEarned: badges.any((b) => b.sourceId == runId),
      );
      if (!mounted || run.id != runId) return;
      setState(() => _milestone = kind);
    } catch (e) {
      debugPrint('run milestone read failed: $e');
    }
  }

  /// The share sheet on the PR card. Only an image leaves, so unlike
  /// [_shareRun] it asks nothing about the run's audience; it still waits for
  /// the zones, because the card draws the clipped line.
  /// The streak day this run was, counted as of the run's own local day from
  /// every run up to it, so last month's run does not print today's streak.
  int _shareStreakDays() => computeRunStreaks(
        [for (final s in widget.runStore.summaries) s.startedAt],
        run.startedAt,
      ).current;

  /// The single-run distance badge this run earned. Only `distance_single`
  /// records the run behind an award (`source_id`); every other family writes
  /// null there.
  RunShareBadgeLoader? _shareBadgeLoader() {
    final api = widget.apiClient;
    final userId = api?.userId;
    if (api == null || userId == null) return null;
    return () async {
      final rows = await api.fetchUserBadges(userId);
      for (final r in rows) {
        if (r.badgeKey == 'distance_single' && r.sourceId == run.id) {
          return (badgeKey: r.badgeKey, tier: r.tier);
        }
      }
      return null;
    };
  }

  RunShareCourseLoader? _shareCourseLoader() {
    final api = widget.apiClient;
    if (api == null || api.userId == null) return null;
    return () async => pickShareCourse([
          for (final r in await api.fetchRunParkCourseTimes(run.id))
            RunParkCourseTime.fromRow(r),
        ]);
  }

  Future<void> _sharePrCard() async {
    if (_sharing || _runRecords.isEmpty) return;
    _sharing = true;
    setState(() {});
    try {
      if (await _recheckTrack() == _TrackCheck.heldBack || !mounted) return;
      final zones = await _knownPrivacyZones();
      if (!mounted) return;
      if (zones == null) {
        showTopBanner(
            context, AppLocalizations.of(context).runDetailShareZonesUnknown);
        return;
      }
      await _whileTrackChanges((unchanged) => showRunShareSheet(
            context,
            run: run,
            preferences: widget.preferences,
            title: _title,
            privacyZones: zones,
            records: _runRecords,
            initialStyle: RunShareStyle.pr,
            streakDays: _shareStreakDays(),
            badgeLoad: _shareBadgeLoader(),
            courseLoad: _shareCourseLoader(),
            unchanged: unchanged,
          ));
    } finally {
      if (mounted) {
        setState(() => _sharing = false);
      } else {
        _sharing = false;
      }
    }
  }

  /// The sex and date of birth the age grade needs, and the sex the calorie
  /// estimate is calibrated by.
  Future<void> _loadViewerInputs() async {
    final sex = await fetchViewerGender(widget.apiClient);
    final dobUnread = !await _readSettingsBag();
    if (!mounted) return;
    setState(() {
      _viewerGender = sex.gender;
      _sexUnread = sex.failed;
      _dobUnread = dobUnread;
    });
  }

  /// False when neither the server nor this phone's saved copy has given the
  /// settings the date of birth is kept in.
  Future<bool> _readSettingsBag() async {
    final sync = widget.settingsSync;
    if (sync == null || widget.apiClient?.userId == null) return true;
    bool known(SettingsService? s) =>
        s != null && (s.isServerHydrated || s.universalBeforeLoad != null);
    if (known(sync.service)) return true;
    try {
      return known(await sync.reloadedService());
    } catch (e) {
      debugPrint('run detail: settings read failed: $e');
      return false;
    }
  }

  /// Auto-link discovery. Skips the round-trip when the run already has a
  /// route (nothing to suggest) or no usable track (nothing to match). The
  /// routes the run fits are decided by the route coverage measure
  /// (decisions § 3011): one is offered as a one-tap link, and with two or
  /// more the runner is asked which.
  Future<void> _maybeSuggestRoute() async {
    final api = widget.apiClient;
    if (api == null) return;
    if (run.routeId != null) return;
    if (runLeavingPhone(run).track.length < 2 || _line.length < 2) return;
    try {
      final candidates = await api.fetchRouteLinkCandidates(_line);
      final fits = routesTheRunFits(
        candidates,
        _line,
        run.distanceMetres,
        waypointsOf: (c) => c.waypoints,
      );
      if (!mounted || fits.isEmpty) return;
      setState(() {
        if (fits.length == 1) {
          _suggestedRoute = fits.single;
        } else {
          _routeChoices = fits;
        }
      });
    } catch (e) {
      debugPrint('route-suggest fetch failed for ${run.id}: $e');
    }
  }

  Future<void> _linkRoute(RouteLinkCandidate candidate) async {
    final api = widget.apiClient;
    if (api == null) return;
    setState(() => _linkingRoute = true);
    try {
      await api.linkRunToRoute(run.id, candidate.id);
      if (!mounted) return;
      setState(() {
        run = Run(
          id: run.id,
          startedAt: run.startedAt,
          duration: run.duration,
          distanceMetres: run.distanceMetres,
          track: run.track,
          routeId: candidate.id,
          source: run.source,
          externalId: run.externalId,
          metadata: run.metadata,
          createdAt: run.createdAt,
        );
        _suggestedRoute = null;
        _routeChoices = const [];
        _routeLinks++;
      });
      _loadLinkedRoute();
      _loadRouteAttempts();
      showTopBanner(
          context, AppLocalizations.of(context).runDetailRouteLinked(candidate.name));
    } catch (e) {
      debugPrint('linkRunToRoute failed: $e');
      if (mounted) {
        showTopBanner(
            context, AppLocalizations.of(context).runDetailRouteLinkFailed);
      }
    } finally {
      if (mounted) setState(() => _linkingRoute = false);
    }
  }

  /// Which of the runner's runs on this run's route are attempts at it, as
  /// the server scored them. A run just saved waits a moment for its pass,
  /// so until then this run is judged here by the same measure, against the
  /// runner's own copy of the route: only its owner holds the whole line.
  Future<void> _loadRouteAttempts() async {
    final api = widget.apiClient;
    final routeId = run.routeId;
    if (api == null || routeId == null) return;
    try {
      final attempts =
          await api.fetchRouteAttempts(routeId).timeout(kBackendLoadTimeout);
      bool? here;
      final route = _linkedRoute;
      if (attempts[run.id]?.scored != true &&
          route != null &&
          (route.userId.isEmpty || route.userId == api.userId) &&
          _line.length >= 2) {
        here = coversRoute(routeCoverage(route.waypoints, _line));
      }
      if (!mounted) return;
      setState(() {
        _routeAttempts = attempts;
        _coversRouteHere = here;
      });
    } catch (e) {
      debugPrint('route attempts unavailable for ${run.id}: $e');
    }
  }

  /// Background fetch of `run_matched_tracks` + the matched gz when
  /// status='matched'. Owner-read RLS hides the row from non-owners,
  /// so a non-null result means the runner is viewing their own run
  /// AND the worker has touched it. Silent on every failure path —
  /// the page renders the raw track without it.
  Future<void> _maybeFetchMatchedTrack() async {
    final api = widget.apiClient;
    if (api == null) return;
    try {
      final info = await api.fetchRunMatchedTrack(run.id);
      if (!mounted) return;
      setState(() {
        _matchInfo = info;
        _matchOffline = info?.trackUnreachable ?? false;
      });
    } catch (e) {
      debugPrint('matched-track fetch failed for ${run.id}: $e');
      if (!mounted) return;
      if (isMatchUnreachableError(e)) {
        setState(() => _matchOffline = true);
      }
    }
  }

  /// Owner-only: force a fresh map-match against the current track.
  /// Resets `run_matched_tracks` to `pending` and queues a `map_match`
  /// job server-side. Mirrors the web's `handleRematch` on
  /// `/runs/[id]`. Re-reads the row immediately so the pill flips to
  /// 'pending' without a manual refresh; the dedupe unique-index on
  /// jobs swallows a second click while the first job is queued.
  Future<void> _handleRematch() async {
    final api = widget.apiClient;
    if (api == null || _rematchBusy) return;
    setState(() => _rematchBusy = true);
    try {
      await api.enqueueRunRematch(run.id);
      final info = await api.fetchRunMatchedTrack(run.id);
      if (!mounted) return;
      setState(() => _matchInfo = info);
      showTopBanner(context, AppLocalizations.of(context).runDetailReSnapping);
    } catch (e) {
      debugPrint('run detail rematch failed: $e');
      if (!mounted) return;
      showTopBanner(
          context, AppLocalizations.of(context).runDetailRematchFailed(friendlyError(AppLocalizations.of(context), e)));
    } finally {
      if (mounted) setState(() => _rematchBusy = false);
    }
  }

  bool get _canRecomputeDistance {
    if (_recomputeRequested || _mapLost) return false;
    final viewerId = widget.apiClient?.userId;
    // Every run this screen shows comes from the viewer's own LocalRunStore,
    // so the viewer is the owner; the RPC re-checks that server-side.
    return canRecomputeDistance(
      RecomputeCandidate.fromRun(run, ownerId: viewerId),
      viewerId,
    );
  }

  /// Queues a server-side recompute of this run's distance from its stored
  /// track. Mirrors the web's `confirmRecomputeDistance` on `/runs/[id]`.
  Future<void> _recomputeDistance() async {
    final api = widget.apiClient;
    if (api == null || _recomputeBusy) return;
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('recalculate-distance-dialog'),
        scrollable: true,
        title: Text(l10n.runDetailRecalculateDistanceDialogTitle),
        content: Text(l10n.runDetailRecalculateDistanceDialogMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.runDetailCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.runDetailRecalculateDistanceConfirm),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _recomputeBusy = true);
    try {
      await api.requestDistanceRecompute(run.id);
      if (!mounted) return;
      setState(() => _recomputeRequested = true);
      showTopBanner(context, l10n.runDetailRecalculatingDistance);
    } catch (e) {
      debugPrint('run detail distance recompute failed: $e');
      if (!mounted) return;
      final message = switch (classifyRecomputeError(e)) {
        RecomputeFailure.notAuthorized =>
          l10n.runDetailRecalculateDistanceNotOwner,
        RecomputeFailure.noTrack => l10n.runDetailRecalculateDistanceNoTrack,
        RecomputeFailure.other => l10n
            .runDetailRecalculateDistanceFailed(friendlyError(l10n, e)),
      };
      showTopBanner(context, message);
    } finally {
      if (mounted) setState(() => _recomputeBusy = false);
    }
  }

  @override
  void dispose() {
    _connectivitySub?.cancel();
    _replayController?.dispose();
    _replayIndex.dispose();
    _social.dispose();
    super.dispose();
  }

  /// Toggle trace replay. Builds the controller lazily on first tap so a
  /// `TickerProvider` isn't burning CPU on every run-detail open.
  /// Duration is deliberately fixed at 15 s rather than scaled to run
  /// length — a 10 k replay should feel about the same as a marathon's.
  void _toggleReplay() {
    final ctl = _replayController;
    if (ctl == null) {
      if (_line.length < 2) return;
      final c = AnimationController(
        vsync: this,
        duration: const Duration(seconds: 15),
      );
      c.addListener(() {
        final len = _line.length;
        final idx = (c.value * (len - 1)).floor().clamp(0, len - 1);
        if (idx != _replayIndex.value) {
          _replayIndex.value = idx;
        }
      });
      c.addStatusListener((s) {
        if (s == AnimationStatus.completed) {
          _replayIndex.value = null;
        }
      });
      _replayController = c;
      c.forward(from: 0);
      _replayIndex.value = 0;
      return;
    }
    if (ctl.isAnimating) {
      ctl.stop();
    } else {
      // Restart from 0 if we're at the end; otherwise resume.
      if (ctl.value >= 1.0) {
        ctl.forward(from: 0);
      } else {
        ctl.forward();
      }
    }
    setState(() {});
  }

  /// If the run is attached to a saved route (manual-entry runs usually
  /// are), resolve it from the local route store so we can show its planned
  /// path on the map when the run itself has no GPS track.
  void _loadLinkedRoute() {
    final id = run.routeId;
    if (id == null) return;
    try {
      _linkedRoute =
          widget.routeStore.routes.where((r) => r.id == id).firstOrNull;
    } catch (_) {
      _linkedRoute = null;
    }
  }

  /// If this run came from the cloud (track empty but track_url present),
  /// download the GPS waypoints from Storage and update the local store so
  /// next time we don't need to refetch.
  Future<void> _maybeFetchTrack() async {
    if (run.track.isNotEmpty) return;
    final trackUrl = run.metadata?[MetadataKeys.trackUrl] as String?;
    if (trackUrl == null) return;
    final api = widget.apiClient;
    if (api == null) return;

    setState(() {
      _loadingTrack = true;
      _trackFetchFailed = false;
    });
    try {
      final track = await api.fetchTrack(run).timeout(kBackendLoadTimeout);
      if (track.isEmpty) {
        if (mounted) setState(() => _trackEmpty = true);
        return;
      }
      // Update the in-memory run for display but don't persist the full
      // track back to LocalRunStore — it's already stored gzipped in
      // Supabase Storage and re-saving it as uncompressed JSON would
      // duplicate ~80 KB per run on disk (~300 MB for a power user with
      // years of history). Next open re-fetches from Storage (fast — dio
      // HTTP cache).
      final updated = Run(
        id: run.id,
        startedAt: run.startedAt,
        duration: run.duration,
        distanceMetres: run.distanceMetres,
        track: track,
        routeId: run.routeId,
        source: run.source,
        externalId: run.externalId,
        metadata: run.metadata,
        createdAt: run.createdAt,
      );
      if (!mounted) return;
      setState(() => run = updated);
      // Both read the run's line, which has only now arrived.
      _maybeSuggestRoute();
      _loadRouteAttempts();
    } catch (e) {
      debugPrint('Failed to fetch track for ${run.id}: $e');
      if (mounted) {
        setState(() {
          // A file that is gone will not come back for a Retry.
          if (isMissingStorageObject(e)) {
            _trackEmpty = true;
            _mapLost = true;
          } else {
            _trackFetchFailed = true;
          }
        });
      }
    } finally {
      if (mounted) setState(() => _loadingTrack = false);
    }
  }

  /// The account may hold a longer map than this phone draws (decisions
  /// § 3764). Read once; until it is here, or when it cannot be had, the line
  /// on the page stays.
  Future<void> _maybeReplaceOutdatedTrack() async {
    final api = widget.apiClient;
    final seen = run;
    final url = seen.metadata?[MetadataKeys.trackUrl];
    if (api == null ||
        url is! String ||
        seen.track.isEmpty ||
        !trackIsOutdated(seen)) {
      return;
    }
    try {
      final track =
          await api.fetchTrackByPath(url).timeout(kBackendLoadTimeout);
      final now = await widget.runStore.takeAccountTrack(seen, track);
      if (!mounted || now == null) return;
      _showRunNow(now);
      unawaited(_maybeMergeLocalSidecar());
      unawaited(_loadRouteAttempts());
    } catch (e) {
      debugPrint('track of run ${seen.id} not read again: $e');
    }
  }

  /// The run as this phone has it now, its store brought up to the account
  /// first when that answers in time; the account's row when the store has no
  /// such run. Null when neither says.
  Future<Run?> _runNow({required bool askAccount}) async {
    final api = widget.apiClient;
    final id = run.id;
    Run? pulled;
    if (askAccount && api?.userId != null) {
      try {
        pulled = await api!.fetchRunById(id).timeout(kRunRecheckWait);
        if (pulled != null && widget.runStore.hasRun(id)) {
          await widget.runStore.saveFromRemote(pulled);
        }
      } catch (e) {
        debugPrint('run $id not read again from the account: $e');
      }
    }
    try {
      return await widget.runStore.runById(id) ?? pulled;
    } catch (e) {
      debugPrint('run $id not read again from this phone: $e');
      return pulled;
    }
  }

  /// Whether the track on this page is still the run's, [now] being the run as
  /// it was just read. A pulled crop leaves the page with the track from
  /// before it (decisions § 3657): the store marks that track held back, or
  /// drops it for the account's, and the run's figures move.
  bool _trackIsStill(Run now) {
    if (now.track.isNotEmpty) {
      return runLeavingPhone(now).track.isNotEmpty && !_figuresMoved(now);
    }
    final url = now.metadata?[MetadataKeys.trackUrl];
    return url is String && url.isNotEmpty && !_figuresMoved(now);
  }

  bool _figuresMoved(Run now) =>
      now.startedAt.difference(run.startedAt).abs() >=
          const Duration(seconds: 1) ||
      (now.duration - run.duration).abs() > const Duration(seconds: 1) ||
      (now.distanceMetres - run.distanceMetres).abs() >
          kRunFiguresToleranceMetres;

  /// Put the run as it was just read on the page, and what was worked out from
  /// the track it replaces aside.
  void _showRunNow(Run now) {
    setState(() {
      run = _asOnPage(now, now.track);
      _statsCacheRunId = null;
      _trackEmpty = false;
      _mapLost = false;
      _trackFetchFailed = false;
      _selectedSegment = null;
      _matchInfo = null;
      _suggestedRoute = null;
      _routeChoices = const [];
    });
    unawaited(_maybeFetchMatchedTrack());
  }

  /// Read the run again before its track leaves this page, by a share, an
  /// export or a route made of it (decisions § 3697). Held back now, or
  /// not to be had, the page says so, with [noTrack] when given. An account or
  /// a phone that does not answer changes nothing, so offline the runner's own
  /// line still goes.
  Future<_TrackCheck> _recheckTrack({String? noTrack}) async {
    if (runLeavingPhone(run).track.isEmpty) return _TrackCheck.unchanged;
    final now = await _runNow(askAccount: true);
    if (!mounted || now == null || _trackIsStill(now)) {
      return _TrackCheck.unchanged;
    }
    _showRunNow(now);
    await _maybeFetchTrack();
    if (!mounted) return _TrackCheck.heldBack;
    if (runLeavingPhone(run).track.length >= 2) return _TrackCheck.replaced;
    final l10n = AppLocalizations.of(context);
    showTopBanner(
        context,
        _trackFetchFailed
            ? l10n.runDetailGpsUnavailable
            : noTrack ?? l10n.runDetailNoGpsTrack);
    return _TrackCheck.heldBack;
  }

  /// [now] with [track], keeping a route linked from this page that the store
  /// has not heard of.
  Run _asOnPage(Run now, List<Waypoint> track) =>
      _runWith(now, track: track, routeId: now.routeId ?? run.routeId);

  static Run _runWith(
    Run from, {
    Duration? duration,
    double? distanceMetres,
    List<Waypoint>? track,
    String? routeId,
    Map<String, dynamic>? metadata,
  }) =>
      Run(
        id: from.id,
        startedAt: from.startedAt,
        duration: duration ?? from.duration,
        distanceMetres: distanceMetres ?? from.distanceMetres,
        track: track ?? from.track,
        routeId: routeId ?? from.routeId,
        source: from.source,
        externalId: from.externalId,
        metadata: metadata ?? from.metadata,
        createdAt: from.createdAt,
      );

  /// Show the run as the store has it, with the page's own track while that is
  /// [still] the run's.
  void _takeStored(Run now, {required bool still}) {
    if (run.track.isNotEmpty && !still) {
      _showRunNow(now);
    } else {
      setState(() => run =
          _asOnPage(now, run.track.isNotEmpty ? run.track : now.track));
    }
    if (!_loadingTrack && !_trackEmpty) unawaited(_maybeFetchTrack());
  }

  /// Before an edit, so the form opens on the run as this phone has it now.
  Future<void> _catchUpBeforeEdit() async {
    final now = await _runNow(askAccount: false);
    if (!mounted || now == null) return;
    _takeStored(now, still: _trackIsStill(now));
  }

  /// Open the share sheet with [open], and again on the run's new track when
  /// that was replaced while it stood open.
  Future<void> _whileTrackChanges(
      Future<void> Function(Future<bool> Function() unchanged) open) async {
    var again = true;
    while (again && mounted) {
      again = false;
      final drawn = runLeavingPhone(run).track;
      await open(() async {
        final check = await _recheckTrack();
        // A check refused before left the page without that track, or with
        // another, so the next one has nothing to compare.
        final same = check == _TrackCheck.unchanged &&
            (drawn.isEmpty || identical(drawn, runLeavingPhone(run).track));
        again = !same && runLeavingPhone(run).track.length >= 2;
        return same;
      });
    }
  }

  /// A track held on this device (its own recording, or a watch run relayed
  /// through the phone) never passes through [ApiClient.fetchTrack], so the
  /// sidecar the job_worker wrote for the uploaded copy is merged here when
  /// the run's metadata names those bytes ([ApiClient.smoothedLocalTrack]).
  /// Display only: `run.track` stays the recorded copy, so an edit that
  /// persists the run never bakes the sidecar into the next upload. L4
  /// auxiliary — any failure leaves the raw line.
  Future<void> _maybeMergeLocalSidecar() async {
    final source = run.track;
    if (source.isEmpty) return;
    if (run.metadata?[MetadataKeys.smoothedSidecarSha256] == null) return;
    final api = widget.apiClient;
    if (api == null) return;
    try {
      final line =
          await api.smoothedLocalTrack(run).timeout(kBackendLoadTimeout);
      if (line == null || !mounted || !identical(source, run.track)) return;
      setState(() {
        _sidecarLine = trackLine(line);
        _sidecarLineSource = source;
      });
    } catch (e) {
      debugPrint('Smoothed sidecar not merged for ${run.id}: $e');
    }
  }

  /// The track the map line draws when no matched line replaces it:
  /// [_sidecarLine] while it is still over `run.track`, else [_line]. Never
  /// the sidecar under "Show raw GPS track". Either way, only on-track fixes.
  List<Waypoint> get _lineTrack => !widget.preferences.showRawTrack &&
          _sidecarLine != null &&
          identical(_sidecarLineSource, run.track)
      ? _sidecarLine!
      : _line;

  /// The run's line: `run.track` without its off-track fixes ([trackLine]),
  /// the canopy fixes the recorder stored only for the server's distance
  /// replay. The map, replay, route match, race phases, segments and best
  /// efforts read it; splits, moving time and heart rate keep `run.track`,
  /// because they measure on the credited distance every point carries.
  /// Memoised on `run.track`'s identity: the replay builder reads it every
  /// tick.
  List<Waypoint> get _line {
    final source = run.track;
    if (!identical(source, _lineSource)) {
      _lineSource = source;
      _lineCache = trackLine(source);
    }
    return _lineCache;
  }

  List<Waypoint>? _lineSource;
  List<Waypoint> _lineCache = const [];

  /// The line the map draws ([displayedRunTrack]), memoised on its inputs:
  /// the replay builder reads it every tick, and the raw view of a smoothed
  /// track is a fresh list.
  List<Waypoint> get _mapTrack {
    final line = _lineTrack;
    final match = _matchInfo;
    final showRaw = widget.preferences.showRawTrack;
    final cached = _mapTrackCache;
    if (cached != null &&
        identical(_mapTrackCacheLine, line) &&
        identical(_mapTrackCacheMatch, match) &&
        _mapTrackCacheShowRaw == showRaw) {
      return cached;
    }
    _mapTrackCacheLine = line;
    _mapTrackCacheMatch = match;
    _mapTrackCacheShowRaw = showRaw;
    return _mapTrackCache = displayedRunTrack(line, match, showRaw: showRaw);
  }

  List<Waypoint>? _mapTrackCache;
  List<Waypoint>? _mapTrackCacheLine;
  RunMatchInfo? _mapTrackCacheMatch;
  bool? _mapTrackCacheShowRaw;

  /// The waypoint list the HR-zone breakdown reads: the GPS track when it
  /// carries per-point bpm (outdoor), otherwise the indoor HR sidecar.
  List<Waypoint> get _hrSource {
    final trackHasBpm = run.track.any((w) {
      final b = w.bpm;
      return b != null && b >= 30 && b <= 230;
    });
    return trackHasBpm ? run.track : _hrSeries;
  }

  /// Download the indoor HR sidecar when the track has no bpm but the run has
  /// an `hr_series_url`. Mirrors the web run-detail reader (decisions §116).
  Future<void> _maybeFetchHrSeries() async {
    final trackHasBpm = run.track.any((w) {
      final b = w.bpm;
      return b != null && b >= 30 && b <= 230;
    });
    if (trackHasBpm) return;
    final url = run.metadata?[MetadataKeys.hrSeriesUrl] as String?;
    if (url == null || url.isEmpty) return;
    final api = widget.apiClient;
    if (api == null) return;
    try {
      final series = await api.fetchHrSeries(run).timeout(kBackendLoadTimeout);
      if (series.isNotEmpty && mounted) {
        setState(() {
          _hrSeries = series;
          _hrCacheChecked = false; // recompute the zone breakdown off the sidecar
        });
      }
    } catch (e) {
      debugPrint('Failed to fetch HR series for ${run.id}: $e');
    }
  }

  String get _title =>
      (run.metadata?[MetadataKeys.title] as String?) ??
      formatDateMed(run.startedAt, localeToTag(Localizations.localeOf(context)));
  String get _notes => (run.metadata?[MetadataKeys.notes] as String?) ?? '';

  static const _metresPerMile = 1609.344;

  double? get _recordedDistanceM => recordedDistanceM(run.metadata);

  bool get _isDnf => run.metadata?[MetadataKeys.isDnf] == true;

  /// The custom watch reset mid-run and this run was recovered from its last
  /// flash checkpoint, so every total on this screen is a total-so-far
  /// (decisions §316(c) / §323) — otherwise indistinguishable from a
  /// complete run.
  bool get _isRecoveredUnfinished =>
      run.metadata?[MetadataKeys.recoveredUnfinished] == true;

  Future<void> _editDetails() async {
    await _catchUpBeforeEdit();
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    final unit = widget.preferences.unit;
    final shownTitle = _title;
    final shownNotes = _notes;
    final shownDnf = _isDnf;
    final titleCtl = TextEditingController(text: shownTitle);
    final notesCtl = TextEditingController(text: shownNotes);
    var dnf = shownDnf;

    // Distance + duration are editable only when there's no GPS track to
    // contradict the typed values. Recorded runs derive these from the
    // waypoints and editing them here would desync the map, splits, and
    // the fastest-5k PB from the headline numbers.
    // A track not on this phone yet contradicts them as much.
    final trackUrl = run.metadata?[MetadataKeys.trackUrl];
    final canEditStats =
        run.track.isEmpty && (trackUrl == null || _trackEmpty);
    final distanceCtl = TextEditingController(
      text: canEditStats ? _distanceToInput(run.distanceMetres, unit) : '',
    );
    final shownDistance = distanceCtl.text;
    final shownSeconds = run.duration.inSeconds;
    final hoursCtl = TextEditingController(
      text: canEditStats ? run.duration.inHours.toString() : '',
    );
    final minutesCtl = TextEditingController(
      text: canEditStats ? (run.duration.inMinutes % 60).toString() : '',
    );
    final secondsCtl = TextEditingController(
      text: canEditStats ? (run.duration.inSeconds % 60).toString() : '',
    );

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
        scrollable: true,
        title: Text(l10n.runDetailEditTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FieldColumn(children: [
              TextField(
                controller: titleCtl,
                decoration: InputDecoration(labelText: l10n.runDetailFieldTitle),
              ),
              TextField(
                controller: notesCtl,
                decoration: InputDecoration(labelText: l10n.runDetailFieldNotes),
                maxLines: 4,
              ),
            ]),
            if (canEditStats) ...[
              const SizedBox(height: 16),
              TextField(
                controller: distanceCtl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: typedDecimalInputFormatters,
                decoration: InputDecoration(
                  labelText: l10n.runDetailFieldDistance,
                  suffixText: UnitFormat.distanceLabel(unit),
                ),
              ),
              const SizedBox(height: 12),
              Text(l10n.runDetailFieldDuration),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: _durationSubField(
                      hoursCtl,
                      'h',
                      l10n.durationFieldHours,
                      hours: true,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _durationSubField(
                      minutesCtl,
                      'm',
                      l10n.durationFieldMinutes,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _durationSubField(
                      secondsCtl,
                      's',
                      l10n.durationFieldSeconds,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            // Marking a run as DNF (Did Not Finish) excludes it from
            // personal-record scoring server-side (the PR trigger drops it
            // on the next refresh). Mirrors the web run-detail edit toggle.
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: dnf,
              onChanged: (v) => setDialogState(() => dnf = v ?? false),
              title: Text(l10n.runDetailMarkDnf),
              subtitle: Text(l10n.runDetailMarkDnfSubtitle),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.runDetailCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.runDetailSave),
          ),
        ],
      ),
      ),
    );
    if (ok != true) return;

    double? newDistance;
    Duration? newDuration;
    if (canEditStats) {
      final parsedDistance = _parseDistanceMetres(distanceCtl.text, unit);
      final parsedDuration = validateManualDuration(
        hoursCtl.text,
        minutesCtl.text,
        secondsCtl.text,
      );
      if (!mounted) return;
      final durationError = parsedDuration.error;
      if (durationError != null) {
        showTopBanner(context, manualDurationErrorText(l10n, durationError));
        return;
      }
      if (parsedDistance == null) {
        showTopBanner(context, l10n.runDetailEditInvalid);
        return;
      }
      final seconds = parsedDuration.seconds!;
      // Only a figure just typed: an older run past the bound keeps its other
      // fields editable.
      final distanceEdited = distanceCtl.text != shownDistance;
      final durationEdited = seconds != shownSeconds;
      final statsEdited = distanceEdited || durationEdited;
      if (statsEdited &&
          isImpossiblyFast(_activityType.name, seconds, parsedDistance)) {
        showTopBanner(context, l10n.manualDurationImpossiblyFast);
        return;
      }
      if (isImplausiblySlow(seconds, parsedDistance) &&
          !await confirmImplausiblySlowDuration(context)) {
        return;
      }
      if (distanceEdited) newDistance = parsedDistance;
      if (durationEdited) newDuration = Duration(seconds: seconds);
    }

    // Match the new web normalisation in `updateRunMetadata` — trim,
    // then drop empty-after-trim keys rather than leaving an empty
    // string behind. Clearing notes via the edit dialog now actually
    // removes `metadata.notes` instead of writing `""`, so render-
    // when-present UI on both platforms stays consistent. Logic is
    // in the pure `applyRunMetadataEdit` helper at the bottom of
    // this file so it can be unit-tested.
    //
    // Only what was changed in the form is written, onto the run as the store
    // has it now: a sync may have brought a crop, or another device's title,
    // while the form stood open.
    // A typed figure is of a run without a track, so one that has gained a
    // track meanwhile keeps its own.
    var figuresRefused = false;
    Run apply(Run stored) {
      figuresRefused = (newDistance != null || newDuration != null) &&
          (stored.track.isNotEmpty ||
              stored.metadata?[MetadataKeys.trackUrl] != trackUrl);
      final was = stored.metadata ?? const <String, dynamic>{};
      final metadata = applyRunMetadataEdit(
        was,
        title: titleCtl.text,
        notes: notesCtl.text,
      );
      void keep(String key) => was.containsKey(key)
          ? metadata[key] = was[key]
          : metadata.remove(key);
      if (titleCtl.text == shownTitle) keep(MetadataKeys.title);
      if (notesCtl.text == shownNotes) keep(MetadataKeys.notes);
      if (dnf != shownDnf) applyDnfFlag(metadata, dnf);
      return _runWith(stored,
          duration: figuresRefused ? null : newDuration,
          distanceMetres: figuresRefused ? null : newDistance,
          metadata: metadata);
    }

    // Fail-closed: if the local write fails, surface it and do NOT push to the
    // server — a phantom server update while the local copy stays stale would
    // leave mobile and server disagreeing.
    final Run saved;
    try {
      saved = await _saveEdit(apply);
    } catch (e) {
      debugPrint('run update failed for ${run.id}: $e');
      if (!mounted) return;
      showTopBanner(context, l10n.runDetailEditFailed);
      return;
    }

    if (figuresRefused && mounted) {
      showTopBanner(context, l10n.runDetailEditFiguresHaveTrack);
    }

    // Push the edit straight away so other clients see it now, not on the
    // next sync cycle: a compare-and-swap of only the changed columns, which
    // never re-uploads the track and never writes over a change another
    // device made since this copy was read (decisions § 2147). L4
    // best-effort and never throws: whatever does not land stays pending for
    // the next sync.
    final api = widget.apiClient;
    if (api != null) {
      await pushPendingRunEdit(api, widget.runStore, saved.id);
    }
  }

  /// The run leaving the parked set starts the sync that compares it.
  Future<void> _retryAlreadyInAccount() async {
    final l10n = AppLocalizations.of(context);
    try {
      await widget.runStore.retryAlreadyInAccount(run.id);
    } catch (e) {
      debugPrint('retry failed for ${run.id}: $e');
      if (mounted) showTopBanner(context, l10n.runDetailEditFailed);
      return;
    }
    if (mounted) setState(() {});
  }

  Future<void> _openRecentlyDeleted() => Navigator.push(
        context,
        MaterialPageRoute<void>(
          settings: ScreenName.recentlyDeleted.settings,
          builder: (_) => RecentlyDeletedScreen(
            api: widget.deletedItemsApi ?? SupabaseDeletedItemsApi(),
            apiClient: widget.apiClient,
            restored: RestoredItems(
                api: widget.apiClient, runStore: widget.runStore),
          ),
        ),
      );

  /// Save [change] and show the run as it was stored. [LocalRunStore.edit]
  /// writes nothing for a run it no longer holds, which happens when this page
  /// stayed open while the run was deleted elsewhere. The runner is told the
  /// edit was not saved rather than shown it as if it was.
  Future<Run> _saveEdit(Run Function(Run stored) change) async {
    var still = true;
    final saved = await widget.runStore.edit(run, (stored) {
      still = _trackIsStill(stored);
      return change(stored);
    });
    if (saved == null) throw StateError('the run is no longer on this phone');
    if (mounted) _takeStored(saved, still: still);
    return saved;
  }

  /// The later of the run's end and its arrival on the server, so a run
  /// imported long after it was run is still waited for.
  DateTime get _segmentsDueFrom {
    final ended = courseRunEndedAt(
      startedAt: run.startedAt,
      duration: run.duration,
      lastFixAt: run.track.isEmpty ? null : run.track.last.timestamp,
    );
    final created = run.createdAt;
    return created != null && created.isAfter(ended) ? created : ended;
  }

  /// The park course self-fix (decisions § 2635): the same local write and
  /// compare-and-swap push as the edit dialog, for the activity type alone.
  /// The server's re-score trigger on activity_type queues the run's segment
  /// match again. True when the local copy was saved.
  Future<bool> _changeActivityType(String type) async {
    final Run saved;
    try {
      saved = await _saveEdit((stored) => _runWith(stored, metadata: {
            ...?stored.metadata,
            MetadataKeys.activityType: type,
          }));
    } catch (e) {
      debugPrint('activity type change failed for ${run.id}: $e');
      return false;
    }
    final api = widget.apiClient;
    if (api != null) {
      await pushPendingRunEdit(api, widget.runStore, saved.id);
    }
    return true;
  }

  Widget _durationSubField(
    TextEditingController ctl,
    String suffix,
    String label, {
    bool hours = false,
  }) {
    // semantics-children: names a field that shows no label or hint of its own
    return Semantics(
      label: label,
      child: TextField(
        controller: ctl,
        keyboardType: TextInputType.number,
        inputFormatters: durationBoxFormatters(hours: hours),
        decoration: InputDecoration(
          isDense: true,
          suffixText: suffix,
        ),
      ),
    );
  }

  static String _distanceToInput(double metres, DistanceUnit unit) {
    if (unit == DistanceUnit.mi) {
      return (metres / _metresPerMile).toStringAsFixed(2);
    }
    return (metres / 1000).toStringAsFixed(2);
  }

  static double? _parseDistanceMetres(String raw, DistanceUnit unit) {
    final v = parseTypedDecimal(raw);
    if (v == null || v <= 0) return null;
    return unit == DistanceUnit.mi ? v * _metresPerMile : v * 1000;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final unit = widget.preferences.unit;

    final signedIn = widget.apiClient?.userId != null;
    return DetailPage(
      title: _title,
      moreTooltip: l10n.runDetailMoreTooltip,
      busyLabel: _deleting ? l10n.runDetailDeleting : null,
      // Edit and Share are the two the runner reaches for; sharing a PR
      // card, saving as a route and the visibility switch sit behind More.
      actions: [
        AppBarAction(
          icon: const Icon(Icons.edit_outlined),
          label: l10n.runDetailEditTooltip,
          onPressed: () => _editFlight.openOnce(() => _editDetails()),
        ),
        AppBarAction(
          icon: const Icon(Icons.share_outlined),
          label: l10n.runDetailShareTooltip,
          onPressed: _sharing ? null : _shareRun,
        ),
        if (_runRecords.isNotEmpty)
          AppBarAction(
            key: const Key('run-detail-share-pr'),
            icon: const Icon(Icons.military_tech),
            label: l10n.runDetailSharePr,
            description: l10n.runDetailSharePrDescription,
            onPressed: _sharing ? null : _sharePrCard,
          ),
        AppBarAction(
          icon: const Icon(Icons.add_road),
          label: l10n.runDetailSaveAsRoute,
          description: l10n.runDetailSaveAsRouteDescription,
          onPressed: () => _routeFlight.openOnce(() => _saveAsRoute()),
        ),
        if (signedIn && _isPublic == false)
          AppBarAction(
            icon: const Icon(Icons.public),
            label: l10n.runDetailMakePublic,
            description: l10n.runDetailMakePublicDescription,
            onPressed: _makePublicFromControl,
          ),
        if (signedIn && _isPublic == true)
          AppBarAction(
            icon: const Icon(Icons.lock_outline),
            label: l10n.runDetailMakePrivate,
            description: _audienceRead
                ? _afterPrivate(l10n) ?? l10n.runDetailMakePrivateDescription
                : l10n.commonLoading,
            onPressed:
                _visibilityBusy || !_audienceRead ? null : _makePrivate,
          ),
        if (_canRecomputeDistance)
          AppBarAction(
            key: const ValueKey('recalculate-distance'),
            icon: const Icon(Icons.straighten),
            label: l10n.runDetailRecalculateDistance,
            description: l10n.runDetailRecalculateDistanceDescription,
            onPressed: _recomputeBusy ? null : _recomputeDistance,
          ),
        AppBarAction(
          icon: const Icon(Icons.delete_outline),
          label: l10n.runDetailDeleteRun,
          destructive: true,
          onPressed: () => _confirmDelete(context),
        ),
      ],
      body: LayoutBuilder(
        builder: (context, viewport) =>
            _buildBody(theme, l10n, unit, viewport.maxHeight),
      ),
    );
  }

  /// The run's name, wrapping, with its DNF and incomplete markers: the
  /// page's heading, which the bar repeats once it scrolls away.
  Widget _buildHero(AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    return DetailHero(
      key: const ValueKey('run-detail-hero'),
      title: _title,
      padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 16, AppInsets.gutter, 0),
      badges: [
        if (_isDnf)
          StatusPill(
            label: l10n.runDetailDnfBadge,
            foreground: scheme.onErrorContainer,
            fill: scheme.errorContainer,
            size: StatusPillSize.compact,
          ),
        if (_isRecoveredUnfinished)
          Tooltip(
            message: l10n.runDetailIncompleteTooltip,
            child: StatusPill(
              label: l10n.runDetailIncompleteBadge,
              foreground: scheme.onTertiaryContainer,
              fill: scheme.tertiaryContainer,
              size: StatusPillSize.compact,
            ),
          ),
      ],
    );
  }

  Widget _buildBody(ThemeData theme, AppLocalizations l10n, DistanceUnit unit,
      double viewportHeight) {
    final hasMap =
        run.track.isNotEmpty || _linkedRoute != null || _awaitsTrack;
    final sections = _buildSections(theme, l10n, unit);
    // Expanded (>= 840dp — a landscape tablet) mirrors the web run-detail
    // composition: the map as a full-height left pane (~55%) with the
    // sections scrolling beside it, instead of a 280dp strip that pushes
    // every stat below the fold. Compact and medium keep the stacked list.
    if (hasMap && widthClassOf(context) == WidthClass.expanded) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 11,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _buildMapStack(l10n)),
                ?_buildMapOptionsRow(l10n),
                ?_buildSegmentCard(),
              ],
            ),
          ),
          Expanded(flex: 9, child: SectionScrollView(children: sections)),
        ],
      );
    }
    final mapHeight = detailMapHeight(viewportHeight);
    return SectionScrollView(
      children: [
        // Map: show the recorded track if we have one; otherwise fall back
        // to the linked route's planned path. Manual-entry runs with no
        // route attached skip the map entirely.
        if (hasMap)
          // Keep the map alive across the page scroll. A bare list child is
          // disposed once it scrolls past the cache extent, tearing down the
          // FlutterMap + MapController; scrolling back rebuilt it from
          // scratch — a visible tile reload plus a jank spike. Keeping it
          // alive also pauses its pulse ticker while off-screen.
          KeepAliveChild(
            child: SizedBox(
              height: mapHeight,
              child: _buildMapStack(l10n),
            ),
          ),
        if (hasMap) ?_buildMapOptionsRow(l10n),
        if (hasMap) ?_buildSegmentCard(),
        ...sections,
      ],
    );
  }

  /// Whether the line the map draws carries enough timing for the pace
  /// colours toggle to mean anything — a matched line or an import can lack
  /// it, and a toggle that changes nothing is worse than none.
  bool get _mapTrackHasTiming =>
      _mapTrack.where((w) => w.timestamp != null).take(2).length == 2;

  /// The tapped stretch's stats, drawn under the map rather than over it: an
  /// overlay covered the basemap credit (§ 491) and sat under the replay
  /// button (#1300 § 2).
  Widget? _buildSegmentCard() {
    final segment = _selectedSegment;
    if (segment == null) return null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppInsets.gutter, 8, AppInsets.gutter, 0),
      child: _SegmentStatsCard(
        key: const ValueKey('run-detail-segment-card'),
        segment: segment,
        unit: widget.preferences.unit,
        onDismiss: () => setState(() => _selectedSegment = null),
      ),
    );
  }

  /// The map's place before there is a line to draw on it.
  Widget _buildMapWaiting(AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      key: const Key('run-detail-map-waiting'),
      color: scheme.surfaceContainerHighest,
      child: Center(
        child: _trackFetchFailed
            ? SingleChildScrollView(
                child: AppErrorState(
                  message: l10n.runDetailGpsUnavailable,
                  onRetry: _maybeFetchTrack,
                ),
              )
            : MapOverlayChip(
                label: l10n.runDetailLoadingGps,
                leading: const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
      ),
    );
  }

  Widget _buildMapStack(AppLocalizations l10n) {
    if (_awaitsTrack && _linkedRoute == null) return _buildMapWaiting(l10n);
    return _buildMapLayers(l10n);
  }

  /// What the reader can ask of the map and how its line was matched, in one
  /// row under the map: only the round stack floats on it (rules 3 and 4,
  /// issue #1631).
  Widget? _buildMapOptionsRow(AppLocalizations l10n) {
    final match = _buildMatchStatus();
    if (match == null && !_mapTrackHasTiming) return null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 8, AppInsets.gutter, 0),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ?match,
            if (_mapTrackHasTiming) ...[
              wrappingFilterChip(
                label: l10n.runDetailMapPaceColours,
                selected: _colourByPace,
                onSelected: (v) => setState(() => _colourByPace = v),
              ),
              if (_colourByPace) const _MapPaceLegend(),
            ],
          ],
        ),
      ),
    );
  }

  Widget? _buildMatchStatus() {
    final kind = matchPillKind(_matchInfo, offline: _matchOffline);
    if (kind == MatchPillKind.hidden) return null;
    return _MatchStatusPill(
      kind: kind,
      // RLS on `run_matched_tracks` only returns the row to the owner, so a
      // non-null `_matchInfo` already implies the viewer is the owner. The
      // RPC self-gates with 42501 anyway.
      onRematch: widget.apiClient == null ? null : _handleRematch,
      busy: _rematchBusy,
    );
  }

  Widget _buildMapLayers(AppLocalizations l10n) {
    return Stack(
      children: [
        ValueListenableBuilder<int?>(
          valueListenable: _replayIndex,
          builder: (context, replayIndex, _) {
            // Prefer the matched line when the worker has
            // produced one. Stats (splits, elevation, HR
            // zones) keep deriving from the raw `run.track`
            // because those are properties of what the
            // runner did, not how the projected line is
            // drawn — switching the visual layer must not
            // alter the numbers. The "Show raw GPS track"
            // preference forces the raw line for verification.
            final mapTrack = _mapTrack;
            // The replay index advances over [_line], but
            // the line on screen is `mapTrack` — the matched
            // line when the worker produced one, with a
            // different length + coords. Feed the dot a point
            // and index that both reference the DISPLAYED
            // track so the smoothed-dot snap lands it on the
            // rendered polyline (same reasoning as the
            // `hoverIdx` gate below). Identity remap when the
            // map is showing the raw track.
            final dotIndex = replayDotIndex(
              replayIndex,
              _line.length,
              mapTrack.length,
            );
            return LiveRunMap(
              track: mapTrack,
              plannedRoute: mapTrack.isEmpty
                  ? _linkedRoute?.waypoints
                  : null,
              followRunner: false,
              onReplay: run.track.length >= 2 ? _toggleReplay : null,
              replaying: _replayController?.isAnimating == true,
              finishedRun: true,
              colourByPace: _colourByPace,
              currentPosition:
                  dotIndex != null ? mapTrack[dotIndex] : null,
              // Authoritative index for the smoothed-dot
              // snap — loop routes (start == end coord)
              // need the explicit index, otherwise the
              // lat/lng scan would return the start point
              // for every end-of-track scrub.
              currentPositionIndex: dotIndex,
              showDecorations: mapTrack.isNotEmpty,
              useMilesForDecorations:
                  widget.preferences.unit == DistanceUnit.mi,
              totalDistanceM: run.distanceMetres,
              onSegmentSelect: mapTrack.isNotEmpty
                  ? (seg) => setState(() => _selectedSegment = seg)
                  : null,
              // Linked cursor: paints a pulsing marker at
              // the elevation chart's current pointer index
              // on the live track. Gated on index alignment —
              // the chart reads the line ([_altitudeTrack]),
              // but the map sometimes shows the matched track,
              // which has a different index space. The sidecar
              // line and the raw view are the line point for
              // point.
              hoverIdx: !identical(mapTrack, _matchInfo?.track) &&
                      mapTrack.length == _line.length
                  ? _chartHoverIdx
                  : null,
            );
          },
        ),
        if (_loadingTrack)
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: Align(
              alignment: AlignmentDirectional.topEnd,
              child: MapOverlayChip(
                label: l10n.runDetailLoadingGps,
                leading: const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
          ),
        if (_trackFetchFailed && run.track.isEmpty)
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: Align(
              alignment: AlignmentDirectional.topEnd,
              child: MapOverlayChip(
                label: l10n.runDetailGpsUnavailable,
                leading: Icon(Icons.cloud_off,
                    size: 14, color: Theme.of(context).colorScheme.outline),
              ),
            ),
          ),
      ],
    );
  }

  List<Widget> _buildSections(
      ThemeData theme, AppLocalizations l10n, DistanceUnit unit) {
    final blockedReason = widget.runStore.blockedReason(run.id);
    final secondaryStats = _secondaryStatCells(l10n, unit);
    final milestone = _milestone;
    return [
      _buildHero(l10n),
      if (_mapLost)
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppInsets.gutter, 16, AppInsets.gutter, 0),
          child: Text(
            l10n.runDetailMapFileMissing,
            key: const Key('run-detail-map-missing'),
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      // Never beside a blocked sync or a DNF: Grisnir stays out of every
      // failure state.
      if (milestone != null &&
          blockedReason == null &&
          !_isDnf &&
          mascotShown())
        Padding(
          padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 16, AppInsets.gutter, 0),
          child: GrisnirMilestone(kind: milestone),
        ),
      if (blockedReason != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 16, AppInsets.gutter, 0),
          child: _BlockedPushCard(
            reason: blockedReason,
            waypoints: run.track.length,
            busy: _droppingTrack || _keeping || _deleting,
            onExport: _exportBeforeDrop,
            onDropTrack: _confirmDropTrack,
            onKeep: _keepDeletedElsewhere,
            onRetry: _retryAlreadyInAccount,
            onOpenDeleted: _openRecentlyDeleted,
            onDelete: () => _confirmDelete(context),
            onEdit: run.track.isEmpty
                ? () => _editFlight.openOnce(() => _editDetails())
                : null,
          ),
        ),

      // Auto-link suggestion: only renders when run.routeId is null
      // AND the track confidently overlaps a saved route. Same
      // policy as web: dismissable, one-tap link.
      if (_suggestedRoute != null && run.routeId == null)
        Padding(
          padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 16, AppInsets.gutter, 0),
          child: _RouteSuggestBanner(
            routeName: _suggestedRoute!.name,
            onLink: _linkingRoute ? null : () => _linkRoute(_suggestedRoute!),
            onDismiss: () => setState(() => _suggestedRoute = null),
          ),
        )
      else if (_routeChoices.length > 1 && run.routeId == null)
        Padding(
          padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 16, AppInsets.gutter, 0),
          child: _RouteChoiceBanner(
            routes: _routeChoices,
            unit: unit,
            onPick: _linkingRoute ? null : _linkRoute,
            onDismiss: () => setState(() => _routeChoices = const []),
          ),
        ),

      // Activity type + notes
      Padding(
        padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 16, AppInsets.gutter, 0),
        child: Row(
          children: [
            Icon(_activityType.icon, size: 18, color: theme.colorScheme.outline),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                activityTypeLabel(l10n, _activityType),
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            if (_discipline case final discipline?) ...[
              const SizedBox(width: 8),
              Icon(Icons.terrain, size: 16, color: theme.colorScheme.outline),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  disciplineLabel(l10n, discipline),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      ?_buildVisibilityChip(theme, l10n),

      if (_notes.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 8, AppInsets.gutter, 0),
          child: Text(_notes, style: theme.textTheme.bodyMedium),
        ),

      ..._buildGuidedRun(theme, l10n),

      // Primary stats. For runs with no GPS track (manual entries, summary
      // imports) the "Moving" column is dropped — it's identical to "Time".
      Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppInsets.gutter, vertical: 20),
        child: StatGrid(
          cells: [
            StatTile.large(
              label: l10n.runStatDistance,
              value: UnitFormat.distanceValue(run.distanceMetres, unit),
              unit: UnitFormat.distanceLabel(unit),
            ),
            StatTile.large(
              label: l10n.runStatTime,
              value: _formatDuration(run.duration),
            ),
            if (_showMovingTime)
              StatTile.large(
                label: l10n.runStatMoving,
                value: _formatDuration(_movingTime),
              ),
            StatTile.large(
              label: _activityType.usesSpeed
                  ? l10n.runStatAvgSpeed
                  : l10n.runStatPace,
              value: _activityType.usesSpeed
                  ? UnitFormat.speed(_movingPaceSecPerKm, unit)
                  : UnitFormat.pace(_movingPaceSecPerKm, unit),
              unit: _activityType.usesSpeed
                  ? UnitFormat.speedLabel(unit)
                  : UnitFormat.paceLabel(unit),
            ),
          ],
        ),
      ),

      if (_recordedDistanceM != null)
        Padding(
          key: const ValueKey('distance-recorded-note'),
          padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 0, AppInsets.gutter, 12),
          child: Text(
            l10n.runDetailOriginallyRecorded(
                UnitFormat.distance(_recordedDistanceM!, unit)),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),

      // Secondary stats
      if (secondaryStats.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 0, AppInsets.gutter, 16),
          child: StatGrid(cells: secondaryStats),
        ),
      if (_ageGradeFailed)
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppInsets.gutter, 0, AppInsets.gutter, 16),
          child: AppErrorState.inline(
            key: const Key('runDetailAgeGradeError'),
            message: l10n.dashboardAgeGradesLoadFailed,
            onRetry: _loadViewerInputs,
          ),
        ),

      const Divider(),

      // Route comparison — show PB and attempt history when this run
      // was done on a saved route.
      ..._buildRouteComparison(theme, l10n, unit),

      // Elevation chart
      if (_hasElevationProfile) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 16, AppInsets.gutter, 8),
          child: Text(l10n.runDetailSectionElevation,
              style: theme.textTheme.titleMedium),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppInsets.gutter),
          child: ElevationChart(
            track: _altitudeTrack,
            theme: theme,
            unit: unit,
            totalGainM: _hasElevation ? _elevationGain : null,
            onHoverIdx: (idx) =>
                setState(() => _chartHoverIdx = idx),
          ),
        ),
        const SizedBox(height: 16),
        const Divider(),
      ],

      // Laps
      if (_laps.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 16, AppInsets.gutter, 8),
          child: Text(l10n.runDetailSectionLaps,
              style: theme.textTheme.titleMedium),
        ),
        ..._buildLaps(theme, l10n, unit),
        const Divider(),
      ],

      // Running Dynamics — Garmin HRM-Pro / Run pod metrics off an
      // imported FIT session (persona round-5 garmin F2).
      if (_buildRunningDynamics(theme, l10n).isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 16, AppInsets.gutter, 8),
          child: Text(l10n.runDetailSectionRunningDynamics,
              style: theme.textTheme.titleMedium),
        ),
        ..._buildRunningDynamics(theme, l10n),
        const Divider(),
      ],

      // Best efforts — auto-detect fastest 1k, 1mi, 5k, 10k, HM, M
      if (run.track.length >= 2) ...[
        ..._buildBestEfforts(theme, l10n, unit),
      ],

      // Structured-workout review — only when the recorder linked
      // this run to a planned plan_workouts row.
      WorkoutReviewSection(metadata: run.metadata),

      // Race-strategy review — only when the run was recorded under a
      // pacing strategy this build can read (metadata.pacing_strategy).
      PacingStrategySection(
          metadata: run.metadata, track: _line, unit: unit),

      // HR zone breakdown — only when the track carries per-point bpm
      // (Strava streams, FIT/TCX imports, future watch recorders).
      ..._buildHrZoneBreakdown(theme, l10n),

      // Splits — only when there's a track to compute them from.
      if (run.track.length >= 2) ...[
        Padding(
          key: const Key('run-detail-splits-title'),
          padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 16, AppInsets.gutter, 8),
          child: Text(l10n.runDetailSectionSplits,
              style: theme.textTheme.titleMedium),
        ),
        ..._buildSplits(theme, l10n, unit),
      ],

      // Segment efforts, timed by the server on the run's linked route and on
      // the catalogue (decisions § 3011).
      if (widget.apiClient != null) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 16, AppInsets.gutter, 8),
          child: Text(l10n.runDetailSectionSegments,
              style: theme.textTheme.titleMedium),
        ),
        RunSegmentEfforts(
          api: widget.apiClient!,
          runId: run.id,
          routeId: run.routeId,
          refresh: _courseLinkChecks + _parkCourseClaims + _parkCourseRefresh,
          routeLinks: _routeLinks,
          hasTrack: runLeavingPhone(run).track.isNotEmpty ||
              run.metadata?[MetadataKeys.trackUrl] != null && !_mapLost,
          dueFrom: _segmentsDueFrom,
        ),
      ],

      // Local RunDetail only opens runs owned by the viewer, so the
      // viewer is also the run owner — gates "delete any comment".
      if (widget.apiClient != null && widget.apiClient!.userId != null) ...[
        RunPlanLinkPrompt(
          load: () => _training.fetchLinkCandidates(run.id),
          link: (workoutId) => _training.markCompleted(workoutId, run.id),
          dismiss: (workoutId) =>
              _training.dismissLinkCandidate(workoutId, run.id),
        ),
        RunRaceSection(
          service: _raceService,
          runId: run.id,
          startedAt: run.startedAt.toUtc().toIso8601String(),
          distanceM: run.distanceMetres,
          track: runLeavingPhone(run).track,
        ),
        RunParkCourseChips(
          api: widget.apiClient!,
          runId: run.id,
          refresh: _parkCourseRefresh,
          onClaimed: () {
            if (mounted) setState(() => _parkCourseClaims++);
          },
          routeLinks: _routeLinks,
          onLinkCheck: () {
            if (mounted) setState(() => _courseLinkChecks++);
          },
        ),
        RunParkCourseAttempts(
          api: widget.apiClient!,
          runId: run.id,
          unit: unit,
          activityType: run.metadata?[MetadataKeys.activityType] as String?,
          metadata: run.metadata,
          endedAt: courseRunEndedAt(
            startedAt: run.startedAt,
            duration: run.duration,
            lastFixAt: run.track.isEmpty ? null : run.track.last.timestamp,
          ),
          onCourseTimeLanded: () {
            if (mounted) setState(() => _parkCourseRefresh++);
          },
          timesRefresh: _parkCourseClaims,
          linkRefresh: _courseLinkChecks,
          onChangeActivityType: _changeActivityType,
          isPrivate:
              _visibility == AudienceLevel.private && !_audienceUnknown,
          boardPromptDismissed: widget.preferences.boardPromptDismissed(run.id),
          onMakePublic: _makePublicFromControl,
          onDismissBoardPrompt: _dismissBoardPrompt,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: RunGearChips(
            api: widget.apiClient!,
            runId: run.id,
            runOwnerId: widget.apiClient!.userId!,
          ),
        ),
        RunSocialSection(
          api: widget.apiClient!,
          runId: run.id,
          runOwnerId: widget.apiClient!.userId,
        ),
        RunPhotos(
          api: widget.apiClient!,
          runId: run.id,
          runOwnerId: widget.apiClient!.userId!,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FundraiserSection(social: _social, runId: run.id),
        ),
      ],

      const SizedBox(height: 32),
    ];
  }

  /// The secondary-stat cells this run actually has a value for, in display
  /// order. Empty when it has none, which is what lets the caller drop the
  /// section rather than draw an empty frame.
  ///
  /// Built as a list rather than gated as a block because only three of these
  /// come off the geometry: the elevation pair and the grade-adjusted pace.
  /// Calories, steps, cadence, average heart rate, HR coverage and age grade
  /// are read off the row and the metadata bag, and are no less true of a run
  /// with no track — a Health Connect import writes `avg_bpm` with an empty
  /// track, and a manual entry has no track at all. Gating the whole grid on
  /// `run.track` hid all six of those for a reason that had nothing to do with
  /// any of them. Web's `/runs/[id]` has always gated per cell; this mirrors it.
  List<Widget> _secondaryStatCells(AppLocalizations l10n, DistanceUnit unit) {
    final calories = _estimatedCalories;
    final hrCoverage = _hrCoveragePercent;
    final avgBpm = _avgBpm;
    final ageGrade = _ageGrade;
    return [
      if (_hasElevation) ...[
        StatTile.small(
          icon: Icons.trending_up,
          label: l10n.runDetailStatElevGain,
          value: UnitFormat.elevation(_elevationGain, unit),
        ),
        StatTile.small(
          icon: Icons.trending_down,
          label: l10n.runDetailStatElevLoss,
          value: UnitFormat.elevation(_elevationLoss, unit),
        ),
      ],
      if (_showGradeAdjustedPace)
        StatTile.small(
          icon: Icons.terrain,
          label: l10n.runDetailStatGradeAdjPace,
          value:
              '${UnitFormat.pace(_gradeAdjustedPaceSecPerKm!.toDouble(), unit)} ${UnitFormat.paceLabel(unit)}',
        ),
      // `estimateRunCalories` answers 0 for a distance it cannot use and for a
      // product past the range both platforms share, so the pref alone is not
      // a datum test: a run stopped before it moved would report "0 kcal" as
      // if that were the estimate. Web gates on the same `> 0`.
      if (_showCalories && calories > 0)
        StatTile.small(
          icon: Icons.local_fire_department,
          label: l10n.runStatCalories,
          value: '$calories ${l10n.runUnitKcal}',
        ),
      if (_steps > 0)
        StatTile.small(
          icon: Icons.directions_walk,
          label: l10n.runStatSteps,
          value: '$_steps',
        ),
      if (_cadence > 0)
        StatTile.small(
          icon: Icons.speed,
          label: l10n.runStatCadence,
          value: '$_cadence ${l10n.runUnitSpm}',
        ),
      if (avgBpm > 0)
        StatTile.small(
          icon: Icons.favorite,
          label: l10n.runDetailStatAvgHr,
          value: '$avgBpm ${l10n.runUnitBpm}',
        ),
      if (avgBpm > 0 && hrCoverage != null && hrCoverage < 100)
        StatTile.small(
          icon: Icons.monitor_heart,
          label: l10n.runDetailStatHrCoverage,
          value: l10n.runDetailHrCoveragePercent(hrCoverage),
        ),
      if (avgBpm <= 0 && hrCoverage != null)
        StatTile.small(
          icon: Icons.monitor_heart,
          label: l10n.runDetailStatAvgHr,
          value: l10n.runDetailHrCoverageOnly(hrCoverage),
        ),
      if (ageGrade != null)
        StatTile.small(
          icon: Icons.emoji_events,
          label: metricText(l10n, Metric.ageGrade),
          value: ageGrade,
        ),
    ];
  }

  ActivityType get _activityType =>
      ActivityType.fromName(run.metadata?[MetadataKeys.activityType] as String?);

  bool get _hasElevation =>
      _altitudeTrack.any((w) => w.elevationMetres != null);

  /// One altitude is a point, not a profile — the same
  /// [minElevationSamples] floor [elevationSeries] applies.
  bool get _hasElevationProfile =>
      _altitudeTrack
          .where((w) => w.elevationMetres?.isFinite ?? false)
          .take(minElevationSamples)
          .length ==
      minElevationSamples;

  List<Map<String, dynamic>> get _laps {
    final laps = run.metadata?[MetadataKeys.laps];
    if (laps is List) return List<Map<String, dynamic>>.from(laps);
    return const [];
  }

  /// The guided-run library id this run was recorded under, or null when no
  /// coach script was armed. Owner-only — `public_runs` strips the key
  /// (migration `20270627000001`), so the public twin can never see it.
  String? get _guidedRunId {
    final raw = run.metadata?[MetadataKeys.guidedRunId];
    if (raw is! String || raw.trim().isEmpty) return null;
    return raw.trim();
  }

  /// What the imported watch file called this run (trail, treadmill, track),
  /// shown beside the activity type.
  Discipline? get _discipline =>
      runDiscipline(run.metadata?[MetadataKeys.subSport]);

  // Garmin Running Dynamics off an imported FIT session — only the
  // sub-fields the watch recorded are present.
  Map<String, dynamic>? get _runningDynamics {
    final rd = run.metadata?[MetadataKeys.runningDynamics];
    return rd is Map ? Map<String, dynamic>.from(rd) : null;
  }

  List<Widget> _buildLaps(
      ThemeData theme, AppLocalizations l10n, DistanceUnit unit) {
    // Canonical per-lap shape (`docs/backend/metadata.md` § laps):
    //   { index, start_offset_s, distance_m, duration_s }
    // `distance_m` and `duration_s` are the *per-lap* deltas, not the
    // cumulative totals — display each lap's own work, not running totals.
    return _laps.map((lap) {
      final number = (lap['index'] as num).toInt();
      final distM = (lap['distance_m'] as num).toDouble();
      final durS = (lap['duration_s'] as num).toInt();
      return ListTile(
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.tertiaryContainer,
          child: Icon(Icons.flag_outlined, size: 18, color: theme.colorScheme.tertiary),
        ),
        title: Text(l10n.runDetailLapNumber(number)),
        subtitle: Text(UnitFormat.distance(distM, unit)),
        trailing: Text(
          _formatDuration(Duration(seconds: durS)),
          style: theme.textTheme.titleMedium,
        ),
      );
    }).toList();
  }

  /// Names the guided run this recording was scripted by, resolved through
  /// the library for the ACTIVE locale so the reader sees the same title the
  /// picker offered them.
  ///
  /// The library is versioned in code, so an id it no longer answers to is a
  /// real state: a run recorded under a workout a later build renamed or
  /// dropped. That says so rather than self-hiding — the run WAS coached, and
  /// erasing the fact because we can no longer name the script would make the
  /// app's own record of the run change between builds. The slug itself is
  /// never rendered; it is an internal identifier and means nothing to a
  /// reader.
  List<Widget> _buildGuidedRun(ThemeData theme, AppLocalizations l10n) {
    final id = _guidedRunId;
    if (id == null) return const [];
    final guided = findGuidedRun(l10n, id);
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 8, AppInsets.gutter, 0),
        child: guided == null
            ? Row(
                children: [
                  Icon(Icons.headset_mic_outlined,
                      size: 16, color: theme.colorScheme.outline),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      l10n.runDetailGuidedRunUnavailable,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              )
            : Align(
                alignment: AlignmentDirectional.centerStart,
                child: wrappingActionChip(
                  leading: const Icon(Icons.headset_mic_outlined, size: 16),
                  label: l10n.runDetailGuidedRun(guided.title),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      settings: ScreenName.guidedRunDetail.settings,
                      builder: (_) => GuidedRunDetailScreen(run: guided),
                    ),
                  ),
                ),
              ),
      ),
    ];
  }

  List<Widget> _buildRunningDynamics(ThemeData theme, AppLocalizations l10n) {
    final rd = _runningDynamics;
    if (rd == null) return const [];
    final rows = <Widget>[];
    void addRow(String label, Object? value, String Function(num) format) {
      if (value is! num) return;
      rows.add(ListTile(
        dense: true,
        title: Text(label),
        trailing: Text(format(value), style: theme.textTheme.titleMedium),
      ));
    }

    addRow(l10n.runDetailDynVerticalOsc, rd['vertical_oscillation_mm'],
        (v) => '$v mm');
    addRow(l10n.runDetailDynGroundContact, rd['gct_ms'], (v) => '$v ms');
    addRow(l10n.runDetailDynStrideLength, rd['stride_length_m'],
        (v) => UnitFormat.strideLength(
            v.toDouble(), widget.preferences.unit));
    addRow(l10n.runDetailDynAvgPower, rd['power_w'], (v) => '$v W');
    return rows;
  }

  /// Moving time — elapsed with stops excluded, derived from the GPS track.
  /// Falls back to the full duration when the track is missing or too
  /// sparse to compute a meaningful value (e.g. imported runs without GPS).
  Duration get _movingTime {
    _resetStatsCacheIfStale();
    return _cachedMovingTime ??= _computeMovingTime();
  }

  Duration _computeMovingTime() {
    if (run.track.length < 2) return run.duration;
    final computed = movingTimeOf(run.track);
    if (computed.inSeconds == 0) return run.duration;
    return computed;
  }

  /// Whether to render the "Moving" stat cell. Hidden when the value is
  /// going to equal the total duration anyway — either because there's no
  /// GPS track to compute it from, or because the runner never stopped.
  /// Avoids a fourth stat cramping the row on a phone.
  bool get _showMovingTime {
    if (run.track.length < 2) return false;
    return _movingTime.inSeconds != run.duration.inSeconds;
  }

  double? get _movingPaceSecPerKm {
    if (run.distanceMetres < 10) return null;
    final seconds = _movingTime.inSeconds;
    if (seconds < 1) return null;
    return seconds / (run.distanceMetres / 1000);
  }

  /// Grade-adjusted pace (sec/km) — effort-equivalent flat pace over hilly
  /// terrain (Minetti 2002). Null on flat runs / tracks without elevation.
  /// Cached behind a checked-flag (not `??=`) because null is a valid result
  /// the haversine walk shouldn't repeat — `_showGradeAdjustedPace` and the
  /// stat cell both read it each build.
  int? get _gradeAdjustedPaceSecPerKm {
    _resetStatsCacheIfStale();
    if (!_gapCacheChecked) {
      _cachedGap = gradeAdjustedPaceSecPerKm(_altitudeTrack);
      _gapCacheChecked = true;
    }
    return _cachedGap;
  }

  /// Only surface GAP when it differs from the run's average pace by a margin
  /// worth showing — a near-flat run's GAP is the raw pace, so the extra tile
  /// would just be noise. 2 s/km threshold.
  bool get _showGradeAdjustedPace {
    final gap = _gradeAdjustedPaceSecPerKm;
    final raw = _movingPaceSecPerKm;
    if (gap == null || raw == null) return false;
    return (gap - raw).abs() >= 2;
  }

  /// Universal `show_calories` pref (default on) — a weight-conscious runner
  /// can suppress the estimate (which silently assumes 70 kg when no body
  /// weight is set). Mirrors web's `/runs/[id]` gate: shown unless the pref
  /// is explicitly `false`.
  bool get _showCalories =>
      widget.settingsSync?.service?.effective<bool>(SettingsKeys.showCalories) !=
      false;

  double get _elevationGain {
    _resetStatsCacheIfStale();
    return _cachedElevationGain ??= _computeElevationGain();
  }

  // The shared helper, not a third copy of the arithmetic: it carries the last
  // reading across an altitude dropout and gates on the noise band its
  // altitude source earns (core_models' `run_altitude.dart`), so the number here matches
  // what save-as-route writes and what web reports.
  double _computeElevationGain() =>
      computeRunElevationGain(run.track, run.source);

  /// The altitude series the climb, the profile and grade-adjusted pace read:
  /// the anchored barometer when the phone had one, else the GPS altitude.
  List<Waypoint> get _altitudeTrack {
    _resetStatsCacheIfStale();
    return _cachedAltitudeTrack ??= runAltitude(run.track, run.source).track;
  }

  double get _elevationLoss {
    _resetStatsCacheIfStale();
    return _cachedElevationLoss ??= _computeElevationLoss();
  }

  // The shared helper, gated the same way as the gain shown beside it.
  double _computeElevationLoss() =>
      computeRunElevationLoss(run.track, run.source);

  // Calorie estimate routes through the shared pure helper in
  // `lib/calories.dart` (mirrored byte-for-byte to web's
  // `apps/web/src/lib/runs/calories.ts`) so the formula stays in lockstep
  // across surfaces. Applies the cross-formula female calibration
  // when `_viewerGender == 'female'` (loaded in initState). Persona-
  // hunt Round 3 finding Woman #5 + ADR §77.
  int get _estimatedCalories => estimateRunCalories(
        distanceM: run.distanceMetres,
        weightKg: widget.preferences.bodyWeightKg,
        activityKcalPerKgPerKm: _activityType.kcalPerKgPerKm,
        gender: _viewerGender,
      );

  int get _steps {
    final s = run.metadata?[MetadataKeys.steps];
    if (s is int) return s;
    if (s is num) return s.toInt();
    return 0;
  }

  /// Average cadence in steps-per-minute. Prefers a directly-reported
  /// value (`metadata.cadence_spm`, written by the Garmin FIT importer
  /// which has no pedometer step count — persona #17), then falls back
  /// to `steps / moving_time_minutes`. Mirrors the web `avgCadence` at
  /// `apps/web/src/routes/runs/[id]/+page.svelte`. Returns 0 when the
  /// input is too thin to compute meaningfully (no stored cadence, no
  /// steps, or under 30 s of moving time) so the tile collapses to
  /// "0 spm" instead of misreporting.
  int get _cadence {
    final stored = run.metadata?[MetadataKeys.cadenceSpm];
    if (stored is num && stored > 0) return stored.round();
    final steps = _steps;
    final movingSeconds = _movingTime.inSeconds;
    if (steps <= 0 || movingSeconds < 30) return 0;
    return (steps / (movingSeconds / 60)).round();
  }

  /// Average heart rate in BPM. Watch apps (watch_ios, watch_wear) write
  /// this during a run; the phone's own `run_recorder` doesn't populate
  /// it today (no BLE strap integration on mobile_android yet). Returns
  /// 0 when absent so the tile renders conditionally.
  int get _avgBpm {
    final v = run.metadata?[MetadataKeys.avgBpm];
    if (v is int) return v;
    if (v is num) return v.round();
    return 0;
  }

  /// Share of the run's ACTIVE time the heart-rate sensor was delivering, as
  /// whole percent, or null when the run carries no such record.
  ///
  /// The Wear recorder suppresses `avg_bpm` below 0.5 coverage — a mean over
  /// less of the run than not is not the run's average (decisions § 1083) —
  /// so a run carrying this key and NO average is a suppressed average, which
  /// this screen used to render exactly as it renders a run recorded with no
  /// strap at all. Absent is unmeasured, never zero: a run predating the field
  /// omits the key, while a genuine 0 means heart rate was enabled and
  /// delivered nothing.
  int? get _hrCoveragePercent {
    final v = run.metadata?[MetadataKeys.hrCoverage];
    if (v is! num) return null;
    final d = v.toDouble();
    if (!d.isFinite || d < 0 || d > 1) return null;
    return (d * 100).round();
  }

  /// Age grade shown on the secondary-stat tile. Prefers a metadata.age_grade
  /// string a run from the retired parkrun import still carries; otherwise
  /// computes it for any standard
  /// race distance from the runner's DOB + sex + distance + duration via the
  /// shared age_grade helper (twin of web). Null when neither is available.
  /// See metadata.md + docs/features/age_grade.md.
  String? get _ageGrade {
    final v = run.metadata?[MetadataKeys.ageGrade];
    if (v is String && v.trim().isNotEmpty) return v.trim();
    final result = ageGradeForRun(
      activityType: run.metadata?[MetadataKeys.activityType] as String?,
      distanceM: run.distanceMetres,
      durationSec: run.duration.inSeconds.toDouble(),
      dobIso: _viewerDob,
      runStartIso: run.startedAt.toIso8601String(),
      sex: _viewerGender,
    );
    return result != null ? formatAgeGradePercent(result.percent) : null;
  }

  String? get _viewerDob =>
      widget.settingsSync?.service?.effective<String>(SettingsKeys.dateOfBirth);

  bool get _ageGradeFailed =>
      _ageGrade == null &&
      ageGradeUnread(
        activityType: run.metadata?[MetadataKeys.activityType] as String?,
        distanceM: run.distanceMetres,
        durationSec: run.duration.inSeconds.toDouble(),
        dobIso: _viewerDob,
        dobUnread: _dobUnread,
        runStartIso: run.startedAt.toIso8601String(),
        sex: _viewerGender,
        sexUnread: _sexUnread,
      );

  static const _bestEffortDistances = <String, double>{
    '1 km': 1000,
    '1 mi': 1609.344,
    '5 km': 5000,
    '10 km': 10000,
    'Half Marathon': 21097,
    'Marathon': 42195,
  };

  List<MapEntry<String, Duration>> get _bestEfforts {
    _resetStatsCacheIfStale();
    return _cachedBestEfforts ??= _computeBestEfforts();
  }

  List<MapEntry<String, Duration>> _computeBestEfforts() {
    final out = <MapEntry<String, Duration>>[];
    for (final e in _bestEffortDistances.entries) {
      final best = fastestWindowOf(_line, e.value);
      if (best != null) out.add(MapEntry(e.key, best));
    }
    return out;
  }

  List<Widget> _buildBestEfforts(
      ThemeData theme, AppLocalizations l10n, DistanceUnit unit) {
    final efforts = _bestEfforts;
    if (efforts.isEmpty) return const [];

    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 16, AppInsets.gutter, 8),
        child: Text(l10n.runDetailSectionBestEfforts,
            style: theme.textTheme.titleMedium),
      ),
      ...efforts.map((e) {
        final paceSecPerKm =
            e.value.inSeconds / (_bestEffortDistances[e.key]! / 1000);
        return ListTile(
          leading: CircleAvatar(
            backgroundColor: theme.colorScheme.tertiaryContainer,
            child: Icon(Icons.emoji_events,
                size: 18, color: theme.colorScheme.tertiary),
          ),
          title: Text(bestEffortDistanceLabel(l10n, e.key)),
          subtitle: Text(_activityType.usesSpeed
              ? '${UnitFormat.speed(paceSecPerKm, unit)} ${UnitFormat.speedLabel(unit)}'
              : '${UnitFormat.pace(paceSecPerKm, unit)} ${UnitFormat.paceLabel(unit)}'),
          trailing: Text(
            _formatDuration(e.value),
            style: theme.textTheme.titleMedium,
          ),
        );
      }),
      const Divider(),
    ];
  }

  List<Widget> _buildRouteComparison(
      ThemeData theme, AppLocalizations l10n, DistanceUnit unit) {
    if (run.routeId == null) return const [];

    final scored = _routeAttempts;
    if (scored == null) return const [];
    bool covers(Run r) => r.id == run.id && scored[r.id]?.scored != true
        ? _coversRouteHere ?? false
        : scored[r.id]?.isAttempt ?? false;
    final me = RouteHistoryRun.fromRun(run, coversRoute: covers(run));
    final thisActivity = me.activityType ?? 'run';
    // Reads the full-history index so the route PB isn't lost once the run
    // store windows — only routeId / distance / activityType / duration / id
    // are used, all carried by the summary (no track, no detail nav here).
    final attempts = qualifyingAttempts(
        me,
        widget.runStore.summaryRuns
            .map((r) => RouteHistoryRun.fromRun(r, coversRoute: covers(r))));
    final summary = summariseHistory(run.id, attempts);
    if (summary == null) return const [];

    final isBest = summary.isPb;

    final routeName = _linkedRoute?.name ?? l10n.runDetailThisRoute;

    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 16, 8, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(metricText(l10n, Metric.routeHistory),
                  style: theme.textTheme.titleMedium),
            ),
            const MetricInfoButton(metric: Metric.routeHistory),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppInsets.gutter),
        child: ListCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    isBest ? Icons.emoji_events : Icons.timer,
                    size: 20,
                    color: isBest
                        ? AppSemanticColors.ofTheme(theme).crown
                        : theme.colorScheme.outline,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isBest
                          ? l10n.runDetailPersonalBest(routeName)
                          : l10n.runDetailBehindPb(
                              formatSignedDelta(summary.deltaSeconds)),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: isBest
                            ? AppSemanticColors.ofTheme(theme).crown
                            : theme.colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                l10n.runDetailAttemptOf(summary.rank, summary.total,
                    _formatDuration(Duration(seconds: summary.pb.durationS))),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (widget.apiClient case final api?) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const Key('route-head-to-head-open'),
                  onPressed: () => showHeadToHeadSheet(
                    context,
                    api: api,
                    kind: 'route',
                    targetId: run.routeId!,
                    activityType: thisActivity,
                  ),
                  icon: const Icon(Icons.people_outline),
                  label: Text(l10n.headToHeadCompare),
                ),
              ],
            ],
          ),
        ),
      ),
      const SizedBox(height: 8),
      const Divider(),
    ];
  }

  List<Widget> _buildHrZoneBreakdown(ThemeData theme, AppLocalizations l10n) {
    _resetStatsCacheIfStale();
    if (!_hrCacheChecked) {
      final hrSource = _hrSource;
      _cachedBpmStats = bpmStatsOf(hrSource);
      _cachedHrBuckets = _cachedBpmStats == null
          ? const []
          : hrZoneBreakdown(hrSource, cutoffs: _userHrCutoffs());
      _hrCacheChecked = true;
    }
    final stats = _cachedBpmStats;
    if (stats == null) return const [];
    final buckets = _cachedHrBuckets!;
    if (buckets.isEmpty) return const [];

    final colors = ChartPalette.ofTheme(theme).zones;

    Widget bar() {
      final total =
          buckets.fold<int>(0, (sum, b) => sum + (b.pct < 0 ? 0 : b.pct));
      if (total <= 0) return const SizedBox.shrink();
      final shown =
          buckets.where((b) => (b.pct < 0 ? 0 : b.pct) > 0).toList();
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          height: 14,
          child: Row(
            children: [
              for (var k = 0; k < shown.length; k++) ...[
                // Adjacent bands sit ~1.45:1 apart, which no five-band ramp
                // can lift to 3:1; the page-coloured gap delineates them.
                if (k > 0)
                  SizedBox(
                    width: ChartPalette.zoneSeparatorWidth,
                    child: ColoredBox(color: theme.scaffoldBackgroundColor),
                  ),
                Expanded(
                  flex: shown[k].pct.clamp(0, 100),
                  child: ColoredBox(color: colors[shown[k].index]),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return [
      Padding(
        key: const Key('run-detail-hr-zones-title'),
        padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 16, AppInsets.gutter, 8),
        child: Text(l10n.runDetailSectionHeartRateZones,
            style: theme.textTheme.titleMedium),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 0, AppInsets.gutter, 8),
        child: StatGrid(
          cells: [
            StatTile.small(
              icon: Icons.favorite,
              label: l10n.runDetailHrAvg,
              value: '${stats.avg} ${l10n.runUnitBpm}',
            ),
            StatTile.small(
              icon: Icons.south,
              label: l10n.runDetailHrMin,
              value: '${stats.min}',
            ),
            StatTile.small(
              icon: Icons.north,
              label: l10n.runDetailHrMax,
              value: '${stats.max}',
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppInsets.gutter),
        child: bar(),
      ),
      const SizedBox(height: 12),
      Padding(
        key: const Key('run-detail-hr-zones-legend'),
        padding: const EdgeInsets.symmetric(horizontal: AppInsets.gutter),
        child: Column(
          children: [
            for (final b in buckets)
              Padding(
                key: ValueKey('run-detail-hr-zone-${b.index + 1}'),
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: colors[b.index],
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l10n.runDetailZoneRow(b.index + 1, b.label),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    if (b.seconds != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Text(
                          _formatZoneSeconds(b.seconds!),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    SizedBox(
                      width: MediaQuery.textScalerOf(context).scale(36),
                      child: Text(
                        '${b.pct}%',
                        textAlign: TextAlign.right,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      if (_zonesAreAgeEstimated())
        Padding(
          padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 6, AppInsets.gutter, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.runDetailHrDisclaimer,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    minimumSize: const Size(0, 44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      settings: ScreenName.settingsPreferences.settings,
                      builder: (_) => SettingsPreferencesScreen(
                        page: PreferencesPage.training,
                        focus: PreferencesRow.maxHr,
                        apiClient: widget.apiClient,
                        preferences: widget.preferences,
                        settingsSync: widget.settingsSync,
                        runStore: widget.runStore,
                      ),
                    ),
                  ),
                  child: Text(l10n.runDetailHrDisclaimerAction),
                ),
              ),
            ],
          ),
        ),
      const SizedBox(height: 8),
      const Divider(),
    ];
  }

  /// Whether the HR zones shown here fall back to an age-estimated max HR —
  /// i.e. the user has set neither an explicit `hr_zones` override nor a
  /// `max_hr_bpm`. Mirrors the web run-detail disclaimer condition so a
  /// runner on heart-rate medication (beta-blockers) is told the zones may
  /// be off and pointed at where to fix them.
  bool _zonesAreAgeEstimated() {
    final svc = widget.settingsSync?.service;
    if (svc == null) return true;
    final hasExplicit = parseHrZones(svc.effective<Map>(SettingsKeys.hrZones)) != null;
    final hasMaxHr = svc.effective<num>(SettingsKeys.maxHrBpm) != null;
    return !hasExplicit && !hasMaxHr;
  }

  /// Resolve the zone cutoffs for this run. Precedence (mirrors web's
  /// run-detail page + the Wear OS `resolveZoneCutoffs`): explicit
  /// `hr_zones` → `max_hr_bpm` override → Tanaka (208 − 0.7×age) from
  /// `date_of_birth` → the legacy 190-bpm fallback. Returns null only
  /// when not signed in, so `hrZoneBreakdown` uses its own default.
  List<int>? _userHrCutoffs() {
    final svc = widget.settingsSync?.service;
    if (svc == null) return null;
    final explicit = parseHrZones(svc.effective<Map>(SettingsKeys.hrZones));
    if (explicit != null) return explicit;
    final maxHr = svc.effective<num>(SettingsKeys.maxHrBpm)?.round();
    final age = _ageFromBag(svc.effective<String>(SettingsKeys.dateOfBirth));
    return defaultZoneCutoffs(maxHrBpm: maxHr, ageYears: age);
  }

  /// Whole years from a `YYYY-MM-DD` `date_of_birth` bag value, or null
  /// when absent / unparseable / out of range.
  static int? _ageFromBag(String? dob) {
    if (dob == null) return null;
    final born = DateTime.tryParse(dob);
    if (born == null) return null;
    final now = DateTime.now();
    var age = now.year - born.year;
    if (now.month < born.month ||
        (now.month == born.month && now.day < born.day)) {
      age--;
    }
    return (age >= 0 && age < 120) ? age : null;
  }

  static String _formatZoneSeconds(int s) {
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = s % 60;
    if (h > 0) return '${h}h ${m}m';
    if (m > 0) return '${m}m ${sec}s';
    return '${sec}s';
  }

  List<_Split> _splitsFor(DistanceUnit unit) {
    _resetStatsCacheIfStale();
    if (_cachedSplits != null && _statsCacheSplitsUnit == unit) {
      return _cachedSplits!;
    }
    _cachedSplits = _computeSplits(unit);
    _statsCacheSplitsUnit = unit;
    return _cachedSplits!;
  }

  List<_Split> _computeSplits(DistanceUnit unit) {
    const metresPerMile = 1609.344;
    final tickLength = unit == DistanceUnit.mi ? metresPerMile : 1000.0;
    // Split computation lives in run_stats.dart so it is unit-testable and can
    // interpolate a boundary crossing inside a long inter-fix gap (see
    // computeSplitDurations); the previous inline loop re-used a segment's end
    // time for every boundary it crossed, emitting 0:00 phantom splits.
    return computeSplitDurations(run.track, tickLength, run.startedAt,
            totalDistanceMetres:
                splitAxisTotalMetres(run.source, run.distanceMetres))
        .map((s) => _Split(s.tick, s.duration))
        .toList();
  }

  /// First-half vs second-half pacing, and the same comparison on
  /// grade-adjusted effort. Independent of the split tick length — the halves
  /// are cut at the run's own midpoint, not at a split boundary. Cached behind
  /// a checked-flag because null is a valid result the haversine walk
  /// shouldn't repeat.
  PacingAnalysis? get _pacing {
    _resetStatsCacheIfStale();
    if (!_pacingCacheChecked) {
      _cachedPacing = analysePacing(_altitudeTrack);
      _pacingCacheChecked = true;
    }
    return _cachedPacing;
  }

  /// Grade-adjusted pace per split, aligned index-for-index with
  /// [_splitsFor]. Every split mobile emits is exactly one tick long — the
  /// trailing partial distance never becomes a split — so the lengths handed
  /// over are uniform.
  List<int?> _splitGapPacesFor(DistanceUnit unit) {
    _resetStatsCacheIfStale();
    if (_cachedSplitGap != null && _statsCacheSplitGapUnit == unit) {
      return _cachedSplitGap!;
    }
    const metresPerMile = 1609.344;
    final tickLength = unit == DistanceUnit.mi ? metresPerMile : 1000.0;
    final gap = gradeAdjustedSplitPaces(
        _altitudeTrack, List.filled(_splitsFor(unit).length, tickLength));
    _cachedSplitGap = gap;
    _statsCacheSplitGapUnit = unit;
    return gap;
  }

  /// Both grade-adjusted reads are gated on the same 2 s/km margin the
  /// key-stat GAP tile uses: on flat ground GAP is the raw pace, and a column
  /// (or a sentence) restating it is noise, not information.
  bool _showSplitGap(DistanceUnit unit, List<_Split> splits) {
    const metresPerMile = 1609.344;
    final tickLength = unit == DistanceUnit.mi ? metresPerMile : 1000.0;
    final gap = _splitGapPacesFor(unit);
    for (var i = 0; i < splits.length; i++) {
      final g = gap[i];
      if (g == null) continue;
      final raw = splits[i].duration.inSeconds / (tickLength / 1000);
      if ((g - raw).abs() >= 2) return true;
    }
    return false;
  }

  bool get _showPacingGap {
    final ga = _pacing?.gradeAdjusted;
    if (ga == null) return false;
    return (ga.deltaSecPerKm - _pacing!.raw.deltaSecPerKm).abs() >= 2;
  }

  List<Widget> _buildSplits(
      ThemeData theme, AppLocalizations l10n, DistanceUnit unit) {
    if (run.track.length < 2) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppInsets.gutter),
          child: Text(l10n.runDetailNoGpsForSplits),
        ),
      ];
    }

    const metresPerMile = 1609.344;
    final tickLength = unit == DistanceUnit.mi ? metresPerMile : 1000.0;
    final unitLabel = UnitFormat.distanceLabel(unit);

    final splits = _splitsFor(unit);

    if (splits.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppInsets.gutter),
          child: Text(l10n.runDetailRunTooShortSplit(unitLabel)),
        ),
      ];
    }

    final scaler = MediaQuery.textScalerOf(context);
    final tickLane = scaler.scale(36);
    final durationLane = scaler.scale(54);

    final showGap = _showSplitGap(unit, splits);
    // "Höhenkorr." is wider than the paces under it, and broke mid-word.
    final gapHeading = TextPainter(
      text: TextSpan(
          text: l10n.runDetailGapColumn, style: theme.textTheme.labelSmall),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final gapLane = math.max(durationLane, gapHeading.width.ceilToDouble() + 1);
    gapHeading.dispose();
    final gapPaces = _splitGapPacesFor(unit);

    // Find fastest and slowest for highlighting + bar scaling.
    final splitSeconds = splits.map((s) => s.duration.inSeconds).toList();
    final fastestSec = splitSeconds.reduce(math.min);
    final slowestSec = splitSeconds.reduce(math.max);
    final secRange = slowestSec - fastestSec;

    final rows = splits.indexed.map((entry) {
      final (index, s) = entry;
      final sec = s.duration.inSeconds;
      final paceSecPerKm = sec / (tickLength / 1000);
      final isFastest = sec == fastestSec && secRange > 0;
      final isSlowest = sec == slowestSec && secRange > 0;

      // Bar width: fastest = 100%, slowest = 40%, others proportional.
      final barFraction = secRange > 0
          ? 1.0 - ((sec - fastestSec) / secRange) * 0.6
          : 0.7;

      // Length already encodes fast/slow; the AA-guarded semantic pairs
      // keep the green/red cue legible at any size in both themes.
      final semantic = AppSemanticColors.ofTheme(theme);
      final (barColor, barTextColor) = isFastest
          ? (semantic.success, semantic.onSuccess)
          : isSlowest
              ? (semantic.danger, semantic.onDanger)
              : (theme.colorScheme.primary, theme.colorScheme.onPrimary);

      return Padding(
        key: ValueKey('run-detail-split-row-${s.tick}'),
        padding: const EdgeInsets.symmetric(horizontal: AppInsets.gutter, vertical: 3),
        child: Row(
          children: [
            SizedBox(
              // Both side lanes hold text, so they are text-derived
              // dimensions and track the OS text scale rather than sitting
              // at a fixed 36/54: a scaled lane keeps every row's bar
              // aligned (which a per-row intrinsic width would not) while
              // still fitting the label. At 2x the split time needs 72 px
              // and was being cropped inside the 54.
              width: tickLane,
              child: Text(
                '${s.tick}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: barFraction.clamp(0.1, 1.0),
                  child: Container(
                    // minHeight, not a fixed 26: the enclosing ClipRRect
                    // makes an overrun silent, and at 2x OS text scale the
                    // pace label needs 32 px — it was being clipped with no
                    // overflow stripe to give it away.
                    constraints: const BoxConstraints(minHeight: 26),
                    decoration: BoxDecoration(
                      color: barColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    // The bar's WIDTH encodes the pace ranking, so it cannot
                    // grow to hold the label the way its height can. On a
                    // 320 dp screen at 2x the slowest bar is 6 px short of
                    // the label and the ClipRRect cropped it silently.
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        _activityType.usesSpeed
                            ? UnitFormat.speed(paceSecPerKm, unit)
                            : UnitFormat.pace(paceSecPerKm, unit),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: barTextColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // A split is one km or mile long, so its time IS its pace; only a
            // ride's speed leaves the time something to add.
            if (_activityType.usesSpeed) ...[
              const SizedBox(width: 8),
              SizedBox(
                width: durationLane,
                child: Text(
                  _formatDuration(s.duration),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  textAlign: TextAlign.end,
                ),
              ),
            ],
            if (showGap) ...[
              const SizedBox(width: 8),
              SizedBox(
                width: gapLane,
                child: Text(
                  gapPaces[index] == null
                      ? '—'
                      : UnitFormat.pace(gapPaces[index]!.toDouble(), unit),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ],
        ),
      );
    }).toList();

    Widget heading(String label, TextAlign align) => Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
          textAlign: align,
        );

    final pacing = _pacing;
    return [
      if (pacing != null) _buildPacingCard(theme, l10n, unit, pacing),
      Padding(
        key: const Key('run-detail-splits-header'),
        padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 0, AppInsets.gutter, 6),
        child: Row(
          children: [
            SizedBox(
              width: tickLane,
              child: heading(unitLabel, TextAlign.center),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: heading(
                _activityType.usesSpeed
                    ? '${l10n.runStatSpeed} ${UnitFormat.speedLabel(unit)}'
                    : '${l10n.runStatPace} ${UnitFormat.paceLabel(unit)}',
                TextAlign.start,
              ),
            ),
            if (_activityType.usesSpeed) ...[
              const SizedBox(width: 8),
              SizedBox(
                width: durationLane,
                child: heading(l10n.runStatTime, TextAlign.end),
              ),
            ],
            if (showGap) ...[
              const SizedBox(width: 8),
              SizedBox(
                key: const Key('run-detail-gap-header'),
                width: gapLane,
                child: heading(l10n.runDetailGapColumn, TextAlign.end),
              ),
            ],
          ],
        ),
      ),
      ...rows,
      if (showGap)
        Padding(
          key: const Key('run-detail-splits-hint'),
          padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 8, AppInsets.gutter, 0),
          child: Text(
            l10n.runDetailGapColumnHint,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
    ];
  }

  Widget _buildPacingCard(ThemeData theme, AppLocalizations l10n,
      DistanceUnit unit, PacingAnalysis pacing) {
    final semantic = AppSemanticColors.ofTheme(theme);
    final (verdictLabel, verdictBg, verdictFg) = switch (pacing.raw.verdict) {
      PacingVerdict.negative => (
          l10n.runDetailPacingNegative,
          semantic.success,
          semantic.onSuccess
        ),
      PacingVerdict.positive => (
          l10n.runDetailPacingPositive,
          semantic.warning,
          semantic.onWarning
        ),
      PacingVerdict.even => (
          l10n.runDetailPacingEven,
          theme.colorScheme.surfaceContainerHighest,
          theme.colorScheme.onSurfaceVariant
        ),
    };

    final String summary;
    if (pacing.raw.verdict == PacingVerdict.even) {
      summary = l10n.runDetailPacingHeld;
    } else {
      // The split list's pace is shown per preferred unit, so the delta beside
      // it must be too — "14s" against a /mi pace reads as sec/mi, not the
      // sec/km the analysis is canonically in.
      const metresPerMile = 1609.344;
      final perUnit = unit == DistanceUnit.mi
          ? pacing.raw.deltaSecPerKm * (metresPerMile / 1000)
          : pacing.raw.deltaSecPerKm.toDouble();
      final delta = '${perUnit.abs().round()}s';
      summary = pacing.raw.verdict == PacingVerdict.negative
          ? l10n.runDetailPacingFaster(delta)
          : l10n.runDetailPacingSlower(delta);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 0, AppInsets.gutter, 12),
      child: Container(
        key: const Key('run-detail-pacing-card'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.runDetailPacing,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _pacingHalf(theme, l10n.runDetailPacingFirstHalf,
                    pacing.raw.first.paceSecPerKm, unit),
                _pacingHalf(theme, l10n.runDetailPacingSecondHalf,
                    pacing.raw.second.paceSecPerKm, unit),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: verdictBg,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    verdictLabel,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: verdictFg,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              summary,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (_showPacingGap) ...[
              const SizedBox(height: 4),
              Text(
                switch (pacing.gradeAdjusted!.verdict) {
                  PacingVerdict.negative => l10n.runDetailPacingGapNegative,
                  PacingVerdict.positive => l10n.runDetailPacingGapPositive,
                  PacingVerdict.even => l10n.runDetailPacingGapEven,
                },
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _pacingHalf(
      ThemeData theme, String label, int paceSecPerKm, DistanceUnit unit) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          UnitFormat.pace(paceSecPerKm.toDouble(), unit),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  /// Save this run's GPS track as a reusable route. Prompts for a name
  /// (default: the run's title) and simplifies the track via
  /// Ramer–Douglas–Peucker so the saved route isn't noisy.
  Future<void> _saveAsRoute() async {
    final l10n = AppLocalizations.of(context);
    final noTrack = l10n.runDetailNoTrackToSave;
    if (await _recheckTrack(noTrack: noTrack) == _TrackCheck.heldBack ||
        !mounted) {
      return;
    }
    if (runLeavingPhone(run).track.length < 2) {
      showTopBanner(context, l10n.runDetailNoTrackToSave);
      return;
    }
    final store = widget.routeStore;
    if (store.isErased(_openedBy)) {
      showTopBanner(context, l10n.routeNotKeptAccountDeleted);
      return;
    }

    final nameCtl = TextEditingController(text: _title);
    void save(BuildContext ctx) {
      if (refuseTooLong(ctx, [nameCtl])) return;
      Navigator.pop(ctx, true);
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(l10n.runDetailSaveAsRouteTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.runDetailSaveAsRouteBody),
            const SizedBox(height: 16),
            TextField(
              controller: nameCtl,
              autofocus: true,
              buildCounter: charLimitCounter(
                  nameCtl, columnLength('routes.name'),
                  onlyOver: true),
              decoration: InputDecoration(
                labelText: l10n.runDetailRouteNameLabel,
              ),
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => save(ctx),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.runDetailCancel),
          ),
          FilledButton(
            onPressed: () => save(ctx),
            child: Text(l10n.runDetailSave),
          ),
        ],
      ),
    );

    if (saved != true) return;

    final name = nameCtl.text.trim().isEmpty ? _title : nameCtl.text.trim();
    if (!mounted ||
        await _recheckTrack(noTrack: noTrack) == _TrackCheck.heldBack ||
        !mounted) {
      return;
    }
    final simplified =
        simplifyTrack(runAltitude(run.track, run.source).track, epsilonMetres: 10);
    final gain = computeRunElevationGain(run.track, run.source);

    final owner = _openedBy ?? store.account;
    final route = Route(
      id: const Uuid().v4(),
      userId: owner ?? widget.apiClient?.userId ?? '',
      name: name,
      waypoints: simplified,
      distanceMetres: run.distanceMetres,
      elevationGainMetres: gain,
      createdAt: DateTime.now(),
    );
    final bool kept;
    try {
      kept = await store.saveMade(route, owner: owner);
    } catch (e) {
      debugPrint('run_detail: save-as-route persist failed: $e');
      if (!mounted) return;
      showTopBanner(context, l10n.runDetailRouteSaveFailed(name));
      return;
    }

    if (!mounted) return;
    if (!kept) {
      showTopBanner(context, l10n.routeNotKeptAccountDeleted);
      return;
    }
    if (store.account != owner) {
      showTopBanner(context, l10n.routeSavedForItsAccount);
      return;
    }
    showTopBanner(
        context,
        l10n.runDetailRouteSaved(
            name, simplified.length, _line.length - simplified.length));
  }

  /// Open the share sheet. An image, a sticker or an exported file is the
  /// owner's own rendering of the run and leaves nothing on the server, so
  /// the sheet opens without touching the run's visibility; only the sheet's
  /// Share link action asks who may see the run ([_shareRunLink]).
  Future<void> _shareRun() async {
    if (_sharing) return;
    _sharing = true;
    setState(() {});
    try {
      if (await _recheckTrack() == _TrackCheck.heldBack || !mounted) return;
      final zones = await _knownPrivacyZones();
      if (!mounted) return;
      if (zones == null) {
        showTopBanner(
            context, AppLocalizations.of(context).runDetailShareZonesUnknown);
        return;
      }
      final api = widget.apiClient;
      await _whileTrackChanges((unchanged) => showRunShareSheet(
            context,
            run: run,
            preferences: widget.preferences,
            title: _title,
            privacyZones: zones,
            api: api,
            records: _runRecords,
            streakDays: _shareStreakDays(),
            badgeLoad: _shareBadgeLoader(),
            courseLoad: _shareCourseLoader(),
            onShareLink: api != null && api.userId != null
                ? () => _shareRunLink(api)
                : null,
            unchanged: unchanged,
          ));
    } finally {
      if (mounted) {
        setState(() => _sharing = false);
      } else {
        _sharing = false;
      }
    }
  }

  /// Share the run's web link. A link is the one share that needs a reader
  /// to be allowed to open the run, so this is where the audience is asked:
  /// the audience sheet when it is on (decisions § 1879), otherwise the
  /// make-public confirm, skipped when the run is already public.
  Future<void> _shareRunLink(ApiClient api) async {
    if (_visibilityBusy) return;
    _visibilityBusy = true;
    try {
      await _shareRunLinkOnce(api);
    } finally {
      _visibilityBusy = false;
    }
  }

  /// One visibility change at a time, whichever control started it: Share
  /// link, the visibility chip or the overflow menu.
  bool _visibilityBusy = false;

  /// A delete is in flight: the overflow menu becomes a spinner, so a second
  /// confirm cannot fire while the first is still waiting on the network
  /// (issue #1374 FS-13).
  bool _deleting = false;

  /// The visibility chip under the title. It is the control for who can see
  /// the run, not a label: the owner could not find how to make a run public
  /// when the only path was the Share sheet's link action.
  Widget? _buildVisibilityChip(ThemeData theme, AppLocalizations l10n) {
    final level = _visibility;
    if (level == null || widget.apiClient?.userId == null) return null;
    final isPublic = level == AudienceLevel.public;
    final label = switch (level) {
      AudienceLevel.public => l10n.runDetailVisibilityPublic,
      AudienceLevel.followers => l10n.runDetailVisibilityFollowers,
      AudienceLevel.specific => l10n.runDetailVisibilityShared,
      AudienceLevel.private => _audienceUnknown
          ? l10n.audienceTitle
          : l10n.runDetailVisibilityPrivate,
    };
    final icon = switch (level) {
      AudienceLevel.public => Icons.public,
      AudienceLevel.followers => Icons.group,
      AudienceLevel.specific => Icons.person_add_alt,
      AudienceLevel.private =>
        _audienceUnknown ? Icons.group : Icons.lock_outline,
    };
    final semantics = !_audienceRead
        ? '$label, ${l10n.commonLoading}'
        : _audienceOn
            ? l10n.runDetailVisibilityAudienceSemantics(label)
            : isPublic
                ? l10n.runDetailVisibilityPublicSemantics
                : l10n.runDetailVisibilityPrivateSemantics;
    final fg = isPublic
        ? AppSemanticColors.ofTheme(theme).primaryText
        : theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppInsets.gutter, 8, AppInsets.gutter, 0),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Semantics(
          button: true,
          enabled: !_visibilityBusy && _audienceRead,
          label: semantics,
          excludeSemantics: true,
          child: wrappingActionChip(
            key: const ValueKey('run-visibility-chip'),
            leading: Icon(icon, size: 18, color: fg),
            label: label,
            trailing: Icon(Icons.expand_more, size: 18, color: fg),
            labelStyle: theme.textTheme.labelLarge?.copyWith(color: fg),
            onPressed:
                _visibilityBusy || !_audienceRead ? null : _changeVisibility,
          ),
        ),
      ),
    );
  }

  /// The chip's action: the audience sheet when audience sharing is on,
  /// otherwise Make private on a public run and Make public on a private one,
  /// each through the confirm the other controls use.
  Future<void> _changeVisibility() async {
    final api = widget.apiClient;
    if (api == null || api.userId == null) return;
    if (!_audienceOn) {
      return _isPublic == true ? _makePrivate() : _makePublicFromControl();
    }
    if (_visibilityBusy) return;
    _visibilityBusy = true;
    setState(() {});
    try {
      final choice = await showAudienceSheet(
        context,
        backend: ApiAudienceBackend(api, ShareableKind.run, run.id),
      );
      if (!mounted) return;
      unawaited(_loadVisibility());
      if (choice == AudienceSheetResult.shareLink) {
        await shareTextFrom(context,
            text: audienceLinkUrl(ShareableKind.run, run.id), subject: _title);
        return;
      }
      if (choice != AudienceSheetResult.requestPublic) return;
      if (await _publish(api) && mounted) {
        showTopBanner(
            context, AppLocalizations.of(context).runDetailMadePublic);
      }
    } finally {
      _visibilityBusy = false;
      if (mounted) setState(() {});
    }
  }

  /// "Not now" on the board prompt (decisions § 2973). L4: a failed write
  /// leaves the prompt up and nothing else.
  Future<void> _dismissBoardPrompt() async {
    try {
      await widget.preferences.dismissBoardPrompt(run.id);
    } catch (e) {
      debugPrint('board prompt dismissal not saved: $e');
    }
    if (mounted) setState(() {});
  }

  /// Make public from the chip or the overflow menu. Unlike Share link it
  /// hands no link to the share sheet: changing who can see the run is not
  /// sharing it.
  Future<void> _makePublicFromControl() async {
    final api = widget.apiClient;
    if (api == null || api.userId == null || _visibilityBusy) return;
    _visibilityBusy = true;
    setState(() {});
    try {
      if (await _publish(api) && mounted) {
        showTopBanner(
            context, AppLocalizations.of(context).runDetailMadePublic);
      }
    } finally {
      _visibilityBusy = false;
      if (mounted) setState(() {});
    }
  }

  /// The privacy-zone consent and the public flip, shared by every control
  /// that makes the run public. True once the run is public.
  Future<bool> _publish(ApiClient api) async {
    final zones = await _knownPrivacyZones(fromServer: true);
    if (!mounted) return false;
    if (zones == null) {
      showTopBanner(
          context, AppLocalizations.of(context).runDetailShareZonesUnknown);
      return false;
    }
    final ok = await _confirmMakePublic(zones);
    if (!ok) return false;
    try {
      await api.makeRunPublic(run.id);
    } catch (e) {
      debugPrint('makeRunPublic failed: $e');
      if (!mounted) return false;
      showTopBanner(
        context,
        AppLocalizations.of(context).runDetailMakePublicFailed(
          friendlyError(AppLocalizations.of(context), e),
        ),
      );
      return false;
    }
    if (!mounted) return false;
    setState(() {
      _isPublic = true;
      _followersOnly = false;
    });
    return true;
  }

  Future<void> _shareRunLinkOnce(ApiClient api) async {
    final link = audienceLinkUrl(ShareableKind.run, run.id);
    if (await api.audienceSharingEnabled() != false) {
      if (!mounted) return;
      final choice = await showAudienceSheet(
        context,
        backend: ApiAudienceBackend(api, ShareableKind.run, run.id),
      );
      if (!mounted) return;
      unawaited(_loadVisibility());
      if (choice == AudienceSheetResult.shareLink) {
        await shareTextFrom(context, text: link, subject: _title);
        return;
      }
      if (choice != AudienceSheetResult.requestPublic) return;
    } else {
      bool alreadyPublic = false;
      try {
        alreadyPublic =
            (await api.fetchRunRaceGalleryContext(run.id))?.isPublic ?? false;
      } catch (e) {
        debugPrint('run visibility fetch failed: $e');
      }
      if (!mounted) return;
      // With audience sharing off nobody is named.
      setState(() {
        _isPublic = alreadyPublic;
        _shareCount = 0;
        _sharesFailed = false;
        _audienceRead = true;
      });
      if (alreadyPublic) {
        await shareTextFrom(context, text: link, subject: _title);
        return;
      }
    }
    if (!await _publish(api) || !mounted) return;
    await shareTextFrom(context, text: link, subject: _title);
  }

  bool _droppingTrack = false;

  /// Open the file-export sheet straight from the drop-track prompt: this
  /// entry exists so a runner can keep a copy of a trace they are about to
  /// lose, which is a local file, not a published link.
  Future<void> _exportBeforeDrop() async {
    // The sheet can also share the image, which withholds the zones, so it
    // opens only once they are known.
    if (await _recheckTrack() == _TrackCheck.heldBack || !mounted) return;
    final zones = await _knownPrivacyZones();
    if (!mounted) return;
    if (zones == null) {
      showTopBanner(
          context, AppLocalizations.of(context).runDetailShareZonesUnknown);
      return;
    }
    await _whileTrackChanges((unchanged) => showRunShareSheet(
          context,
          run: run,
          preferences: widget.preferences,
          title: _title,
          privacyZones: zones,
          api: widget.apiClient,
          unchanged: unchanged,
        ));
  }

  Future<void> _confirmDropTrack() async {
    final l10n = AppLocalizations.of(context);
    // Destructive: the trace is the only copy of where the runner went, and
    // nothing brings it back.
    final ok = await confirmDestructive(
      context,
      title: l10n.runDetailDropTrackTitle,
      body: l10n.runDetailDropTrackBody,
      confirmLabel: l10n.runDetailDropTrackConfirm,
    );
    if (!ok || !mounted) return;
    setState(() => _droppingTrack = true);
    try {
      final stripped = await widget.runStore.dropTrack(run.id);
      if (!mounted) return;
      if (stripped == null) {
        showTopBanner(context, l10n.runDetailDropTrackFailed);
        return;
      }
      setState(() {
        run = stripped;
        _droppingTrack = false;
      });
      showTopBanner(context, l10n.runDetailDropTrackDone);
    } catch (e) {
      debugPrint('dropTrack failed: $e');
      if (!mounted) return;
      setState(() => _droppingTrack = false);
      showTopBanner(context, l10n.runDetailDropTrackFailed);
    }
  }

  bool _keeping = false;

  /// Save a run deleted elsewhere to the account again.
  ///
  /// Its files are settled first. The server deletes them with the run, so a
  /// trace the phone does not hold is read now: read, it goes back with the
  /// run; gone, the run is kept without it and the runner told; unreadable for
  /// any other reason, nothing is decided and the run waits as it was.
  Future<void> _keepDeletedElsewhere() async {
    if (_keeping) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _keeping = true);
    try {
      if (!widget.runStore.chooseKeep(run.id)) {
        showTopBanner(context, l10n.runDetailDeletedElsewhereTooLate,
            duration: const Duration(seconds: 6));
        await widget.runStore.syncDeletes();
        return;
      }
      // Back from Recently deleted, with its files, before it is saved: the
      // account refuses a run while it is there (decisions § 3237).
      final api = widget.apiClient;
      if (api?.userId != null) {
        try {
          if (run.source == RunSource.strava &&
              (await api!
                      .goneOnStravaRunIds([run.id])
                      .timeout(kBackendLoadTimeout))
                  .isNotEmpty) {
            if (mounted) {
              showTopBanner(context, l10n.runDetailDeletedOnStrava,
                  duration: const Duration(seconds: 6));
            }
            return;
          }
          await api!.restoreTrashedRun(run.id).timeout(kBackendLoadTimeout);
        } catch (e) {
          debugPrint('restore of ${run.id} before keeping it failed: $e');
          if (mounted) {
            showTopBanner(context, l10n.runDetailDeletedElsewhereUnread,
                duration: const Duration(seconds: 6));
          }
          return;
        }
      }
      final now = await _runNow(askAccount: false);
      if (now != null && mounted && run.track.isNotEmpty && !_trackIsStill(now)) {
        _showRunNow(now);
      }
      final held = now?.track ?? const <Waypoint>[];
      final source = held.isNotEmpty ? held : _recordedTrack();
      final files = await _filesOfDeletedRun(needTrack: source.isEmpty);
      if (files == null) {
        if (mounted) {
          showTopBanner(context, l10n.runDetailDeletedElsewhereUnread,
              duration: const Duration(seconds: 6));
        }
        return;
      }
      final kept = await widget.runStore.keepDeletedElsewhere(run.id,
          withTrack: source.isNotEmpty ? source : files.track,
          filesGone: files.gone);
      if (!mounted) return;
      if (kept == null) {
        showTopBanner(context, l10n.runDetailDeletedElsewhereTooLate,
            duration: const Duration(seconds: 6));
        return;
      }
      setState(() => run = kept);
      final lost = files.gone.contains(MetadataKeys.trackUrl)
          ? l10n.runDetailDeletedElsewhereMapGone
          : files.gone.contains(MetadataKeys.hrSeriesUrl)
              ? l10n.runDetailDeletedElsewhereHrGone
              : null;
      if (lost != null) {
        showTopBanner(context, lost, duration: const Duration(seconds: 6));
      }
    } catch (e) {
      debugPrint('keepDeletedElsewhere failed for ${run.id}: $e');
      if (mounted) showTopBanner(context, l10n.runDetailEditFailed);
    } finally {
      if (mounted) setState(() => _keeping = false);
    }
  }

  /// The shown track as it was recorded. For a run whose metadata names a
  /// smoothed-position sidecar, [ApiClient.fetchTrack] merged those positions
  /// in for the map; stored, they would become part of the recording.
  List<Waypoint> _recordedTrack() =>
      run.metadata?[MetadataKeys.smoothedSidecarSha256] is String
          ? [for (final w in run.track) w.withSmoothedPosition(null, null)]
          : run.track;

  /// What is left on the server of a deleted run's files: the trace, when
  /// [needTrack] and it is still there, and the metadata keys naming files that
  /// are gone. Null when that could not be found out.
  Future<({List<Waypoint>? track, Set<String> gone})?> _filesOfDeletedRun(
      {required bool needTrack}) async {
    bool names(String key) {
      final url = run.metadata?[key];
      return url is String && url.isNotEmpty;
    }

    final wantTrack = needTrack && names(MetadataKeys.trackUrl);
    final wantHr = names(MetadataKeys.hrSeriesUrl);
    final gone = <String>{};
    List<Waypoint>? track;
    if (!wantTrack && !wantHr) return (track: track, gone: gone);
    final api = widget.apiClient;
    if (api == null || api.userId == null) return null;
    Future<bool> settle(String key, Future<void> Function() read) async {
      try {
        await read().timeout(kBackendLoadTimeout);
      } catch (e) {
        debugPrint('keeping ${run.id}: $key could not be read: $e');
        // Bytes that came back but do not decode are still there.
        if (e is FormatException) return true;
        if (!isMissingStorageObject(e)) return false;
        gone.add(key);
      }
      return true;
    }

    if (wantTrack &&
        !await settle(MetadataKeys.trackUrl,
            () async => track = await api.fetchTrackByPath(
                run.metadata![MetadataKeys.trackUrl] as String))) {
      return null;
    }
    if (wantHr &&
        !await settle(MetadataKeys.hrSeriesUrl,
            () async => await api.fetchHrSeries(run))) {
      return null;
    }
    return (track: track, gone: gone);
  }

  /// Flip the run back to private. The undo for any public flip — a
  /// Share here, a `public` privacy default, or an explicit "Keep
  /// public" at the end of a live-shared run (run_screen's post-stop
  /// dialog, issue #664 — live share itself no longer persists
  /// is_public past the stop). Offered only once [_isPublic] reads true.
  Future<void> _makePrivate() async {
    final api = widget.apiClient;
    if (api == null || api.userId == null || _visibilityBusy) return;
    if (!_audienceRead) return;
    // Busy from the confirm until the write settles, so a second tap on the
    // chip or the menu cannot open a second confirm (issue #1374 FS-13).
    _visibilityBusy = true;
    setState(() {});
    try {
      await _makePrivateConfirmed(api);
    } finally {
      _visibilityBusy = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _makePrivateConfirmed(ApiClient api) async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('make-private-confirm-dialog'),
        scrollable: true,
        title: Text(l10n.runDetailMakePrivateTitle),
        content: Text(
          _sharesFailed
              ? '${l10n.runDetailMakePrivateBody} ${l10n.audienceLoadFailed}'
              : _afterPrivate(l10n) ?? l10n.runDetailMakePrivateBody,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.runDetailCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.runDetailMakePrivate),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await api.makeRunPrivate(run.id);
    } catch (e) {
      debugPrint('makeRunPrivate failed: $e');
      if (!mounted) return;
      showTopBanner(
          context,
          AppLocalizations.of(context).runDetailMakePrivateFailed(
              friendlyError(AppLocalizations.of(context), e)));
      return;
    }
    if (!mounted) return;
    setState(() => _isPublic = false);
    showTopBanner(
        context,
        _afterPrivate(l10n) == null
            ? l10n.runDetailMadePrivate
            : l10n.audienceUpdated);
  }

  /// Returns true when the user confirms making this run public. The
  /// dialog body branches on whether the user has privacy zones and
  /// whether this track passes through one of them — same shape as
  /// the web `handleShare` flow.
  Future<bool> _confirmMakePublic(List<PrivacyZone> zones) async {
    final l10n = AppLocalizations.of(context);
    final hasZones = zones.isNotEmpty;
    final intersectsZone = trackEntersAnyZone(_line, zones);
    final body = intersectsZone
        ? l10n.runDetailMakePublicBodyZone
        : hasZones
            ? _awaitsTrack
                ? [
                    if (_trackFetchFailed) l10n.routeDetailLineLoadFailed,
                    l10n.audienceClipNote,
                  ].join(' ')
                : l10n.runDetailMakePublicBodyHasZones
            : l10n.runDetailMakePublicBodyNoZones;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('share-confirm-dialog'),
        scrollable: true,
        title: Text(l10n.runDetailMakePublicTitle),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.runDetailCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.runDetailMakePublic),
          ),
        ],
      ),
    );
    return ok == true;
  }

  /// The owner's privacy zones, or null when they are not known — and an
  /// unknown list is never read as "no zones": that is what sent a shared
  /// image out unclipped and told the make-public confirm the track entered
  /// no zone, whenever the settings bag had not loaded yet. Signed out there
  /// is no account and so no zone. Signed in, the bag is loaded first when
  /// sign-in never loaded it, and read again when it was loaded with nothing
  /// from the server or a saved copy of its answer (a first start offline);
  /// still not known after that is null.
  ///
  /// [fromServer] re-reads the bags first and treats a fetch that fell back
  /// to the cache as unknown: the make-public confirm must see a zone added
  /// on another device after sign-in.
  Future<List<PrivacyZone>?> _knownPrivacyZones(
      {bool fromServer = false}) async {
    final api = widget.apiClient;
    if (api == null || api.userId == null) return const [];
    final sync = widget.settingsSync;
    if (sync == null) return null;
    SettingsService svc;
    try {
      svc = fromServer
          ? await sync.reloadedService()
          : sync.service ?? await sync.loadedService();
      if (fromServer && !svc.isServerHydrated) return null;
      if (!fromServer && !svc.isUniversalKnown(privacyZonesKey)) {
        svc = await sync.reloadedService().timeout(kBackendLoadTimeout);
      }
      if (!svc.isUniversalKnown(privacyZonesKey)) return null;
    } catch (e) {
      debugPrint('run_detail: privacy zones unknown — $e');
      return null;
    }
    final raw = svc.effective<List<dynamic>>(
      privacyZonesKey,
      fallback: const <dynamic>[],
    );
    if (raw == null) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(PrivacyZone.fromJson)
        .toList();
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    var again = true;
    final owner = widget.apiClient?.userId;
    while (again) {
      final answer = await confirmDeleteRuns(context,
          api: widget.apiClient, store: widget.runStore, ids: {run.id});
      if (answer == null || _deleting || !mounted || !context.mounted) return;
      if (owner != null && widget.apiClient?.userId != owner) {
        showTopBanner(context, l10n.deleteAfterSignOut);
        return;
      }
      setState(() => _deleting = true);
      try {
        again = await _deleteConfirmed(context, l10n, answer);
      } finally {
        if (mounted) setState(() => _deleting = false);
      }
      if (!context.mounted) return;
    }
  }

  /// True when the runner has to be asked again: the restore they were offered
  /// has been switched off, and nothing was deleted.
  Future<bool> _deleteConfirmed(BuildContext context, AppLocalizations l10n,
      DeletePromise promise) async {
    final RunDeletionOutcome outcome;
    try {
      outcome = await deleteRunsEverywhere(
          widget.apiClient, widget.runStore, [run.id],
          promise: promise);
    } catch (e) {
      debugPrint('run_detail: delete of ${run.id} failed: $e');
      if (context.mounted) showTopBanner(context, l10n.groupRunDeleteFailed);
      return false;
    }
    if (!context.mounted) return false;
    if (outcome.off.isNotEmpty) return true;
    if (outcome.inUse.isNotEmpty) {
      showTopBanner(context, l10n.recentlyDeletedRunInUse,
          duration: kTopBannerMaxDuration);
    } else if (outcome.queued.isNotEmpty) {
      showTopBanner(context, l10n.runDetailDeleteQueued);
    } else if (outcome.trashed.isNotEmpty) {
      showTopBanner(context, l10n.recentlyDeletedRunsMoved(1),
          duration: kTopBannerMaxDuration);
    }
    if (outcome.deleted.isEmpty) return false;
    Navigator.pop(context);
    return false;
  }


  /// H:MM:SS or M:SS, as web `formatDuration` writes it: a split reads
  /// "5:40", matching its own bar label, never "05:40".
  static String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = d.inSeconds % 60;
    if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

class _Split {
  final int tick;
  final Duration duration;
  const _Split(this.tick, this.duration);
}

/// Key for the map's pace colours: the slow → fast ramp as one bar between
/// its two end labels.
class _MapPaceLegend extends StatelessWidget {
  const _MapPaceLegend();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final labelStyle = theme.textTheme.labelSmall;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l10n.runDetailPaceBandSlower, style: labelStyle),
          const SizedBox(width: 6),
          Container(
            width: 64,
            height: 6,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.xs),
              gradient: const LinearGradient(colors: paceGradientRamp),
            ),
          ),
          const SizedBox(width: 6),
          Text(l10n.runDetailPaceBandFaster, style: labelStyle),
        ],
      ),
    );
  }
}

/// Auto-link prompt: "Looks like you ran *X*". Mirrors the web
/// `.route-suggest-banner` on `/runs/[id]`. Inline (not a snackbar)
/// because the user may want to compare the suggestion with the map
/// before acting; a transient toast forces a hasty decision.
/// Asks which saved route an unlinked run was, when it fits more than one.
class _RouteChoiceBanner extends StatelessWidget {
  final List<RouteLinkCandidate> routes;
  final DistanceUnit unit;
  final ValueChanged<RouteLinkCandidate>? onPick;
  final VoidCallback onDismiss;

  const _RouteChoiceBanner({
    required this.routes,
    required this.unit,
    required this.onPick,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return ListCard(
      key: const ValueKey('run-route-choice'),
      margin: EdgeInsets.zero,
      dense: true,
      color: theme.colorScheme.surfaceContainerHighest,
      actions: [
        TextButton(
            onPressed: onDismiss, child: Text(l10n.runDetailSuggestDismiss)),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.link, color: theme.colorScheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.runDetailRouteChoiceTitle,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      l10n.runDetailRouteChoiceBody,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final route in routes)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: OutlinedButton(
                key: ValueKey('run-route-choice-${route.id}'),
                onPressed: onPick == null ? null : () => onPick!(route),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  alignment: Alignment.centerLeft,
                ),
                child: Text(
                  '${route.name}\n${UnitFormat.distance(route.distanceM, unit)}',
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RouteSuggestBanner extends StatelessWidget {
  final String routeName;
  final VoidCallback? onLink;
  final VoidCallback onDismiss;

  const _RouteSuggestBanner({
    required this.routeName,
    required this.onLink,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return ListCard(
      margin: EdgeInsets.zero,
      dense: true,
      color: theme.colorScheme.surfaceContainerHighest,
      // The buttons sit under the sentence: beside it they left a German
      // reader about one word a line.
      actions: [
        TextButton(
            onPressed: onDismiss, child: Text(l10n.runDetailSuggestDismiss)),
        FilledButton(
          onPressed: onLink,
          child: Text(l10n.runDetailSuggestLink),
        ),
      ],
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.link, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(children: [
                    TextSpan(text: l10n.runDetailSuggestRanRoute),
                    TextSpan(
                      text: routeName,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ]),
                  style: theme.textTheme.bodyMedium,
                ),
                Text(
                  l10n.runDetailSuggestLinkPrompt,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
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

/// The map-match status, shown when
/// it is anything other than a clean `matched` (the silent default —
/// the cleaner line speaks for itself). Mirrors the shape of the web's
/// `.match-pill` on `/runs/[id]`.
///
/// When [onRematch] is non-null and the kind is `skipped` or `failed`,
/// the pill exposes a small "Re-match" button — the same owner-only
/// affordance the web has. Hidden for `pending` (the job is already in
/// flight; another enqueue is a no-op via the dedupe unique index) and
/// for `offline` (the backend is unreachable, so a re-match enqueue
/// would fail — the read retries automatically when connectivity
/// returns). While the callback's Future is in flight [busy] is true so
/// the host can disable the action.
class _MatchStatusPill extends StatelessWidget {
  final MatchPillKind kind;
  final VoidCallback? onRematch;
  final bool busy;
  const _MatchStatusPill({
    required this.kind,
    this.onRematch,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final (icon, label) = switch (kind) {
      MatchPillKind.pending => (Icons.hourglass_top, l10n.runDetailMatchPending),
      MatchPillKind.offline => (Icons.cloud_off, l10n.runDetailMatchOffline),
      MatchPillKind.skipped => (Icons.block, l10n.runDetailMatchSkipped),
      MatchPillKind.failed => (Icons.error_outline, l10n.runDetailMatchFailed),
      MatchPillKind.hidden => (Icons.check_circle, l10n.runDetailMatchMatched),
    };
    final showRematch = onRematch != null &&
        (kind == MatchPillKind.skipped || kind == MatchPillKind.failed);
    return MapOverlayChip(
      label: label,
      leading: Icon(icon,
          size: 14, color: Theme.of(context).colorScheme.onSurfaceVariant),
      action: showRematch
          ? TextButton.icon(
              onPressed: busy ? null : onRematch,
              icon: const Icon(Icons.refresh, size: 16),
              label: Text(
                  busy ? l10n.runDetailRematchQueueing : l10n.runDetailRematch),
            )
          : null,
    );
  }
}

class _SegmentStatsCard extends StatelessWidget {
  final SelectedSegment segment;
  final DistanceUnit unit;
  final VoidCallback onDismiss;

  const _SegmentStatsCard({
    super.key,
    required this.segment,
    required this.unit,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final dur = segment.duration;
    final pace = segment.paceSecondsPerKm;
    final stats = <Widget>[
      _stat(theme, l10n.runDetailSegStatDistance,
          UnitFormat.distance(segment.distanceMetres, unit)),
      if (dur != null) _stat(theme, l10n.runDetailSegStatTime, _formatDur(dur)),
      if (pace != null)
        _stat(theme, l10n.runDetailSegStatPace,
            '${UnitFormat.pace(pace, unit)} ${UnitFormat.paceLabel(unit)}'),
      if (segment.avgBpm != null)
        _stat(theme, l10n.runDetailSegStatHr,
            '${segment.avgBpm} ${l10n.runUnitBpm}'),
      if (segment.eleGainMetres > 0)
        _stat(theme, l10n.runDetailSegStatGain,
            '+${UnitFormat.elevation(segment.eleGainMetres, unit)}'),
    ];
    return ListCard(
      dense: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.runDetailSegRange(
                    UnitFormat.distanceValue(
                        segment.startDistanceMetres, unit),
                    UnitFormat.distanceValue(segment.endDistanceMetres, unit),
                    UnitFormat.distanceLabel(unit),
                  ),
                  style: theme.textTheme.titleSmall,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 18),
                tooltip: l10n.runDetailSegDismiss,
                onPressed: onDismiss,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Wrap(
              spacing: 16,
              runSpacing: 4,
              children: stats,
            ),
          ),
        ],
      ),
    );
  }

  static Widget _stat(ThemeData theme, String label, String value) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            fontWeight: FontWeight.w600,
            letterSpacing: 0.4,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          value,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ],
    );
  }

  static String _formatDur(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = d.inSeconds % 60;
    if (h > 0) return '${h}h ${m}m';
    if (m > 0) return '${m}m ${s}s';
    return '${s}s';
  }
}

/// Apply a user's edit-dialog input (title + notes) to the existing
/// metadata bag. Mirrors the web `applyRunMetadataPatch` in
/// `apps/web/src/lib/core/data_normalise.ts`:
///   - Trim each field.
///   - If empty-after-trim, REMOVE the key from the bag (so render-
///     when-present UI sees the field as cleared).
///   - Otherwise write the trimmed value.
///
/// Pure — exposed `@visibleForTesting` so the contract can be
/// pinned alongside the web equivalent in the parity suite. The
/// trip up `metadata.notes = ""` bug this fixes is the exact one
/// the web side just patched in `updateRunMetadata`.
@visibleForTesting
Map<String, dynamic> applyRunMetadataEdit(
  Map<String, dynamic>? current, {
  required String title,
  required String notes,
}) {
  final next = Map<String, dynamic>.from(current ?? const {});
  final titleTrim = title.trim();
  final notesTrim = notes.trim();
  if (titleTrim.isEmpty) {
    next.remove(MetadataKeys.title);
  } else {
    next[MetadataKeys.title] = titleTrim;
  }
  if (notesTrim.isEmpty) {
    next.remove(MetadataKeys.notes);
  } else {
    next[MetadataKeys.notes] = notesTrim;
  }
  return next;
}

/// Mirror the web run-detail DNF toggle. `is_dnf` is a column (migration
/// 20261207_001) that the Run carries in its metadata bag until saveRun lifts
/// it; set the key to `true` when [dnf] is set and delete it when cleared, so
/// saveRun writes the column `false`. A DNF run is excluded from
/// personal-record scoring server-side — the PR trigger drops it on the next
/// refresh. Mutates [metadata] in place.
@visibleForTesting
void applyDnfFlag(Map<String, dynamic> metadata, bool dnf) {
  if (dnf) {
    metadata[MetadataKeys.isDnf] = true;
  } else {
    metadata.remove(MetadataKeys.isDnf);
  }
}

/// The run's push is parked: nothing will retry it, and the runner has to
/// decide. Names the reason, states what survives the one action offered, and
/// puts the export beside it — the trace is the only copy of something that
/// happened, so "free the run" must not be the only way out.
class _BlockedPushCard extends StatelessWidget {
  final RunPushBlockReason reason;
  final int waypoints;
  final bool busy;
  final Future<void> Function() onExport;
  final Future<void> Function() onDropTrack;

  /// The two answers to a run deleted elsewhere.
  final Future<void> Function() onKeep;
  final Future<void> Function() onDelete;

  /// Compare with the account again, for a run it has from another source.
  final Future<void> Function() onRetry;

  /// Open Recently deleted, where the other copy waits.
  final Future<void> Function() onOpenDeleted;

  /// Null when the run's duration is not editable here (it has a GPS track,
  /// which the duration is derived from).
  final Future<void> Function()? onEdit;

  const _BlockedPushCard({
    required this.reason,
    required this.waypoints,
    required this.busy,
    required this.onExport,
    required this.onDropTrack,
    required this.onKeep,
    required this.onDelete,
    required this.onRetry,
    required this.onOpenDeleted,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final body = switch (reason) {
      RunPushBlockReason.trackTooLarge =>
        l10n.runDetailBlockedTrackTooLarge(waypoints),
      RunPushBlockReason.durationOutOfRange =>
        l10n.runDetailBlockedDurationTooLong(kMaxRunDurationS ~/ 3600),
      RunPushBlockReason.deletedElsewhere => l10n.runDetailDeletedElsewhereBody,
      RunPushBlockReason.alreadyInAccount => l10n.runDetailAlreadyInAccountBody,
      RunPushBlockReason.otherCopyInTrash => l10n.runDetailOtherCopyDeletedBody,
    };
    final title = switch (reason) {
      RunPushBlockReason.trackTooLarge ||
      RunPushBlockReason.durationOutOfRange =>
        l10n.runDetailBlockedTitle,
      RunPushBlockReason.deletedElsewhere =>
        l10n.runDetailDeletedElsewhereTitle,
      RunPushBlockReason.alreadyInAccount =>
        l10n.runDetailAlreadyInAccountTitle,
      RunPushBlockReason.otherCopyInTrash =>
        l10n.runDetailOtherCopyDeletedTitle,
    };
    final otherCopyInTrash = reason == RunPushBlockReason.otherCopyInTrash;
    final deletedElsewhere = reason == RunPushBlockReason.deletedElsewhere;
    final edit = onEdit;
    return ListCard(
      color: theme.colorScheme.errorContainer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.cloud_off,
                  size: 20, color: theme.colorScheme.onErrorContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.onErrorContainer,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            body,
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.onErrorContainer),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (deletedElsewhere) ...[
                FilledButton(
                  onPressed: busy ? null : () => onKeep(),
                  child: Text(l10n.runDetailDeletedElsewhereKeep),
                ),
                OutlinedButton(
                  onPressed: busy ? null : () => onDelete(),
                  child: Text(l10n.runDetailDelete),
                ),
              ],
              if (otherCopyInTrash)
                FilledButton(
                  onPressed: busy ? null : () => onOpenDeleted(),
                  child: Text(l10n.runDetailOtherCopyDeletedOpen),
                ),
              if (otherCopyInTrash ||
                  reason == RunPushBlockReason.alreadyInAccount) ...[
                OutlinedButton(
                  onPressed: busy ? null : () => onDelete(),
                  child: Text(l10n.runDetailDelete),
                ),
                OutlinedButton(
                  onPressed: busy ? null : () => onRetry(),
                  child: Text(l10n.errorStateRetry),
                ),
              ],
              if (waypoints > 0 && !deletedElsewhere)
                OutlinedButton.icon(
                  onPressed: busy ? null : () => onExport(),
                  icon: const Icon(Icons.download_outlined),
                  label: Text(l10n.runDetailBlockedExport),
                ),
              if (reason == RunPushBlockReason.trackTooLarge)
                FilledButton.icon(
                  onPressed: busy ? null : () => onDropTrack(),
                  icon: const Icon(Icons.cloud_upload),
                  label: Text(l10n.runDetailBlockedDropTrack),
                ),
              if (reason == RunPushBlockReason.durationOutOfRange &&
                  edit != null)
                FilledButton.icon(
                  onPressed: busy ? null : () => edit(),
                  icon: const Icon(Icons.edit_outlined),
                  label: Text(l10n.runDetailEditTitle),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
