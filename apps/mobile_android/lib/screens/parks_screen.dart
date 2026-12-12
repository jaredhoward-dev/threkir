import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:ui_kit/ui_kit.dart'
    show
        AppSearchField,
        EmptyState,
        ListRow,
        ListSkeleton,
        MapFirstPage,
        MapFirstSheet,
        MapRoundButton,
        PageHeader,
        PushedPage,
        SectionHeader;

import '../adaptive_width.dart';
import '../any_time_courses.dart' show parkSearchMatches, parkSearchTerms;
import '../backend_timeout.dart';
import '../l10n/gen/app_localizations.dart';
import '../park_collections.dart' show tickedParkIds;
import '../park_courses.dart' show groupParksByRegion, regionName;
import '../park_map.dart';
import '../quiet_location.dart' show browseLocateErrorText, locateForBrowse;
import '../watch_park_courses.dart' show WatchParkCourses;
import '../widgets/error_state.dart';
import '../widgets/info_tip.dart' show InfoTipButton;
import '../widgets/live_run_map.dart' show currentBasemapIsDark;
import '../widgets/map_attribution.dart';
import '../widgets/park_course_map.dart';
import '../widgets/top_banner.dart';
import 'park_courses_screen.dart' show ParkCard, ParkScreen;
import '../screen_names.dart';

/// The parks a search finds: by a park's own name and place, or by any of its
/// courses' names, so a course name leads to the park that holds it. Every
/// park and course is already loaded, so it is matched on the list
/// ([parkSearchMatches]).
List<ParkListing> parksMatching(
  List<ParkListing> parks,
  Map<String, List<ParkCourseSummary>> coursesByPark,
  String query,
) {
  final terms = parkSearchTerms(query);
  if (terms.isEmpty) return parks;
  return [
    for (final listing in parks)
      if (parkSearchMatches(
            terms,
            parkName: listing.park.name,
            regionCode: listing.park.regionCode,
          ) ||
          (coursesByPark[listing.park.id] ?? const []).any(
            (c) => parkSearchMatches(
              terms,
              courseName: c.name,
              parkName: listing.park.name,
              regionCode: listing.park.regionCode,
            ),
          ))
        listing,
  ];
}

/// Where each park's marker goes, by park id ([parkMarkerPoint]); a park with
/// nowhere to go is left out. A park with a stored centroid is placed without
/// reading its courses; one without is placed from its courses' stored
/// previews ([coursePreviewExtent], the box round each whole line; decisions
/// § 2706), the map's only read of course geometry, so the caller works this
/// out once per read, not per build (decisions § 2699).
Map<String, ParkMapPoint> parkPinPoints(
  List<ParkListing> parks,
  Map<String, List<ParkCourseSummary>> coursesByPark,
) {
  return {
    for (final listing in parks)
      listing.park.id: ?(parkMarkerPoint(
            (lat: listing.park.centroidLat, lng: listing.park.centroidLng),
            const [],
          ) ??
          parkMarkerPoint(null, [
            for (final c in coursesByPark[listing.park.id] ?? const [])
              [
                for (final p in coursePreviewExtent(parseCoursePreview(c.preview)))
                  (lat: p.lat, lng: p.lng),
              ],
          ])),
  };
}

Future<void> _pushPark(
  BuildContext context,
  ApiClient? api,
  ParkListing listing,
) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.park.settings,
        builder: (_) => ParkScreen(api: api, listing: listing),
      ),
    );

/// Park courses (issue #1313, decisions § 2383), map first (decisions
/// § 2612): every park as a pin on a map, grouped by place where they crowd
/// (issue #1548), a search on the map's top edge that filters the pins, Near
/// me, a half-open sheet of the parks in view ([parksViewSheetSlivers]), and
/// Full list in the top bar, which opens them grouped by region on
/// [ParksListScreen]. The intro is behind the top
/// bar's How park courses work. Mobile mirror of web `/parks`. The catalogue
/// is world-readable, so this works signed out; only the boards on
/// [ParkCourseScreen] need an account.
class ParksScreen extends StatefulWidget {
  final ApiClient? api;

  /// The search the index opens on, carried from Races & courses' Map.
  final String initialQuery;

  /// Test seam for Near me; production asks for a browse fix.
  final Future<Position> Function()? locate;

  const ParksScreen({
    super.key,
    this.api,
    this.initialQuery = '',
    this.locate,
  });

  @override
  State<ParksScreen> createState() => _ParksScreenState();
}

