import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        ActiveFilter,
        AppInsets,
        AppSearchField,
        AppSemanticColors,
        AppSpace,
        DetailHero,
        DetailMeta,
        DetailPage,
        EmptyState,
        FilterBar,
        ListCard,
        HubTabBody,
        IdentityAvatar,
        ListSkeleton,
        ListSummary,
        SkeletonBlock,
        StatGrid,
        StatTile,
        showFilterSheet;

import '../backend_timeout.dart';
import '../catalogue_browse.dart';
import '../fab_clearance.dart';
import '../fitness_surface_requests.dart';
import '../l10n/gen/app_localizations.dart';
import '../map_browse.dart' show MapFacets, MapLayerId;
import '../park_map.dart' show parseCoursePreview;
import '../preferences.dart';
import '../race_service.dart';
import '../route_surface_label.dart';
import '../routes_views.dart';
import '../widgets/verified_effort_badge.dart';
import '../widgets/error_state.dart';
import '../widgets/explore_map_chrome.dart';
import '../widgets/help_button.dart';
import 'explore_screen.dart';
import 'park_courses_screen.dart';
import 'races_screen.dart';
import '../widgets/head_to_head_card.dart' show showHeadToHeadSheet;
import '../widgets/sign_in_required_state.dart';
import '../widgets/track_preview.dart';
import '../widgets/loading_skeletons.dart';
import '../widgets/old_match_note.dart';
import '../widgets/segments_panel.dart' show SegmentTierFilters;
import '../screen_names.dart';

/// The curated famous-segment catalogue (decisions § 233) as a list: Routes →
/// Segments, what web's `/segments` is. The whole catalogue is listed,
/// searched with accent folding, filtered by region and surface and sorted
/// through the `catalogue_browse.dart` parity pair, so none of it costs a
/// round-trip. The catalogue is read whole, walked by keyset, each segment as
/// its stored 60-point preview; the detail screen reads one segment's line
/// (decisions § 2728). Its map is Explore's Segments layer.
///
/// The catalogue is world-readable, so this screen works signed out, unlike
/// the leaderboard on [GlobalSegmentDetailScreen]. Mounted on its own, where
/// no shell can select the view, it is a page titled Segments.
class GlobalSegmentsScreen extends StatefulWidget {
  final ApiClient? api;

  /// What the Explore map reads units from; absent, the registered instance.
  final Preferences? preferences;

  /// The Routes tab's view menu. Null on its own.
  final RoutesExploreChrome? chrome;

  const GlobalSegmentsScreen({
    super.key,
    this.api,
    this.preferences,
    this.chrome,
  });

  @override
  State<GlobalSegmentsScreen> createState() => _GlobalSegmentsScreenState();
}

class _GlobalSegmentsScreenState extends State<GlobalSegmentsScreen> {
  final _searchCtl = TextEditingController();

  List<GlobalSegmentSummary> _segments = const [];
  Map<String, List<Waypoint>> _previews = const {};
  bool _loading = true;
  bool _error = false;