class _ParksScreenState extends State<ParksScreen> {
  List<ParkListing> _parks = const [];
  bool _loading = true;
  bool _error = false;

  /// Every listed course, by park id. A second read that places the parks
  /// with no stored centroid and decorates the list, so a failure leaves the
  /// parks listed without their lines.
  Map<String, List<ParkCourseSummary>> _coursesByPark = const {};

  /// Where the course read stands: until it answers a pin shows no count
  /// rather than "0 courses", and a failure says so with its own retry, so a
  /// course search that finds nothing is not mistaken for a park without
  /// courses. Mirrors `coursesState` on web `/parks`.
  _CoursesRead _coursesRead = _CoursesRead.loading;

  /// Each park's marker point, worked out once per read ([parkPinPoints])
  /// rather than on every build: the page rebuilds on every settled pan and
  /// every search.
  Map<String, ParkMapPoint> _points = const {};

  late final _searchCtl = TextEditingController(text: widget.initialQuery);
  Timer? _debounce;
  late String _query = widget.initialQuery;

  final _map = GlobalKey<ParksMapState>();
  final _sheet = DraggableScrollableController();

  /// The parks the sheet lists in place of the view's: a spot the reader
  /// tapped, which no zoom parts, or a state whose row they tapped (issue
  /// #1556: the row only moved the map, so the sheet still counted states).
  /// Kept until the reader moves the map or goes back to the view.
  List<String>? _spot;

  /// The state [_spot] is, when it came from a state's row.
  String? _spotRegion;

  /// The map's last settled view; null until it reports one, when every park
  /// shown counts as in view.
  ParkMapBounds? _view;
  bool _locating = false;

  /// The parks the signed-in reader has a collection tick in (decisions
  /// § 2939). Auxiliary: signed out or after a failed read it stays empty
  /// and the sheet lists the parks as it would without it.
  Set<String> _ticked = const {};

  @override
  void initState() {
    super.initState();
    _load();
    _loadCourses();
    _loadTicks();
  }

  Future<void> _loadTicks() async {
    final api = widget.api;
    if (api == null || api.userId == null) return;
    try {
      final ticks =
          await api.fetchParkCollectionTicks().timeout(kBackendLoadTimeout);
      if (mounted) setState(() => _ticked = tickedParkIds(ticks));
    } catch (e) {
      debugPrint('parks index: ticks read failed: $e');
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtl.dispose();
    _sheet.dispose();
    super.dispose();
  }

  void _onSearch(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _query = value);
    });
  }

  double _sheetCover() => _sheet.isAttached ? _sheet.pixels : 0;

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
      final parks = await api.fetchParks().timeout(kBackendLoadTimeout);
      if (!mounted) return;
      setState(() {
        _parks = parks;
        _points = parkPinPoints(parks, _coursesByPark);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = true;
        _loading = false;
      });
    }
  }

  /// The error state's retry: the parks, and the courses unless they read.
  void _retry() {
    _load();
    if (_coursesRead != _CoursesRead.ok) _loadCourses();
  }

  Future<void> _loadCourses() async {
    final api = widget.api;
    if (api == null) return;
    if (_coursesRead != _CoursesRead.loading) {
      setState(() => _coursesRead = _CoursesRead.loading);
    }
    try {
      final courses =
          await api.fetchAllParkCourses().timeout(kBackendLoadTimeout);
      // The whole catalogue: a course on the wrist that was pulled or closed
      // since leaves it, and one still listed is read whole and restated.
      unawaited(WatchParkCourses().catalogueRead(
        courses,
        load: (id) async => (await api
                .fetchParkCourseById(id)
                .timeout(kBackendLoadTimeout))
            ?.course,
      ));
      final byPark = <String, List<ParkCourseSummary>>{};
      for (final c in courses) {
        byPark.putIfAbsent(c.parkId, () => []).add(c);
      }
      if (!mounted) return;
      setState(() {
        _coursesByPark = byPark;
        _points = parkPinPoints(_parks, byPark);
        _coursesRead = _CoursesRead.ok;
      });
    } catch (e) {
      debugPrint('parks index: course read failed: $e');
      if (mounted) setState(() => _coursesRead = _CoursesRead.failed);
    }
  }

  List<ParkMapPin> _pins(List<ParkListing> shown) => [
        for (final listing in shown)
          if (_points[listing.park.id] case final point?)
            ParkMapPin(
              id: listing.park.id,
              name: listing.park.name,
              regionCode: listing.park.regionCode,
              courseCount: _coursesRead == _CoursesRead.ok
                  ? (_coursesByPark[listing.park.id] ?? const []).length
                  : null,
              point: point,
              done: _ticked.contains(listing.park.id),
            ),
      ];

  Future<void> _nearMe() async {
    if (_locating) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _locating = true);
    try {
      final pos = await (widget.locate ?? locateForBrowse)();
      _map.currentState?.showPlace(
        (lat: pos.latitude, lng: pos.longitude),
        accuracyM: pos.accuracy,
      );
    } catch (e) {
      debugPrint('parks index: locate failed: $e');
      if (mounted) {
        showTopBanner(
          context,
          l10n.exploreRoutesNearbyLocationUnavailable(
            browseLocateErrorText(l10n, e),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _openList() => Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: ScreenName.parksList.settings,
          builder: (_) => ParksListScreen(
            api: widget.api,
            parks: _parks,
            coursesByPark: _coursesByPark,
            ticked: _ticked,
            search: _searchCtl,
            onSearch: (value) {
              _debounce?.cancel();
              setState(() => _query = value);
            },
          ),
        ),
      );

  void _openPark(String id) {
    for (final listing in _parks) {
      if (listing.park.id == id) {
        _pushPark(context, widget.api, listing);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (_loading) {
      return PushedPage.placeholder(
        title: l10n.parksTitle,
        child: ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [ListSkeleton.section(label: l10n.parksLoading, rows: 5)],
        ),
      );
    }
    if (_error) {
      return PushedPage.placeholder(
        title: l10n.parksTitle,
        child: AppErrorState(message: l10n.parksLoadFailed, onRetry: _retry),
      );
    }
    if (_parks.isEmpty) {
      return PushedPage.placeholder(
        title: l10n.parksTitle,
        child: EmptyState(
          key: const Key('parks-empty'),
          icon: Icons.park_outlined,
          title: l10n.parksEmpty,
          body: l10n.parksIntro,
        ),
      );
    }
    final shown = parksMatching(_parks, _coursesByPark, _query);
    final pins = _pins(shown);
    final view = _view;
    final inView = view == null
        ? pins
        : [
            for (final p in pins)
              if (pointInView(p.point, view)) p,
          ];
    final spotIds = _spot;
    final spot = spotIds == null
        ? null
        : [
            for (final p in pins)
              if (spotIds.contains(p.id)) p,
          ];
    return MapFirstPage(
      appBar: AppBar(
        actions: [
          IconButton(
            key: const Key('parks-full-list'),
            tooltip: l10n.parksSheetFullList,
            onPressed: _openList,
            icon: const Icon(Icons.list),
          ),
          InfoTipButton(
            key: const Key('parks-how-it-works'),
            label: l10n.parksHowItWorks,
            title: l10n.parksHowItWorks,
            body: l10n.parksIntro,
            guideId: 'park-courses',
          ),
        ],
      ),
      // The search sits on the map's top edge in the solid header rather than
      // floating over the map: at a large text size a floating field covered
      // Near me and the List button on a small phone.
      header: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: l10n.parksTitle,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: AppSearchField(
              key: const Key('parks-search'),
              controller: _searchCtl,
              hint: l10n.parksSearchPlaceholder,
              clearTooltip: l10n.commonClearSearch,
              onChanged: _onSearch,
            ),
          ),
          if (_coursesRead == _CoursesRead.failed)
            Padding(
              key: const Key('parks-courses-failed'),
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.parksCoursesFailed,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  TextButton(
                    key: const Key('parks-courses-retry'),
                    onPressed: _loadCourses,
                    child: Text(l10n.parksRetry),
                  ),
                ],
              ),
            ),
        ],
      ),
      map: ParksMap(
        key: _map,
        pins: pins,
        onOpen: _openPark,
        onView: (b, byReader) => setState(() {
          _view = b;
          if (byReader) {
            _spot = null;
            _spotRegion = null;
          }
        }),
        onSpot: (ids) => setState(() {
          _spot = ids;
          _spotRegion = null;
        }),
        coveredBottom: _sheetCover,
      ),
      controls: [
        MapRoundButton(
          key: const Key('parks-near-me'),
          icon: Icons.my_location,
          label: l10n.parksMapWhereIAm,
          onPressed: _nearMe,
        ),
        MapRoundButton(
          key: const Key('parks-zoom-in'),
          icon: Icons.add,
          label: l10n.exploreMapZoomIn,
          onPressed: () => _map.currentState?.zoomBy(1),
        ),
        MapRoundButton(
          key: const Key('parks-zoom-out'),
          icon: Icons.remove,
          label: l10n.exploreMapZoomOut,
          onPressed: () => _map.currentState?.zoomBy(-1),
        ),
      ],
      footer: Align(
        alignment: AlignmentDirectional.centerStart,
        child: FilledButton.tonalIcon(
          key: const Key('parks-all-parks'),
          onPressed: () {
            setState(() {
              _spot = null;
              _spotRegion = null;
            });
            _map.currentState?.frameAll();
          },
          icon: const Icon(Icons.zoom_out_map, size: 18),
          label: Text(l10n.exploreShowAllParks),
        ),
      ),
      sheet: MapFirstSheet(
        controller: _sheet,
        initialSize: 0.4,
        minSize: 0.2,
        maxSize: 0.85,
        slivers: parksViewSheetSlivers(
          context,
          inView: inView,
          spot: spot,
          spotRegion: _spotRegion,
          ticked: _ticked,
          onFit: (regionCode) {
            final parks = [
              for (final p in pins)
                if (p.regionCode == regionCode) p,
            ];
            setState(() {
              _spot = [for (final p in parks) p.id];
              _spotRegion = regionCode;
            });
            _map.currentState?.fitParks([for (final p in parks) p.point]);
          },
          onOpenPark: _openPark,
          onClearSpot: () => setState(() {
            _spot = null;
            _spotRegion = null;
          }),
        ),
      ),
      attribution: MapAttribution(darkBasemap: currentBasemapIsDark(context)),
    );
  }
}