  String _query = '';
  String? _region;
  String? _surface;
  CatalogueSort _sort = CatalogueSort.name;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = widget.api;
    if (api == null) {
      setState(() {
        _error = true;
        _loading = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final segments = await api
          .fetchGlobalSegmentSummaries()
          .timeout(kBackendLoadTimeout);
      if (!mounted) return;
      final previews = <String, List<Waypoint>>{};
      for (final s in segments) {
        final preview = parseCoursePreview(s.preview);
        if (preview == null) continue;
        previews[s.id] = [
          for (final p in preview.line) Waypoint(lat: p.lat, lng: p.lng),
        ];
      }
      setState(() {
        _segments = segments;
        _previews = previews;
        _loading = false;
      });
    } catch (_) {
      // Surfaced rather than degraded to an empty list: "the catalogue is
      // empty" and "the fetch failed" are different claims, and only one of
      // them is worth offering a retry for.
      if (!mounted) return;
      setState(() {
        _error = true;
        _loading = false;
      });
    }
  }

  List<CatalogueSegment> get _catalogue => [
        for (final s in _segments)
          CatalogueSegment(
            id: s.id,
            name: s.name,
            surface: s.surface,
            region: s.region,
            distanceM: s.distanceM,
            elevationM: s.elevationM,
          ),
      ];

  /// The catalogue helpers answer in their own row type; this maps that
  /// answer back onto the summaries, in its order.
  List<GlobalSegmentSummary> get _listed {
    final byId = {for (final s in _segments) s.id: s};
    final rows = sortCatalogue(
      filterCatalogue(
        _catalogue,
        query: _query,
        region: _region,
        surface: _surface,
      ),
      _sort,
    );
    return [
      for (final r in rows) ?byId[r.id],
    ];
  }

  int get _filterCount => (_region != null ? 1 : 0) + (_surface != null ? 1 : 0);

  bool get _narrowed =>
      _query.trim().isNotEmpty ||
      _filterCount > 0 ||
      _sort != CatalogueSort.name;

  void _reset() {
    _searchCtl.clear();
    setState(() {
      _query = '';
      _region = null;
      _surface = null;
      _sort = CatalogueSort.name;
    });
  }

  void _open(String segmentId) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      settings: ScreenName.segmentDetail.settings,
      builder: (_) =>
          GlobalSegmentDetailScreen(api: widget.api, segmentId: segmentId),
    ));
  }

  void _openMap(Preferences preferences) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      settings: ScreenName.exploreSegmentsMap.settings,
      builder: (_) => ExploreScreen(
        apiClient: widget.api,
        preferences: preferences,
        initialLayers: const [MapLayerId.segments],
        initialQuery: _query.trim(),
        initialFacets: MapFacets(surface: _surface),
      ),
    ));
  }

  static String _sortLabel(AppLocalizations l10n, CatalogueSort sort) =>
      switch (sort) {
        CatalogueSort.name => l10n.segmentCatalogueSortName,
        CatalogueSort.shortest => l10n.segmentCatalogueSortShortest,
        CatalogueSort.longest => l10n.segmentCatalogueSortLongest,
        CatalogueSort.climb => l10n.segmentCatalogueSortClimb,
      };

  /// Park courses live in Races & courses (decisions § 2436), so this opens
  /// that tab on its Courses view rather than pushing a copy of the park
  /// index over the hub (decisions § 2437, § 2480).
  void _openParks() => openFitnessSurface(
        context,
        FitnessTab.races,
        racesShow: RacesShow.courses,
        fallbackName: ScreenName.races,
        fallback: () => RacesScreen(
          service: RaceService(),
          api: widget.api,
          initialShow: RacesShow.courses,
        ),
      );

  /// "1.20 km · 85 m ↑ · Road", each fact glued so a raised text scale wraps
  /// between facts, never inside one.
  String _stats(AppLocalizations l10n, GlobalSegmentSummary s) {
    String glued(String s) => s.replaceAll(' ', ' ');
    final climb = s.elevationM;
    return [
      glued(formatDistanceForPref(s.distanceM)),
      if (climb != null && climb > 0) glued('${formatElevationForPref(climb)} ↑'),
      routeSurfaceLabel(l10n, s.surface),
    ].join(' · ');
  }

  Future<void> _openFilters() {
    final l10n = AppLocalizations.of(context);
    final catalogue = _catalogue;
    final regions = catalogueRegions(catalogue);
    final surfaces = catalogueSurfaces(catalogue);
    return showFilterSheet(
      context: context,
      title: l10n.filterBarFilters,
      doneLabel: l10n.filterBarDone,
      resetLabel: l10n.segmentsPanelResetFilters,
      onReset: _reset,
      builder: (sheetContext, setSheet) {
        final theme = Theme.of(sheetContext);
        Widget group<T>(String heading, List<(T, String)> options, T selected,
                ValueChanged<T> onPick) =>
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(heading, style: theme.textTheme.titleSmall),
                  const SizedBox(height: AppSpace.sm),
                  // semantics-children: a group name, read once before the controls inside it
                  Semantics(
                    container: true,
                    label: heading,
                    child: Wrap(
                      spacing: AppSpace.sm,
                      children: [
                        for (final (value, label) in options)
                          ChoiceChip(
                            label: Text(label),
                            selected: value == selected,
                            onSelected: (_) {
                              setState(() => onPick(value));
                              setSheet(() {});
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            group<CatalogueSort>(
              l10n.segmentCatalogueSort,
              [for (final s in CatalogueSort.values) (s, _sortLabel(l10n, s))],
              _sort,
              (v) => _sort = v,
            ),
            if (regions.length > 1)
              group<String?>(
                l10n.filterBarRegion,
                [
                  (null, l10n.segmentCatalogueAllRegions),
                  for (final r in regions) (r, r),
                ],
                _region,
                (v) => _region = v,
              ),
            if (surfaces.length > 1)
              group<String?>(
                l10n.filterBarSurface,
                [
                  (null, l10n.segmentCatalogueAllSurfaces),
                  for (final s in surfaces) (s, routeSurfaceLabel(l10n, s)),
                ],
                _surface,
                (v) => _surface = v,
              ),
            Text(
              l10n.segmentCatalogueIntro,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        );
      },
    );
  }

  /// The view menu at the row's start and the catalogue's two doors at its
  /// end, the row Mine seats the menu on, so the control stays where it was
  /// when the view changes.
  FilterBar _viewBar(AppLocalizations l10n, {required bool last}) {
    final preferences = widget.preferences ?? activePreferences;
    return FilterBar(
      key: const ValueKey('segments-view-bar'),
      padding: EdgeInsets.fromLTRB(AppInsets.gutter, AppSpace.sm,
          AppInsets.gutter, last ? AppSpace.xs : 0),
      views: Row(
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: widget.chrome?.menu,
            ),
          ),
          if (preferences != null)
            IconButton(
              key: const ValueKey('segments-map'),
              icon: const Icon(Icons.map_outlined),
              tooltip: l10n.segmentCatalogueMap,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: () => _openMap(preferences),
            ),
          IconButton(
            key: const ValueKey('segments-parks-link'),
            icon: const Icon(Icons.park_outlined),
            tooltip: l10n.parksBrowseLink,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: _openParks,
          ),
        ],
      ),
    );
  }

  FilterBar _filterBar(AppLocalizations l10n) {
    ActiveFilter active(String label, VoidCallback onRemove) => ActiveFilter(
          label: label,
          onRemove: onRemove,
          removeTooltip: l10n.filterBarRemoveFilter(label),
        );
    final region = _region;
    final surface = _surface;
    final filters = [
      if (region != null) active(region, () => setState(() => _region = null)),
      if (surface != null)
        active(routeSurfaceLabel(l10n, surface),
            () => setState(() => _surface = null)),
      if (_sort != CatalogueSort.name)
        active(_sortLabel(l10n, _sort),
            () => setState(() => _sort = CatalogueSort.name)),
    ];
    return FilterBar(
      key: const ValueKey('segments-filter-bar'),
      search: AppSearchField(
        controller: _searchCtl,
        hint: l10n.segmentCatalogueSearchHint,
        clearTooltip: l10n.commonClearSearch,
        onChanged: (v) => setState(() => _query = v),
      ),
      activeFilters: filters,
      filtersLabel: l10n.filterBarFilters,
      filtersSemanticLabel:
          filters.isEmpty ? null : l10n.filterBarFiltersCount(filters.length),
      activeFilterCount: filters.length,
      onOpenFilters: _openFilters,
    );
  }

  Widget _body(AppLocalizations l10n) {
    if (_loading) {
      return ListSkeleton(label: l10n.segmentsPanelLoading);
    }
    if (_error) {
      return AppErrorState(
        message: l10n.segmentCatalogueLoadFailed,
        onRetry: _load,
      );
    }
    if (_segments.isEmpty) {
      return EmptyState(
        icon: Icons.terrain,
        title: l10n.segmentCatalogueEmpty,
        ctaLabel: l10n.parksBrowseLink,
        ctaIcon: Icons.park_outlined,
        onCta: _openParks,
      );
    }
    final listed = _listed;
    return ListView.builder(
      key: const ValueKey('segments-list'),
      padding: EdgeInsets.fromLTRB(AppInsets.gutter, AppSpace.sm,
          AppInsets.gutter, listEndClearance(context)),
      itemCount: listed.isEmpty ? 1 : listed.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          // One live region whose contents swap, so emptying the list is
          // announced too.
          return Semantics(
            liveRegion: true,
            child: listed.isEmpty
                ? EmptyState(
                    icon: Icons.filter_alt_off,
                    title: l10n.segmentCatalogueNoMatches,
                    ctaLabel: l10n.routesClearFilters,
                    ctaIcon: Icons.filter_alt_off,
                    onCta: _reset,
                  )
                : ListSummary(
                    key: const ValueKey('segments-summary'),
                    text: l10n.segmentCatalogueCount(listed.length),
                    action: _narrowed
                        ? TextButton(
                            onPressed: _reset,
                            child: Text(l10n.routesClearFilters),
                          )
                        : null,
                  ),
          );
        }
        final s = listed[index - 1];
        final preview = _previews[s.id];
        return Padding(
          padding: const EdgeInsets.only(bottom: AppInsets.itemGap),
          child: ExploreListCard(
            key: ValueKey('segment-list-card-${s.id}'),
            name: s.name,
            detail: s.region,
            stats: _stats(l10n, s),
            onTap: () => _open(s.id),
            thumbnail: preview == null
                ? Icon(
                    Icons.terrain,
                    color: Theme.of(context).colorScheme.secondary,
                  )
                : TrackPreview(points: preview, aspect: 1),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final browsable = !_loading && !_error && _segments.isNotEmpty;
    return HubTabBody(
      // The view's own name: "Famous segments" under a tab reading
      // "Segments" was two names for one place (issue #1374 report 2).
      title: l10n.runSurfaceTabSegments,
      filters: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _viewBar(l10n, last: !browsable),
          if (browsable) _filterBar(l10n),
        ],
      ),
      onRefresh: _load,
      body: _body(l10n),
    );
  }
}

/// One catalogue segment: its curated geometry, key stats, description, and the
/// block-guarded leaderboard with the same gender / age-band tiers the
/// route-segment panel offers. Mobile mirror of web `/segments/[id]`.
class GlobalSegmentDetailScreen extends StatefulWidget {
  final ApiClient? api;
  final String segmentId;

  const GlobalSegmentDetailScreen({
    super.key,
    required this.api,
    required this.segmentId,
  });

  @override
  State<GlobalSegmentDetailScreen> createState() =>
      _GlobalSegmentDetailScreenState();
}

class _GlobalSegmentDetailScreenState extends State<GlobalSegmentDetailScreen> {
  GlobalSegmentRow? _segment;
  bool _loading = true;
  bool _loadFailed = false;

  // A null board is the loading state, so a rejected fetch that left it null
  // would read as "still loading" forever. The failure carries its own flag.
  List<GlobalSegmentLeaderboardEntry>? _board;
  bool _boardFailed = false;
  String? _gender;
  String? _ageBand;

  /// The park course built on this segment, if any: the screen links to its
  /// course page, and shows its source credit, which lives in the course's
  /// own column rather than the description (decisions § 2438). Null until
  /// read, and when the read fails: both are auxiliary on this screen.
  ({ParkListing park, ParkCourseListing course})? _parkCourse;

  String? get _courseCredit {
    final credit = _parkCourse?.course.course.attribution?.trim();
    return credit == null || credit.isEmpty ? null : credit;
  }

  @override
  void initState() {
    super.initState();
    _loadSegment();
    _loadParkCourse();
  }

  Future<void> _loadParkCourse() async {
    final api = widget.api;
    if (api == null) return;
    try {
      final found = await api
          .fetchParkCourseForSegment(widget.segmentId)
          .timeout(kBackendLoadTimeout);
      if (!mounted || found == null) return;
      setState(() => _parkCourse = found);
    } catch (e) {
      debugPrint('fetchParkCourseForSegment failed: $e');
    }
  }

  void _openParkCourse(({ParkListing park, ParkCourseListing course}) pc) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: ScreenName.parkCourse.settings,
          builder: (_) => ParkCourseScreen(
            api: widget.api,
            listing: pc.park,
            course: pc.course,
          ),
        ),
      );

  Future<void> _loadSegment() async {
    final api = widget.api;
    if (api == null) {
      setState(() {
        _loadFailed = true;
        _loading = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final segment = await api
          .fetchGlobalSegment(widget.segmentId)
          .timeout(kBackendLoadTimeout);
      if (!mounted) return;
      setState(() {
        _segment = segment;
        _loading = false;
      });
      if (segment != null) await _refreshBoard();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadFailed = true;
        _loading = false;
      });
    }
  }

  Future<void> _refreshBoard() async {
    final api = widget.api;
    // `global_segment_leaderboard` raises 42501 for an anonymous caller, so a
    // signed-out viewer gets the sign-in state rather than an error with a
    // retry that could never succeed.
    if (api == null || api.userId == null) return;
    setState(() {
      _board = null;
      _boardFailed = false;
    });
    try {
      final board = await api
          .fetchGlobalSegmentLeaderboard(
            widget.segmentId,
            gender: _gender,
            ageBand: _ageBand,
          )
          .timeout(kBackendLoadTimeout);
      if (!mounted) return;
      setState(() => _board = board);
    } catch (_) {
      if (!mounted) return;
      setState(() => _boardFailed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final segment = _segment;
    return DetailPage(
      title: segment?.name ?? l10n.segmentCatalogueTitle,
      pinned: const [HelpButton(routes: ['/segments/[id]'])],
      body: _loading
          ? ListView(
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              children: [
                const SkeletonStatStrip(cells: 3),
                const SizedBox(height: 16),
                const SkeletonBlock(height: 160),
                const SizedBox(height: 16),
                ListSkeleton.section(
                  label: l10n.segmentsPanelLoading,
                  rows: 5,
                ),
              ],
            )
          : _loadFailed
              ? AppErrorState(
                  message: l10n.segmentCatalogueDetailFailedTitle,
                  onRetry: _loadSegment,
                )
              : segment == null
                  ? EmptyState(
                      icon: Icons.search_off,
                      title: l10n.segmentCatalogueNotFoundTitle,
                      body: l10n.segmentCatalogueNotFoundBody,
                    )
                  : _buildDetail(context, l10n, segment),
    );
  }

  Widget _buildDetail(
    BuildContext context,
    AppLocalizations l10n,
    GlobalSegmentRow segment,
  ) {
    final theme = Theme.of(context);
    // The catalogue geometry is public curated data, NOT any athlete's GPS
    // track, so it renders directly — there is no owner whose privacy
    // zones could apply, and nothing for `fetchClippedTrackForRun` to
    // protect.
    final geometry = ApiClient.globalSegmentGeometry(segment);
    final elevation = segment.elevationM;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        DetailHero(
          title: segment.name,
          meta: [
            if (segment.region != null && segment.region!.trim().isNotEmpty)
              DetailMeta(icon: Icons.place, text: segment.region!),
          ],
          padding: const EdgeInsets.only(bottom: 12),
        ),
        StatGrid(
          cells: [
            StatTile.medium(
              label: l10n.segmentCatalogueStatDistance,
              value: formatDistanceForPref(segment.distanceM),
            ),
            if (elevation != null && elevation > 0)
              StatTile.medium(
                label: l10n.segmentCatalogueStatElevation,
                value: formatElevationForPref(elevation),
              ),
            StatTile.medium(
              label: l10n.segmentCatalogueStatSurface,
              value: routeSurfaceLabel(l10n, segment.surface),
            ),
          ],
        ),
        if (segment.description != null &&
            segment.description!.trim().isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(segment.description!, style: theme.textTheme.bodyMedium),
        ],
        if (_parkCourse case final pc?) ...[
          const SizedBox(height: 8),
          ListCard.row(
            key: const Key('segment-park-course-link'),
            margin: EdgeInsets.zero,
            dense: true,
            leading: const Icon(Icons.park_outlined),
            title: l10n.segmentCatalogueParkCourseLink(pc.park.park.name),
            chevron: true,
            onTap: () => _openParkCourse(pc),
          ),
        ],
        if (_courseCredit case final credit?) ...[
          const SizedBox(height: 8),
          Text(
            credit,
            key: const Key('segment-course-credit'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        if (geometry.length >= 2) ...[
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: AspectRatio(
              // TrackPreview fills whatever it is given, and a ListView
              // gives an unbounded height.
              aspectRatio: 2.4,
              child: TrackPreview(points: geometry),
            ),
          ),
        ],
        const SizedBox(height: 24),
        Text(
          l10n.segmentCatalogueLeaderboard,
          style: theme.textTheme.titleSmall,
        ),
        if (widget.api case final api? when api.userId != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const Key('global-segment-head-to-head-open'),
              onPressed: () => showHeadToHeadSheet(
                context,
                api: api,
                kind: 'global_segment',
                targetId: segment.id,
              ),
              icon: const Icon(Icons.people_outline, size: 18),
              label: Text(l10n.headToHeadCompare),
            ),
          ),
        const SizedBox(height: 8),
        _buildBoard(context, l10n),
      ],
    );
  }

  Widget _buildBoard(BuildContext context, AppLocalizations l10n) {
    final theme = Theme.of(context);
    final api = widget.api;
    if (api == null || api.userId == null) {
      return SizedBox(
        height: 220,
        child: SignInRequiredState(api: api, onSignedIn: _refreshBoard),
      );
    }
    final filtered = _gender != null || _ageBand != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentTierFilters(
          framed: false,
          genderFilter: _gender,
          ageFilter: _ageBand,
          onGenderChanged: (v) {
            setState(() => _gender = v);
            _refreshBoard();
          },
          onAgeChanged: (v) {
            setState(() => _ageBand = v);
            _refreshBoard();
          },
          onReset: () {
            setState(() {
              _gender = null;
              _ageBand = null;
            });
            _refreshBoard();
          },
        ),
        const SizedBox(height: 8),
        if (_segment case final segment?)
          OldMatchNote(api: api, segment: segment),
        if (_boardFailed)
          AppErrorState(
            message: l10n.segmentsPanelLeaderboardError,
            onRetry: _refreshBoard,
          )
        else if (_board == null)
          Text(
            l10n.segmentsPanelLeaderboardLoading,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          )
        else if (_board!.isEmpty)
          Text(
            filtered
                ? l10n.segmentsPanelLeaderboardEmptyFiltered
                : l10n.segmentsPanelLeaderboardEmpty,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          )
        else
          ..._boardRows(context, l10n, api.userId),
      ],
    );
  }

  List<Widget> _boardRows(
    BuildContext context,
    AppLocalizations l10n,
    String? viewerId,
  ) {
    final board = _board!;
    final label = crownLabel(_gender, _ageBand);
    final leader = board.first;
    final viewerHoldsCrown = leader.rank == 1 &&
        viewerId != null &&
        leader.effort.userId == viewerId;
    return [
      if (viewerHoldsCrown)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            children: [
              Icon(Icons.emoji_events,
                  size: 18, color: AppSemanticColors.of(context).crown),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.segmentsPanelCrownBanner(label),
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      for (final entry in board)
        _BoardRow(entry: entry, viewerId: viewerId, crownLabel: label),
    ];
  }
}