/// The parks list sheet's content (issue #1548), the twin of web's
/// `ParksSheet`: what the map shows, by place. With parks in several states
/// it counts each state, and a state's row lists that state's parks and fits
/// the map to them ([onFit], issue #1556; [spotRegion] names the state);
/// inside one state it lists the parks, each opening its page; a spot the
/// reader tapped ([spot], parks no zoom parts) lists that spot's parks. A
/// drag up shows every row; the top bar's Full list opens the parks as cards,
/// reachable at any text size however little of the sheet shows. A park in
/// [ticked] (the reader's collection ticks) ends its row with a check read
/// as Done.
List<Widget> parksViewSheetSlivers(
  BuildContext context, {
  required List<ParkMapPin> inView,
  required List<ParkMapPin>? spot,
  String? spotRegion,
  Set<String> ticked = const {},
  required ValueChanged<String> onFit,
  required ValueChanged<String> onOpenPark,
  required VoidCallback onClearSpot,
}) {
  final l10n = AppLocalizations.of(context);
  final theme = Theme.of(context);
  final summary = summarisePlaces([for (final p in inView) p.regionCode]);
  final summaryPlace = summary.place;
  final where = spot != null || summaryPlace == null
      ? null
      : placeName(l10n, summaryPlace.level, summaryPlace.key);
  List<ParkMapPin> byCourses(List<ParkMapPin> list) => [...list]
    ..sort((a, b) {
      final byCount = (b.courseCount ?? 0).compareTo(a.courseCount ?? 0);
      return byCount != 0 ? byCount : a.name.compareTo(b.name);
    });
  final parkRows = spot != null
      ? byCourses(spot)
      : summary.regions.length == 1
          ? byCourses(inView)
          : const <ParkMapPin>[];
  final rows = <Widget>[
    if (parkRows.isNotEmpty)
      for (final p in parkRows)
        ListRow.nav(
          key: ValueKey('parks-sheet-park-${p.id}'),
          title: p.name,
          subtitle: p.courseCount == null
              ? null
              : l10n.parksCourseCount(p.courseCount!),
          info: ticked.contains(p.id)
              ? Icon(
                  Icons.check_circle,
                  key: ValueKey('parks-sheet-park-done-${p.id}'),
                  color: theme.colorScheme.primary,
                  semanticLabel: l10n.collectionsUnitDone,
                )
              : null,
          onTap: () => onOpenPark(p.id),
        )
    else
      for (final r in summary.regions)
        ListRow.nav(
          key: ValueKey('parks-sheet-region-${r.regionCode}'),
          title: regionName(r.regionCode),
          subtitle: l10n.parksParkCount(r.count),
          onTap: () => onFit(r.regionCode),
        ),
  ];
  return [
    SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.end,
          spacing: 8,
          children: [
            Semantics(
              header: true,
              child: Text(
                spot != null
                    ? spotRegion != null
                        ? l10n.parksSheetInPlace(
                            spot.length,
                            regionName(spotRegion),
                          )
                        : l10n.parksSheetHere(spot.length)
                    : l10n.parksSheetInView(inView.length),
                key: const Key('parks-sheet-title'),
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            if (where != null)
              Text(
                where,
                key: const Key('parks-sheet-place'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    ),
    if (spot != null)
      SliverToBoxAdapter(
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: 4),
            child: TextButton.icon(
              key: const Key('parks-sheet-all'),
              style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: onClearSpot,
              icon: const Icon(Icons.arrow_back),
              label: Text(l10n.parksSheetAllInView),
            ),
          ),
        ),
      ),
    SliverList.separated(
      itemCount: rows.length,
      itemBuilder: (context, i) => rows[i],
      separatorBuilder: (context, i) => const Divider(height: 1),
    ),
  ];
}

/// The parks as a list, grouped by region: what the top bar's Full list opens.
/// Its search is the map's, so a search typed here filters the map's pins
/// too once back.
class ParksListScreen extends StatefulWidget {
  final ApiClient? api;
  final List<ParkListing> parks;
  final Map<String, List<ParkCourseSummary>> coursesByPark;
  final TextEditingController search;
  final ValueChanged<String> onSearch;

  /// The parks the signed-in reader has a collection tick in, as the caller
  /// already read them (decisions § 2939); their cards carry a check.
  final Set<String> ticked;

  const ParksListScreen({
    super.key,
    required this.api,
    required this.parks,
    required this.coursesByPark,
    required this.search,
    required this.onSearch,
    this.ticked = const {},
  });

  @override
  State<ParksListScreen> createState() => _ParksListScreenState();
}

class _ParksListScreenState extends State<ParksListScreen> {
  late String _query = widget.search.text;
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _onSearch(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      setState(() => _query = value);
      widget.onSearch(value);
    });
  }

  void _clearSearch() {
    _debounce?.cancel();
    widget.search.clear();
    setState(() => _query = '');
    widget.onSearch('');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final groups = groupParksByRegion<ParkListing>(
      parksMatching(widget.parks, widget.coursesByPark, _query),
      regionCodeOf: (p) => p.park.regionCode,
      nameOf: (p) => p.park.name,
    );
    final wide = widthClassOf(context) == WidthClass.expanded;
    Widget card(ParkListing listing) => ParkCard(
          key: ValueKey('parks-park-${listing.park.id}'),
          listing: listing,
          courses: widget.coursesByPark[listing.park.id],
          done: widget.ticked.contains(listing.park.id),
          onTap: () => _pushPark(context, widget.api, listing),
        );
    // One row per region heading and per card (two cards a row when wide),
    // built as they near the screen: every card carries a live tile map, and
    // a column of every park mounted them all at once (decisions § 2699).
    final rows = <Widget>[
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: l10n.parksTitle,
            padding: const EdgeInsets.only(bottom: 8),
          ),
          AppSearchField(
            key: const Key('parks-list-search'),
            controller: widget.search,
            hint: l10n.parksSearchPlaceholder,
            clearTooltip: l10n.commonClearSearch,
            onChanged: _onSearch,
          ),
          if (groups.isEmpty)
            EmptyState(
              key: const Key('parks-no-match'),
              icon: Icons.search_off,
              title: l10n.parksNoMatch(_query.trim()),
              ctaLabel: l10n.commonClearSearch,
              ctaIcon: Icons.close,
              onCta: _clearSearch,
            ),
        ],
      ),
      for (final group in groups) ...[
        Padding(
          padding: const EdgeInsets.only(top: 20, bottom: 8),
          child: SectionHeader.title(label: regionName(group.regionCode)),
        ),
        if (wide)
          for (var i = 0; i < group.parks.length; i += 2)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: card(group.parks[i])),
                const SizedBox(width: 12),
                Expanded(
                  child: i + 1 < group.parks.length
                      ? card(group.parks[i + 1])
                      : const SizedBox.shrink(),
                ),
              ],
            )
        else
          for (final l in group.parks) card(l),
      ],
    ];
    return PushedPage(
      title: l10n.parksTitle,
      body: ListView.builder(
        key: const Key('parks-list'),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        itemCount: rows.length,
        itemBuilder: (context, i) =>
            contentColumn(context, maxWidth: 1080, rows[i]),
      ),
    );
  }
}

enum _CoursesRead { loading, ok, failed }