class _BoardRow extends StatelessWidget {
  final GlobalSegmentLeaderboardEntry entry;
  final String? viewerId;
  final String crownLabel;

  const _BoardRow({
    required this.entry,
    required this.viewerId,
    required this.crownLabel,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final isViewer = viewerId != null && entry.effort.userId == viewerId;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: isViewer
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.5)
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 32,
            child: entry.rank == 1
                ? Tooltip(
                    message: crownLabel,
                    child: Icon(
                      Icons.emoji_events,
                      size: 20,
                      color: AppSemanticColors.of(context).crown,
                    ),
                  )
                : Text(
                    '#${entry.rank}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
          ),
          IdentityAvatar(
            seed: entry.athlete.id,
            name: entry.athlete.displayName,
            size: 24,
            imageUrl: entry.athlete.avatarUrl,
          ),
          const SizedBox(width: 8),
          // The viewer's "You" sits under the name, not beside it: inline
          // at 320 dp and 2x it and the time left the name no width. The
          // label and the weight are the cue; the row tint is too faint.
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  entry.athlete.displayName ?? l10n.segmentsPanelRunnerFallback,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(fontWeight: isViewer ? FontWeight.w700 : null),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (isViewer)
                  Text(
                    l10n.navYou,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Text(
            formatEffortTime(entry.effort.timeSeconds),
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          if (entry.verified) const VerifiedEffortBadge(),
        ],
      ),
    );
  }
}
