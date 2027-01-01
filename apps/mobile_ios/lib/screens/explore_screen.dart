import 'dart:async';
import 'dart:math' as math;

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:intl/intl.dart' show DateFormat;
import 'package:latlong2/latlong.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppSpace,
        HubControlsHold,
        HubTabBody,
        MapBrowsePage,
        MapBrowseSheet,
        MapChromeInsets,
        MapFirstSheet,
        MapLayerSwitch,
        MapLayersSection,
        MapSheetController,
        reduceMotion,
        ReaderPlaceDot,
        showFilterSheet,
        wrappingChoiceChip;

import '../auth_change_aware.dart';
import '../auth_error.dart';
import '../backend_timeout.dart';
import '../club_events_layer.dart';
import '../event_nav.dart';
import '../group_run.dart' show eventPath;
import '../distance_bucket_label.dart';
import '../explore_viewport.dart'
    show DistanceBucket, ExploreSort, LatLngPoint, ViewBounds, distanceBucketBounds, inBounds;
import '../fab_clearance.dart';
import '../geocoding.dart' show GeocodingFetcher, searchPlaces;
import '../heatmap_clustering.dart';
import '../l10n/date_format.dart' show formatDateMed;
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart' show localeToTag;
import '../local_run_store.dart';
import '../main.dart' show pendingArmRunWithRoute;
import '../any_time_courses.dart' show parkSearchMatches, parkSearchTerms;
import '../catalogue_browse.dart' show fold;
import '../map_browse.dart';
import '../map_view_memory.dart';
import '../map_zoom_step.dart';
import '../l10n/list_format.dart';
import '../official_distance.dart';
import '../park_collections.dart' show tickedParkIds;
import '../park_courses.dart' show regionName;
import '../preferences.dart';
import '../park_map.dart'
    show ParkMapPoint, coursePreviewExtent, parkMarkerPoint, parseCoursePreview;
import '../quiet_location.dart';
import '../race_service.dart';
import '../route_surface_label.dart';
import '../routes_views.dart';
import '../run_stats.dart' show haversineMetres;
import '../screen_names.dart';
import '../social_service.dart' show SocialService;
import '../training_service.dart' show TrainingService;
import '../widgets/error_state.dart';
import '../widgets/explore_heat.dart';
import '../widgets/explore_map_chrome.dart'
    show ExploreSelectedCard, showExplorePicker, showExploreSearch;
import '../widgets/live_run_map.dart'
    show
        basemapTileLayer,
        basemapVoidColour,
        currentBasemapIsDark,
        currentTileUrl,
        mapBoxInk;
import '../widgets/locate_problem.dart';
import '../widgets/map_attribution.dart';
import '../widgets/map_pin_dot.dart';
import '../widgets/run_side_panel.dart' show isShortScreen, mapSheetSideWidth;
import '../widgets/sheet_note.dart';
import '../widgets/top_banner.dart';
import 'global_segments_screen.dart' show GlobalSegmentDetailScreen;
import 'group_run_form_screen.dart' show showGroupRunForm;
import 'club_detail_screen.dart' show ClubDetailScreen;
import 'park_courses_screen.dart' show ParkScreen;
import 'parks_screen.dart' show ParksListScreen;
import 'public_route_screen.dart';
import 'race_detail_screen.dart';
import 'run_screen.dart' show runRecordingActive;

/// The layers the Filters sheet offers a switch for.
const List<MapLayerId> exploreBuiltLayers = [
  MapLayerId.routes,
  MapLayerId.parks,
  MapLayerId.races,
  MapLayerId.segments,
  MapLayerId.heat,
];

/// One thing on the Explore map: a route's start, a park, a race, a club's
/// events, a segment's start, a club.
sealed class ExploreItem implements BrowseItem {
  const ExploreItem();

  MapLayerId get layer;
}

class ExploreRouteItem extends ExploreItem {
  const ExploreRouteItem(this.pin);

  final cm.DiscoverableRoutePin pin;

  @override
  MapLayerId get layer => MapLayerId.routes;
  @override
  String get id => pin.id;
  @override
  String get name => pin.name;
  @override
  double get lat => pin.lat;
  @override
  double get lng => pin.lng;
  @override
  int? get runCount => pin.runCount;
}

class ExploreParkItem extends ExploreItem {
  const ExploreParkItem(this.listing, this.point, this.courseCount);

  final cm.ParkListing listing;
  final ParkMapPoint point;
  final int courseCount;

  @override
  MapLayerId get layer => MapLayerId.parks;
  @override
  String get id => listing.park.id;
  @override
  String get name => listing.park.name;
  @override
  double get lat => point.lat;
  @override
  double get lng => point.lng;
  @override
  int? get runCount => null;
}

/// An upcoming race from `upcoming_races_in_bbox`: its pin sits at a public
/// course's start, else the listing's location.
class ExploreRaceItem extends ExploreItem {
  const ExploreRaceItem(this.race);

  final cm.UpcomingRacePin race;

  @override
  MapLayerId get layer => MapLayerId.races;
  @override
  String get id => race.id;
  @override
  String get name => race.name;
  @override
  double get lat => race.lat;
  @override
  double get lng => race.lng;
  @override
  int? get runCount => null;
}

/// A club's upcoming public events (`public_events_in_bbox`), one pin at the
/// club's public point (issue #1596). A runner's posted group run (decisions
/// § 2982) is its own pin, named by the run.
class ExploreEventsItem extends ExploreItem {
  const ExploreEventsItem(this.club);

  final ClubEventsPin club;

  @override
  MapLayerId get layer => MapLayerId.events;
  @override
  String get id => club.clubId;
  @override
  String get name => club.hostRun ? club.events.first.title : club.clubName;
  @override
  double get lat => club.lat;
  @override
  double get lng => club.lng;
  @override
  int? get runCount => null;
}

/// A public club from `clubs_in_bbox`, one of the Heat layer's club pins.
class ExploreClubItem extends ExploreItem {
  const ExploreClubItem(this.club);

  final cm.ClubPin club;

  @override
  MapLayerId get layer => MapLayerId.heat;
  @override
  String get id => club.id;
  @override
  String get name => club.name;
  @override
  double get lat => club.lat;
  @override
  double get lng => club.lng;
  @override
  int? get runCount => null;
}

class ExploreSegmentItem extends ExploreItem {
  const ExploreSegmentItem(this.segment, this.point);

  final cm.GlobalSegmentSummary segment;
  final ParkMapPoint point;

  @override
  MapLayerId get layer => MapLayerId.segments;
  @override
  String get id => segment.id;
  @override
  String get name => segment.name;
  @override
  double get lat => point.lat;
  @override
  double get lng => point.lng;
  @override
  int? get runCount => null;
}

/// Where a segment's pin goes: the start of its stored preview line.
ExploreSegmentItem? exploreSegmentItem(cm.GlobalSegmentSummary s) {
  final preview = parseCoursePreview(s.preview);
  if (preview == null || preview.line.isEmpty) return null;
  return ExploreSegmentItem(s, preview.line.first);
}

/// Where a park's pin goes ([parkMarkerPoint]): its stored centroid, else the
/// box round its courses' previews (decisions § 2706).
ExploreParkItem? exploreParkItem(
    cm.ParkListing listing, List<cm.ParkCourseSummary> courses) {
  final point = parkMarkerPoint(
        (lat: listing.park.centroidLat, lng: listing.park.centroidLng),
        const [],
      ) ??
      parkMarkerPoint(null, [
        for (final c in courses)
          [
            for (final p in coursePreviewExtent(parseCoursePreview(c.preview)))
              (lat: p.lat, lng: p.lng),
          ],
      ]);
  if (point == null) return null;
  return ExploreParkItem(listing, point, courses.length);
}

/// The Explore map (issue #1558, decisions § 2886): one map whose layers are
/// switches at the top of Filters, on `ui_kit`'s [MapBrowsePage]. Routes come
/// per view from `discoverable_routes_in_bbox` through the lens and distance
/// band, races per view from `upcoming_races_in_bbox`; the park and segment
/// catalogues load once. A tapped pin is a card in
/// the sheet; the empty view offers the closest thing per layer, routes from
/// `explore_nearest`. It is the Routes tab's Explore view; mounted on its own
/// (a test) it is a page titled Explore.
class ExploreScreen extends StatefulWidget {
  const ExploreScreen({
    super.key,
    required this.apiClient,
    required this.preferences,
    this.runStore,
    this.chrome,
    this.initialLayers = defaultLayers,
    this.initialQuery = '',
    this.initialFacets = anyFacets,
    this.onBuildRoute,
    this.locateFn,
    this.quietFixes = quietPositionFixes,
    this.lastRunStart,
    this.memory = const MapViewMemory(kExploreViewKey),
    this.geocodingFetcher,
    this.social,
  });

  final ApiClient? apiClient;
  final Preferences preferences;

  /// The device's runs, which "Where you've run" draws beside the synced
  /// ones and, signed out, on their own (issue #239).
  final LocalRunStore? runStore;

  /// The Routes tab's view menu, floating at the search bar's start. Null on
  /// its own.
  final RoutesExploreChrome? chrome;
  final List<MapLayerId> initialLayers;

  /// The search the map opens narrowed by, as web's `?q=`.
  final String initialQuery;

  /// The facets the map opens narrowed by, as web's `?surface=` and the rest.
  final MapFacets initialFacets;

  /// "Build a route here" on the empty view; absent, the button is not shown.
  final VoidCallback? onBuildRoute;

  /// Test seam for the locate button; production gets [locateForBrowse].
  final Future<Position> Function()? locateFn;

  /// Test seam; production centres on [quietPositionFixes].
  final Stream<Position> Function() quietFixes;
  final LatLng? lastRunStart;
  final MapViewMemory memory;

  /// Test seam for the search's place lookup.
  final GeocodingFetcher? geocodingFetcher;

  /// Test seam; production reads the posting flag through [SocialService].
  final SocialService? social;

  /// A cluster this small opens as a list; a bigger one zooms in.
  static const pickClusterMax = 6;

  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends State<ExploreScreen> with AuthChangeAware {
  static const _clusterRadiusPx = 44.0;

  /// The gap kept between the centres of two layers' pins: a cluster dot is
  /// 32 dp across.
  static const double _pinGapPx = 36;
  static const _openZoom = 12.0;
  static const _pickZoom = 13.0;

  final _map = MapController();
  final _sheet = MapSheetController();

  late List<MapLayerId> _layers = canonicalLayers(widget.initialLayers);
  late MapFacets _facets = widget.initialFacets;

  /// The kept search: every layer shows only what it names.
  late String _query = widget.initialQuery.trim();

  List<cm.DiscoverableRoutePin> _routes = const [];
  bool _routesLoading = false;
  bool _routesFailed = false;
  int _routesGeneration = 0;

  List<ExploreParkItem>? _parks;
  Map<String, List<cm.ParkCourseSummary>> _coursesByPark = const {};
  final _parksSearch = TextEditingController();
  bool _parksLoading = false;
  bool _parksFailed = false;

  /// The parks the signed-in reader has a collection tick in (decisions
  /// § 2939). An auxiliary read: signed out, or when it fails, it stays empty
  /// and the pins and cards draw exactly as they would without it.
  Set<String> _tickedParks = const {};
  bool _ticksAsked = false;

  List<cm.UpcomingRacePin> _races = const [];
  bool _racesLoading = false;
  bool _racesFailed = false;
  int _racesGeneration = 0;

  List<ClubEventsPin> _clubEvents = const [];
  bool _eventsLoading = false;
  bool _eventsFailed = false;
  int _eventsGeneration = 0;

  late final ExploreHeat _heat = ExploreHeat()..addListener(_heatChanged);
  bool _mineFramed = false;

  List<ExploreSegmentItem>? _segments;
  bool _segmentsLoading = false;
  bool _segmentsFailed = false;

  ViewBounds? _bounds;
  LatLngPoint? _center;
  Timer? _debounce;
  StreamSubscription<Position>? _fixes;
  ({LatLng at, double zoom, MapOpening by})? _pending;
  late MapOpening _openedOn =
      widget.lastRunStart == null ? MapOpening.world : MapOpening.lastRun;
  bool _ready = false;
  bool _moved = false;

  /// The reader has moved the map since they picked what is open.
  bool _movedSincePick = false;

  /// The pick was framed by its whole line, not only brought into view.
  bool _lineFramed = false;
  bool _recalled = false;
  bool _searchAnswered = false;
  bool _openedOnSearch = false;

  ExploreItem? _selected;
  List<LatLng> _selectedLine = const [];
  ({cm.Route? route, List<cm.Waypoint> waypoints, bool isOwner})? _viewable;

  List<cm.ExploreNearestHit> _nearest = const [];
  String? _nearestFor;

  LocateProblem? _locateProblem;
  bool _locating = false;
  ({LatLng at, double accuracyM})? _readerPlace;

  (SheetState, bool)? _raisedFor;

  /// Null until read, so no card calls a route unsaved on a guess.
  Set<String>? _bookmarkedIds;
  bool _bookmarksFailed = false;
  final Set<String> _bookmarkBusy = {};
  bool _arming = false;

  bool get _signedIn => widget.apiClient?.userId != null;

  late final SocialService _social = widget.social ?? SocialService();

  /// "Post a group run" shows only while posting is open (decisions § 2982);
  /// a failed read keeps it hidden.
  bool _canPostRun = false;

  @override
  void initState() {
    super.initState();
    _social.fetchClublessGroupRunsEnabled().then((on) {
      if (mounted && on) setState(() => _canPostRun = true);
    });
    _fixes = widget.quietFixes().listen((pos) {
      _placeReader(pos);
      _open(LatLng(pos.latitude, pos.longitude), _openZoom, MapOpening.here);
    });
    _recall();
    _loadBookmarkedIds();
    _ensureCatalogues();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _fixes?.cancel();
    _heat.dispose();
    _map.dispose();
    _sheet.dispose();
    _parksSearch.dispose();
    super.dispose();
  }

  @override
  ApiClient? get authApi => widget.apiClient;

  @override
  void onAuthUserChanged(String? userId) {
    setState(() {
      _tickedParks = const {};
      _bookmarkedIds = null;
      _bookmarksFailed = false;
    });
    _ticksAsked = false;
    _ensureCatalogues();
    unawaited(_loadBookmarkedIds());
  }

  /// Where the map stands is usually the last account's home: it opens again
  /// as it would for a new reader, and moves to a fix when one comes.
  @override
  void onAccountLeft() {
    _debounce?.cancel();
    _query = '';
    _close();
    _pending = null;
    _moved = false;
    _openedOnSearch = false;
    _openedOn = MapOpening.world;
    if (_ready) _map.move(const LatLng(20, 0), 2);
  }

  Future<void> _recall() async {
    final view = await widget.memory.load();
    _recalled = true;
    if (view == null || !mounted) return;
    _open(LatLng(view.lat, view.lng), view.zoom, MapOpening.remembered);
  }

  /// Moves to [at] when [by] beats what the map opened on and the runner has
  /// not moved it (decisions § 2613); held until the map is ready.
  void _open(LatLng at, double zoom, MapOpening by) {
    if (!mounted || _openedOnSearch) return;
    if (!opensOn(_openedOn, by, touched: _moved)) return;
    final pending = _pending;
    if (pending != null && pending.by.index >= by.index) return;
    if (!_ready) {
      _pending = (at: at, zoom: zoom, by: by);
      return;
    }
    _openedOn = by;
    _map.move(at, zoom);
  }

  /// A search handed over with the screen takes the map to what it names,
  /// over the kept view and the reader's place (decisions § 2971); opening on
  /// nothing better, the map frames everything it shows.
  void _fitAll() {
    if (!_ready) return;
    final terms = parkSearchTerms(_query);
    final points = [
      for (final i in _catalogueItems)
        if (_matches(terms, i) &&
            (i is! ExploreSegmentItem ||
                _fits(i.segment.distanceM, i.segment.surface)))
          LatLng(i.lat, i.lng),
    ];
    if (!_parksLoading && !_segmentsLoading) {
      final opening = searchOpening(
        handed: widget.initialQuery,
        query: _query,
        matches: points.length,
        touched: _moved,
        answered: _searchAnswered,
      );
      _searchAnswered = true;
      if (opening != SearchOpening.none) {
        _openedOnSearch = true;
        _pending = null;
        if (opening == SearchOpening.pick) {
          _map.move(points.single, _pickZoom);
        } else {
          _fitTo(points, 12);
        }
        return;
      }
    }
    if (_moved || _openedOnSearch || _openedOn != MapOpening.world) return;
    if (points.length < 2) return;
    _fitTo(points, 10);
  }

  void _fitTo(List<LatLng> points, double maxZoom) {
    try {
      const top = 96.0;
      final sides = _mapSides;
      // Clear of the resting sheet, and with a strip of map left to fit in.
      final room = _map.camera.nonRotatedSize.height - top - 80;
      final foot =
          _sheet.beside ? 40.0 : math.max(0.0, math.min(200.0, room));
      _map.fitCamera(CameraFit.bounds(
        bounds: LatLngBounds.fromPoints(points),
        padding: EdgeInsets.fromLTRB(
            40 + sides.left, top, 40 + sides.right, foot),
        maxZoom: maxZoom,
      ));
    } catch (e) {
      debugPrint('ExploreScreen: map not ready to fit: $e');
    }
  }

  Iterable<ExploreItem> get _catalogueItems => [
        if (_layers.contains(MapLayerId.parks)) ...?_parks,
        if (_layers.contains(MapLayerId.segments)) ...?_segments,
      ];

  static bool _named(List<String> terms, String name) {
    if (terms.isEmpty) return true;
    final folded = fold(name);
    return terms.every(folded.contains);
  }

  /// Whether a search finds [item]: by its name, and a park also by its
  /// place and its courses' names, a club's events also by an event's title.
  bool _matches(List<String> terms, ExploreItem item) {
    if (terms.isEmpty) return true;
    switch (item) {
      case ExploreParkItem(:final listing):
        final park = listing.park;
        return parkSearchMatches(terms,
                parkName: park.name, regionCode: park.regionCode) ||
            (_coursesByPark[park.id] ?? const []).any((c) => parkSearchMatches(
                terms,
                courseName: c.name,
                parkName: park.name,
                regionCode: park.regionCode));
      case ExploreEventsItem(:final club):
        return _named(terms, club.clubName) ||
            club.events.any((e) => _named(terms, e.title));
      case ExploreRouteItem() ||
            ExploreRaceItem() ||
            ExploreSegmentItem() ||
            ExploreClubItem():
        return _named(terms, item.name);
    }
  }

  void _setQuery(String text) {
    final q = text.trim();
    if (q == _query) return;
    setState(() => _query = q);
  }

  Future<void> _loadBookmarkedIds() async {
    final api = widget.apiClient;
    final userId = api?.userId;
    if (api == null || userId == null) return;
    if (_bookmarksFailed) setState(() => _bookmarksFailed = false);
    try {
      final saved = await api
          .fetchBookmarkedRoutes(limit: 1000)
          .timeout(kBackendLoadTimeout);
      if (!mounted || api.userId != userId) return;
      setState(() => _bookmarkedIds = {for (final r in saved) r.id});
    } catch (e) {
      debugPrint('fetchBookmarkedRoutes failed: $e');
      if (mounted && api.userId == userId) {
        setState(() => _bookmarksFailed = true);
      }
    }
  }

  void _ensureCatalogues() {
    if (_layers.contains(MapLayerId.parks) && _parks == null && !_parksLoading) {
      unawaited(_loadParks());
    }
    if (_layers.contains(MapLayerId.parks) && !_ticksAsked) {
      unawaited(_loadTicks());
    }
    if (_layers.contains(MapLayerId.segments) &&
        _segments == null &&
        !_segmentsLoading) {
      unawaited(_loadSegments());
    }
  }

  Future<void> _loadParks() async {
    final api = widget.apiClient;
    if (api == null) return;
    setState(() {
      _parksLoading = true;
      _parksFailed = false;
    });
    try {
      final parks = await api.fetchParks();
      List<cm.ParkCourseSummary> courses = const [];
      var coursesFailed = false;
      try {
        courses = await api.fetchAllParkCourses();
      } catch (e) {
        // L4: a park with a stored centroid still gets its pin. One without
        // is missing, so the map says it did not load everything.
        coursesFailed = true;
        debugPrint('explore park courses read failed: ${safeErrorLabel(e)}');
      }
      final byPark = <String, List<cm.ParkCourseSummary>>{};
      for (final c in courses) {
        (byPark[c.parkId] ??= []).add(c);
      }
      if (!mounted) return;
      setState(() {
        _parks = [
          for (final p in parks)
            ?exploreParkItem(p, byPark[p.park.id] ?? const []),
        ];
        _coursesByPark = byPark;
        _parksLoading = false;
        _parksFailed = coursesFailed;
      });
      _fitAll();
    } catch (e) {
      debugPrint('explore parks read failed: ${safeErrorLabel(e)}');
      if (!mounted) return;
      setState(() {
        _parksLoading = false;
        _parksFailed = true;
      });
      _fitAll();
    }
  }

  Future<void> _loadTicks() async {
    final api = widget.apiClient;
    final userId = api?.userId;
    if (api == null || userId == null) return;
    _ticksAsked = true;
    try {
      final ticks = await api.fetchParkTicks().timeout(kBackendLoadTimeout);
      if (!mounted || api.userId != userId) return;
      setState(() => _tickedParks = tickedParkIds(ticks));
    } catch (e) {
      // L4: the map and its cards draw as they would signed out.
      debugPrint('explore park ticks read failed: ${safeErrorLabel(e)}');
      _ticksAsked = false;
    }
  }

  bool _done(ExploreItem item) =>
      item is ExploreParkItem && _tickedParks.contains(item.id);

  Future<void> _loadSegments() async {
    final api = widget.apiClient;
    if (api == null) return;
    setState(() {
      _segmentsLoading = true;
      _segmentsFailed = false;
    });
    try {
      final rows = await api.fetchGlobalSegmentSummaries();
      if (!mounted) return;
      setState(() {
        _segments = [for (final s in rows) ?exploreSegmentItem(s)];
        _segmentsLoading = false;
      });
      _fitAll();
    } catch (e) {
      debugPrint('explore segments read failed: ${safeErrorLabel(e)}');
      if (!mounted) return;
      setState(() {
        _segmentsLoading = false;
        _segmentsFailed = true;
      });
      _fitAll();
    }
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _refresh);
  }

  /// Reads the view's bounds, remembers the view and refetches the layers
  /// that are read per view.
  Future<void> _refresh() async {
    if (!_ready || !mounted) return;
    final camera = _map.camera;
    final b = camera.visibleBounds;
    final center = LatLngPoint(camera.center.latitude, camera.center.longitude);
    setState(() {
      _bounds =
          ViewBounds(west: b.west, south: b.south, east: b.east, north: b.north);
      _center = center;
    });
    if (_recalled) {
      unawaited(widget.memory
          .save((lat: center.lat, lng: center.lng, zoom: camera.zoom)));
    }
    await Future.wait([
      if (_layers.contains(MapLayerId.routes)) _loadRoutes(),
      if (_layers.contains(MapLayerId.races)) _loadRaces(),
      if (_layers.contains(MapLayerId.events)) _loadEvents(),
      if (_layers.contains(MapLayerId.heat)) _readHeat(),
    ]);
  }

  List<cm.Run> get _localRuns => widget.runStore?.runs ?? const [];

  /// "Where you've run" needs runs of the reader's own: a session, or a
  /// track recorded on this device. Without either, Heat is everyone's.
  bool get _mineOffered =>
      _signedIn || _localRuns.any((r) => cm.trackLine(r.track).length >= 2);

  HeatSource get _heatSource => _facets.heat == HeatSource.mine && _mineOffered
      ? HeatSource.mine
      : HeatSource.popular;

  Future<void> _readHeat() async {
    final api = widget.apiClient;
    if (api == null) return;
    await _heat.read(api, _bounds,
        source: _heatSource, clubs: _facets.clubs, localRuns: _localRuns);
  }

  /// Redraws on a Heat read. A failed or empty read of the runner's own
  /// tracks raises the sheet's note into view; the first time the tracks
  /// arrive the map frames them: they asked for their runs, wherever the
  /// view was.
  void _heatChanged() {
    if (!mounted) return;
    setState(() {});
    if (_heatSource != HeatSource.mine) return;
    final b = _heat.mine?.bounds;
    if ((_heat.mineFailed || (_heat.mine != null && b == null)) &&
        (_sheet.isAttached || _sheet.beside)) {
      _raiseSheet();
    }
    if (b == null || _mineFramed) return;
    _mineFramed = true;
    _frame([LatLng(b[0][1], b[0][0]), LatLng(b[1][1], b[1][0])]);
  }

  /// The view's public club events, one pin per club at its public point,
  /// a series as its next occurrence (issue #1596). Its own generation and
  /// failure flag, so a failed read leaves every other layer drawing.
  Future<void> _loadEvents() async {
    final api = widget.apiClient;
    final bounds = _bounds;
    if (api == null || bounds == null) return;
    final generation = ++_eventsGeneration;
    setState(() => _eventsLoading = true);
    try {
      final rows = await api.fetchPublicEventsInBbox(
        minLng: bounds.west,
        minLat: bounds.south,
        maxLng: bounds.east,
        maxLat: bounds.north,
      );
      if (!mounted || generation != _eventsGeneration) return;
      setState(() {
        _clubEvents = groupClubEvents(rows);
        _eventsLoading = false;
        _eventsFailed = false;
      });
    } catch (e) {
      // L4: a failed read keeps the pins already shown and says so in the
      // sheet.
      debugPrint('explore events read failed: ${safeErrorLabel(e)}');
      if (!mounted || generation != _eventsGeneration) return;
      setState(() {
        _eventsLoading = false;
        _eventsFailed = true;
      });
    }
  }

  Future<void> _loadRoutes() async {
    final api = widget.apiClient;
    final bounds = _bounds;
    if (api == null || bounds == null) return;
    final generation = ++_routesGeneration;
    setState(() => _routesLoading = true);
    final band = distanceBucketBounds(_facets.distance, widget.preferences.useMiles);
    try {
      final pins = await api.fetchDiscoverableRoutesInBbox(
        minLng: bounds.west,
        minLat: bounds.south,
        maxLng: bounds.east,
        maxLat: bounds.north,
        filter: _facets.lens,
        distMin: _facets.distance == DistanceBucket.any ? null : [band.min ?? 0],
        distMax: _facets.distance == DistanceBucket.any ? null : [band.max],
      );
      if (!mounted || generation != _routesGeneration) return;
      setState(() {
        _routes = pins;
        _routesLoading = false;
        _routesFailed = false;
      });
    } catch (e) {
      // L4: a failed read keeps the pins already shown and says so in the
      // sheet.
      debugPrint('explore routes read failed: ${safeErrorLabel(e)}');
      if (!mounted || generation != _routesGeneration) return;
      setState(() {
        _routesLoading = false;
        _routesFailed = true;
      });
    }
  }

  /// The view's upcoming races; the Official lens narrows them to official
  /// organisers' races, as on web. Its own generation and failure flag, so a
  /// failed races read leaves every other layer drawing.
  Future<void> _loadRaces() async {
    final api = widget.apiClient;
    final bounds = _bounds;
    if (api == null || bounds == null) return;
    final generation = ++_racesGeneration;
    setState(() => _racesLoading = true);
    try {
      final pins = await api.fetchUpcomingRacesInBbox(
        minLng: bounds.west,
        minLat: bounds.south,
        maxLng: bounds.east,
        maxLat: bounds.north,
        officialOnly: _facets.lens == 'official',
      );
      if (!mounted || generation != _racesGeneration) return;
      setState(() {
        _races = [for (final r in pins) if (r.name.trim().isNotEmpty) r];
        _racesLoading = false;
        _racesFailed = false;
        // A card opened from the empty view's closest race carries only its
        // name until the view's read brings the rest.
        if (_selected case ExploreRaceItem(:final id)) {
          for (final r in _races) {
            if (r.id == id) _selected = ExploreRaceItem(r);
          }
        }
      });
    } catch (e) {
      // L4: a failed read keeps the pins already shown and says so in the
      // sheet.
      debugPrint('explore races read failed: ${safeErrorLabel(e)}');
      if (!mounted || generation != _racesGeneration) return;
      setState(() {
        _racesLoading = false;
        _racesFailed = true;
      });
    }
  }

  void _retry() {
    if (_routesFailed) unawaited(_loadRoutes());
    if (_racesFailed) unawaited(_loadRaces());
    if (_eventsFailed) unawaited(_loadEvents());
    if (_parksFailed) unawaited(_loadParks());
    if (_segmentsFailed) unawaited(_loadSegments());
  }

  bool get _loading =>
      _bounds == null ||
      (_layers.contains(MapLayerId.routes) && _routesLoading) ||
      (_layers.contains(MapLayerId.races) && _racesLoading) ||
      (_layers.contains(MapLayerId.events) && _eventsLoading) ||
      (_layers.contains(MapLayerId.parks) && _parksLoading) ||
      (_layers.contains(MapLayerId.segments) && _segmentsLoading);

  bool get _failed =>
      (_layers.contains(MapLayerId.routes) && _routesFailed) ||
      (_layers.contains(MapLayerId.races) && _racesFailed) ||
      (_layers.contains(MapLayerId.events) && _eventsFailed) ||
      (_layers.contains(MapLayerId.parks) && _parksFailed) ||
      (_layers.contains(MapLayerId.segments) && _segmentsFailed);

  bool _fits(double distanceM, String surface) {
    final s = _facets.surface;
    if (s != null && surface != s) return false;
    final band = distanceBucketBounds(_facets.distance, widget.preferences.useMiles);
    final min = band.min;
    final max = band.max;
    return (min == null || distanceM >= min) && (max == null || distanceM < max);
  }

  /// Everything on the layers that are on, inside the view. Routes are
  /// already the view's (the read is by bbox, through the lens and the
  /// distance band); surface narrows them here.
  List<ExploreItem> get _inView {
    final bounds = _bounds;
    if (bounds == null) return const [];
    final terms = parkSearchTerms(_query);
    final out = <ExploreItem>[];
    if (_layers.contains(MapLayerId.routes)) {
      for (final p in _routes) {
        if ((_facets.surface == null || p.surface == _facets.surface) &&
            _named(terms, p.name)) {
          out.add(ExploreRouteItem(p));
        }
      }
    }
    if (_layers.contains(MapLayerId.parks)) {
      for (final p in _parks ?? const <ExploreParkItem>[]) {
        if (inBounds(p.lat, p.lng, bounds) && _matches(terms, p)) out.add(p);
      }
    }
    if (_layers.contains(MapLayerId.races)) {
      for (final r in _races) {
        if (_named(terms, r.name)) out.add(ExploreRaceItem(r));
      }
    }
    if (_layers.contains(MapLayerId.events)) {
      for (final c in _clubEvents) {
        if (!inBounds(c.lat, c.lng, bounds)) continue;
        if (_named(terms, c.clubName)) {
          out.add(ExploreEventsItem(c));
          continue;
        }
        final events = [
          for (final e in c.events)
            if (_named(terms, e.title)) e,
        ];
        if (events.isNotEmpty) {
          out.add(ExploreEventsItem(ClubEventsPin(
            clubId: c.clubId,
            clubName: c.clubName,
            clubSlug: c.clubSlug,
            hostRun: c.hostRun,
            lat: c.lat,
            lng: c.lng,
            events: events,
          )));
        }
      }
    }
    if (_layers.contains(MapLayerId.segments)) {
      for (final s in _segments ?? const <ExploreSegmentItem>[]) {
        if (inBounds(s.lat, s.lng, bounds) &&
            _fits(s.segment.distanceM, s.segment.surface) &&
            _named(terms, s.name)) {
          out.add(s);
        }
      }
    }
    if (_layers.contains(MapLayerId.heat) && _facets.clubs) {
      // A club with a Club events pin in view is that one pin, whose card
      // carries Club page too: two pins on one point would hide one.
      final withEvents = {
        for (final i in out)
          if (i is ExploreEventsItem) i.id,
      };
      for (final c in _heat.clubs) {
        if (inBounds(c.lat, c.lng, bounds) &&
            !withEvents.contains(c.id) &&
            _named(terms, c.name)) {
          out.add(ExploreClubItem(c));
        }
      }
    }
    return out;
  }

  void _setLayers(List<MapLayerId> next) {
    final routesOn = !_layers.contains(MapLayerId.routes) &&
        next.contains(MapLayerId.routes);
    final racesOn = !_layers.contains(MapLayerId.races) &&
        next.contains(MapLayerId.races);
    final eventsOn = !_layers.contains(MapLayerId.events) &&
        next.contains(MapLayerId.events);
    final heatOn =
        !_layers.contains(MapLayerId.heat) && next.contains(MapLayerId.heat);
    setState(() => _layers = next);
    _ensureCatalogues();
    if (routesOn) unawaited(_loadRoutes());
    if (racesOn) unawaited(_loadRaces());
    if (eventsOn) unawaited(_loadEvents());
    if (heatOn) unawaited(_readHeat());
  }

  void _setFacets(MapFacets next) {
    if (next == _facets) return;
    final reread = next.lens != _facets.lens || next.distance != _facets.distance;
    final officialChanged =
        (next.lens == 'official') != (_facets.lens == 'official');
    final heatChanged = next.heat != _facets.heat || next.clubs != _facets.clubs;
    setState(() => _facets = next);
    if (heatChanged && _layers.contains(MapLayerId.heat)) unawaited(_readHeat());
    if (reread && _layers.contains(MapLayerId.routes)) unawaited(_loadRoutes());
    if (officialChanged && _layers.contains(MapLayerId.races)) {
      unawaited(_loadRaces());
    }
  }

  void _claim() => _moved = true;

  void _raiseSheet() => unawaited(_sheet.raiseTo(MapBrowseSheet.listSize,
      reduceMotion: reduceMotion(context)));

  void _settleSheet() =>
      unawaited(_sheet.settle(reduceMotion: reduceMotion(context)));

  BuildContext? _mapContext;

  /// What covers the map's two sides: a bar or cutout on a phone on its side,
  /// and the corners of a sheet standing there.
  EdgeInsets get _mapSides {
    final chrome = _mapContext
        ?.getInheritedWidgetOfExactType<MapChromeInsets>()
        ?.insets;
    return EdgeInsets.only(left: chrome?.left ?? 0, right: chrome?.right ?? 0);
  }

  /// Room the floating search bar takes at the map's top.
  static const double _searchBand = 72;

  /// Moves the picked thing out from under the raised sheet, to the middle
  /// of the map still showing; one already in clear view stays put. Beside
  /// the sheet, a pin at the map's very edge is not in clear view.
  void _reveal(LatLngPoint at) {
    try {
      final camera = _map.camera;
      final height = camera.nonRotatedSize.height;
      final foot = height - _sheet.coveredPx;
      final point = LatLng(at.lat, at.lng);
      final Offset(:dx, :dy) = camera.latLngToScreenOffset(point);
      final sides = _mapSides;
      final inSight = !_sheet.beside ||
          (dx >= sides.left + 24 &&
              dx <= camera.nonRotatedSize.width - sides.right - 24);
      if (foot <= _searchBand ||
          (inSight && dy >= _searchBand && dy <= foot - 48)) {
        return;
      }
      _claim();
      _map.move(point, camera.zoom,
          offset: Offset((sides.left - sides.right) / 2,
              (_searchBand + foot) / 2 - height / 2));
    } catch (e) {
      debugPrint('ExploreScreen: map not ready to reveal: $e');
    }
  }

  void _moveTo(LatLngPoint at, double zoom) {
    _claim();
    try {
      _map.move(LatLng(at.lat, at.lng), zoom);
    } catch (e) {
      debugPrint('ExploreScreen: map not ready to move: $e');
    }
    if (_selected != null) _reveal(at);
  }

  /// Turning the phone moves the sheet between the map's foot and its side,
  /// and leaves the picked thing where neither shows it: it is brought back,
  /// unless the reader has moved the map since the pick.
  void _onMapEvent(MapEvent event) {
    if (event is! MapEventNonRotatedSizeChange ||
        event.oldCamera.nonRotatedSize.width ==
            event.camera.nonRotatedSize.width) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final picked = _selected;
      if (!mounted || picked == null || _movedSincePick) return;
      if (_lineFramed && _selectedLine.length > 1) {
        _frame(_selectedLine);
      } else {
        _reveal(LatLngPoint(picked.lat, picked.lng));
      }
    });
  }

  void _zoomBy(double delta) {
    _claim();
    _movedSincePick = true;
    try {
      final camera = _map.camera;
      _map.move(camera.center, mapZoomStep(camera, delta));
    } catch (e) {
      debugPrint('ExploreScreen: map not ready to zoom: $e');
    }
  }

  void _frame(List<LatLng> line) {
    _claim();
    try {
      const top = _searchBand + 24;
      final sides = _mapSides;
      // At least a strip of map is left to frame in, on a short screen too.
      final room = _map.camera.nonRotatedSize.height - top - 80;
      _map.fitCamera(CameraFit.bounds(
        bounds: LatLngBounds.fromPoints(line),
        padding: EdgeInsets.fromLTRB(40 + sides.left, top, 40 + sides.right,
            math.max(0, math.min(_sheet.coveredPx + 40, room))),
        maxZoom: 15,
      ));
    } catch (e) {
      debugPrint('ExploreScreen: map not ready to frame: $e');
    }
  }

  void _placeReader(Position pos) {
    if (!mounted) return;
    setState(() => _readerPlace =
        (at: LatLng(pos.latitude, pos.longitude), accuracyM: pos.accuracy));
  }

  /// Goes to the reader's place at a nearby zoom, and never zooms out: a
  /// closer view keeps its zoom (web's `focus` does the same).
  void _goToReader(Position pos) {
    _movedSincePick = true;
    var zoom = _openZoom;
    try {
      zoom = math.max(_map.camera.zoom, _openZoom);
    } catch (e) {
      debugPrint('ExploreScreen: map not ready to read zoom: $e');
    }
    _moveTo(LatLngPoint(pos.latitude, pos.longitude), zoom);
  }

  Future<void> _locate() async {
    if (_locating) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _locating = true);
    try {
      final pos = await (widget.locateFn ?? locateForBrowse)();
      if (!mounted) return;
      setState(() {
        _locateProblem = null;
      });
      if (_selected == null) _settleSheet();
      _placeReader(pos);
      _goToReader(pos);
    } catch (e) {
      debugPrint('ExploreScreen locate failed: $e');
      if (!mounted) return;
      setState(() => _locateProblem = LocateProblem.from(l10n, e));
    } finally {
      if (mounted) {
        setState(() => _locating = false);
        // The collapsed sheet has no room for the note, and a button that
        // answers out of sight looks dead.
        if (_locateProblem != null) _raiseSheet();
      }
    }
  }

  /// Opens [item]'s card. A route's line is read through the viewer-aware
  /// path, so a non-owner gets the privacy-clipped line (decisions § 33).
  Future<void> _select(ExploreItem item, {bool frame = false}) async {
    setState(() {
      _selected = item;
      _movedSincePick = false;
      _lineFramed = false;
      _selectedLine = const [];
      _viewable = null;
    });
    _raiseSheet();
    final at = LatLngPoint(item.lat, item.lng);
    if (frame && item is! ExploreRouteItem) {
      _moveTo(at, _pickZoom);
    } else {
      _reveal(at);
    }
    if (item is! ExploreRouteItem) return;
    final api = widget.apiClient;
    if (api == null) return;
    try {
      final viewable = await loadViewableRoute(api, item.id);
      if (!mounted || _selected?.id != item.id) return;
      final line = [for (final w in viewable.waypoints) LatLng(w.lat, w.lng)];
      setState(() {
        _viewable = viewable;
        _selectedLine = line;
      });
      if (frame && line.length > 1) {
        _lineFramed = true;
        _frame(line);
      }
    } catch (e) {
      debugPrint('explore route line read failed: $e');
    }
  }

  void _close() {
    setState(() {
      _selected = null;
      _selectedLine = const [];
      _viewable = null;
    });
    _settleSheet();
  }

  Future<void> _onTapCluster(PinCluster<ExploreItem> c) async {
    if (c.count == 1) {
      await _select(c.first);
      return;
    }
    if (c.count > ExploreScreen.pickClusterMax) {
      _claim();
      _movedSincePick = true;
      _map.move(LatLng(c.lat, c.lng), _map.camera.zoom + 2);
      return;
    }
    final l10n = AppLocalizations.of(context);
    final id = await showExplorePicker(
      context,
      title: switch (c.first.layer) {
        MapLayerId.routes => l10n.exploreMapWhichRoute,
        MapLayerId.parks => l10n.exploreWhichPark,
        MapLayerId.races => l10n.exploreMapWhichRace,
        MapLayerId.events || MapLayerId.heat => l10n.exploreWhichClub,
        _ => l10n.exploreMapWhichSegment,
      },
      items: [
        for (final i in c.items) (id: i.id, name: i.name, stats: _stats(l10n, i)),
      ],
    );
    if (id == null || !mounted) return;
    for (final i in c.items) {
      if (i.id == id) await _select(i);
    }
  }

  /// Loads the route into the recorder without starting it, as a park
  /// course's Run this course does (decisions § 2604).
  Future<void> _runThisRoute(ExploreRouteItem item) async {
    final api = widget.apiClient;
    if (api == null || _arming) return;
    final l10n = AppLocalizations.of(context);
    if (runRecordingActive.value) {
      showTopBanner(context, l10n.exploreMapRunRecording);
      return;
    }
    setState(() => _arming = true);
    try {
      final viewable = _viewable ?? await loadViewableRoute(api, item.id);
      final route = viewable.route;
      if (route == null || viewable.waypoints.length < 2) {
        throw StateError('route ${item.id} has no line to follow');
      }
      if (!mounted) return;
      pendingArmRunWithRoute.value =
          publicRouteStartTarget(route, viewable.waypoints);
    } catch (e) {
      debugPrint('explore run this route failed: $e');
      if (!mounted) return;
      showTopBanner(context, l10n.exploreMapRunFailed,
          actionLabel: l10n.errorStateRetry,
          onAction: () => _runThisRoute(item));
    } finally {
      if (mounted) setState(() => _arming = false);
    }
  }

  /// The whole parks catalogue, grouped by region: one step past the list of
  /// what the view holds.
  void _openParksList() {
    _parksSearch.text = _query;
    Navigator.of(context).push(MaterialPageRoute<void>(
      settings: ScreenName.parksList.settings,
      builder: (_) => ParksListScreen(
        api: widget.apiClient,
        parks: [for (final p in _parks ?? const <ExploreParkItem>[]) p.listing],
        coursesByPark: _coursesByPark,
        ticked: _tickedParks,
        search: _parksSearch,
        onSearch: _setQuery,
      ),
    ));
  }

  void _openItem(ExploreItem item) {
    final api = widget.apiClient;
    final nav = Navigator.of(context);
    switch (item) {
      case ExploreRouteItem():
        if (api == null) return;
        nav
            .push(MaterialPageRoute<void>(
              settings: ScreenName.publicRoute.settings,
              builder: (_) => PublicRouteScreen(api: api, routeId: item.id),
            ))
            .then((_) => _loadBookmarkedIds());
      case ExploreParkItem():
        nav.push(MaterialPageRoute<void>(
          settings: ScreenName.park.settings,
          builder: (_) => ParkScreen(api: api, listing: item.listing),
        ));
      case ExploreRaceItem():
        nav.push(MaterialPageRoute<void>(
          settings: ScreenName.raceDetail.settings,
          builder: (_) => RaceDetailScreen(
            service: RaceService(api: api),
            listingId: item.id,
          ),
        ));
      case ExploreSegmentItem():
        nav.push(MaterialPageRoute<void>(
          settings: ScreenName.segmentDetail.settings,
          builder: (_) => GlobalSegmentDetailScreen(api: api, segmentId: item.id),
        ));
      case ExploreEventsItem(:final club):
        _openEvent(club, club.events.first);
      case ExploreClubItem(:final club):
        _openClub(club.slug ?? club.id);
    }
  }

  void _openClub(String slug) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      settings: ScreenName.clubDetail.settings,
      builder: (_) => ClubDetailScreen(
        social: SocialService(),
        training: TrainingService(),
        apiClient: widget.apiClient,
        slug: slug,
      ),
    ));
  }

  /// A posted group run opens its own page, never its hidden host club.
  void _openEvent(ClubEventsPin club, ClubEvent event) {
    openEventPath(
      context,
      eventPath(event.id,
          slug: club.clubSlug ?? club.clubId, hostRun: club.hostRun),
      social: SocialService(),
      api: widget.apiClient,
    );
  }

  Future<void> _postGroupRun() async {
    final id = await showGroupRunForm(context, social: _social);
    if (id == null || !mounted) return;
    await openEventPath(context, eventPath(id, hostRun: true),
        social: _social, api: widget.apiClient);
  }

  /// "Sat, Dec 19 8:00 AM" on the reader's clock.
  String _eventWhen(ClubEvent e) {
    final tag = localeToTag(Localizations.localeOf(context));
    return DateFormat.MMMEd(tag).add_jm().format(e.next.toLocal());
  }

  /// Saving a public route is a `saved_routes` reference (decisions § 30); a
  /// second tap removes it. The icon flips before the request and back if it
  /// fails.
  Future<void> _toggleBookmark(ExploreRouteItem item) async {
    final api = widget.apiClient;
    final userId = api?.userId;
    final saved = _bookmarkedIds;
    if (api == null || userId == null || saved == null) return;
    final id = item.id;
    if (_bookmarkBusy.contains(id)) return;
    final l10n = AppLocalizations.of(context);
    final wasSaved = saved.contains(id);
    setState(() {
      _bookmarkBusy.add(id);
      _bookmarkedIds = wasSaved ? ({...saved}..remove(id)) : {...saved, id};
    });
    try {
      if (wasSaved) {
        await api.unbookmarkRoute(id);
      } else {
        await api.bookmarkRoute(id);
      }
      if (!mounted) return;
      showTopBanner(
          context,
          wasSaved
              ? l10n.exploreRoutesRemoved(item.name)
              : l10n.exploreRoutesSaved(item.name));
    } catch (e) {
      debugPrint('explore bookmark toggle failed: $e');
      // Another account's saved routes, or ones not read yet, are not this
      // change's to put back.
      final held = _bookmarkedIds;
      if (!mounted || api.userId != userId || held == null) return;
      setState(() {
        _bookmarkedIds = wasSaved ? {...held, id} : ({...held}..remove(id));
      });
      showTopBanner(context, l10n.routeDetailBookmarkFailed(friendlyError(l10n, e)));
    } finally {
      if (mounted) setState(() => _bookmarkBusy.remove(id));
    }
  }

  String _layerLabel(AppLocalizations l10n, MapLayerId id) => switch (id) {
        MapLayerId.routes => l10n.exploreLayerRoutes,
        MapLayerId.parks => l10n.parksTitle,
        MapLayerId.races => l10n.exploreLayerRaces,
        MapLayerId.events => l10n.exploreLayerEvents,
        MapLayerId.segments => l10n.exploreLayerSegments,
        MapLayerId.heat => l10n.exploreLayerHeat,
      };

  String? _layerNote(AppLocalizations l10n, MapLayerId id) => switch (id) {
        MapLayerId.routes => l10n.exploreLayerRoutesNote,
        MapLayerId.parks => l10n.exploreLayerParksNote,
        MapLayerId.races => l10n.exploreLayerRacesNote,
        MapLayerId.events => l10n.exploreLayerEventsNote,
        MapLayerId.segments => l10n.exploreLayerSegmentsNote,
        MapLayerId.heat => l10n.exploreLayerHeatNote,
      };

  /// The glyph a layer's pins and rows carry beside its colour, where the
  /// colour alone would be the only thing telling two layers apart.
  IconData? _layerGlyph(MapLayerId id) => switch (id) {
        MapLayerId.races => Icons.flag_outlined,
        MapLayerId.events => Icons.event,
        _ => null,
      };

  /// "12.50 km · 80 m ↑ · Trail". Every space inside a fact is non-breaking,
  /// so a raised text scale wraps between facts, never inside one.
  String _stats(AppLocalizations l10n, ExploreItem item) {
    final unit = widget.preferences.unit;
    String glued(String s) => s.replaceAll(' ', ' ');
    String line(double distanceM, double? climb, String surface) => [
          glued(UnitFormat.distance(distanceM, unit)),
          if (climb != null && climb > 0)
            glued('${UnitFormat.elevation(climb, unit)} ↑'),
          if (surface.isNotEmpty) routeSurfaceLabel(l10n, surface),
        ].join(' · ');
    return switch (item) {
      ExploreRouteItem(:final pin) =>
        line(pin.distanceM, pin.elevationM, pin.surface),
      ExploreSegmentItem(:final segment) =>
        line(segment.distanceM, segment.elevationM, segment.surface),
      ExploreParkItem(:final listing, :final courseCount) => [
          l10n.parksCourseCount(courseCount),
          regionName(listing.park.regionCode),
        ].join(' · '),
      ExploreRaceItem(:final race) => [
          if (_raceDay(race.raceDate) case final day?)
            glued(formatDateMed(day, localeToTag(Localizations.localeOf(context)))),
          if (race.distanceM case final d? when d > 0)
            glued(UnitFormat.distance(d.toDouble(), unit)),
          if (race.locationLabel case final l? when l.trim().isNotEmpty) l,
        ].join(' · '),
      ExploreEventsItem(:final club) => [
          if (club.hostRun)
            l10n.groupRunHostedBy(club.clubName)
          else
            l10n.exploreEventCount(club.events.length),
          if (club.hostRun && club.events.first.courseName != null)
            l10n.eventCourseRuns(club.events.first.courseName!),
          l10n.exploreEventNext(_eventWhen(club.events.first)),
        ].join(' · '),
      ExploreClubItem(:final club) => exploreClubStats(l10n, club),
    };
  }

  /// A race's `YYYY-MM-DD` as a local calendar day, so the day shown is the
  /// race's own in every zone.
  static DateTime? _raceDay(String iso) {
    final d = DateTime.tryParse(iso);
    return d == null ? null : DateTime(d.year, d.month, d.day);
  }

  /// Races wear web's violet (`mapLayerColour('races')`, the pinned-line
  /// rung) and club events its magenta (`mapLayerColour('events')`, the
  /// climb-line rung), held to the basemap's contrast floor like the other
  /// map lines.
  Color _layerColour(ColorScheme scheme, MapLayerId id, {required bool dark}) =>
      mapLayerColour(scheme, id, dark: dark);

  Map<DistanceBucket, String> _distanceLabels(AppLocalizations l10n) => {
        for (final bucket in DistanceBucket.values)
          bucket: distanceBucketLabel(
              l10n, bucket, widget.preferences.useMiles),
      };

  Map<String?, String> _surfaceLabels(AppLocalizations l10n) => {
        null: l10n.exploreRoutesSurfaceAny,
        'road': l10n.exploreRoutesSurfaceRoad,
        'trail': l10n.exploreRoutesSurfaceTrail,
        'mixed': l10n.exploreRoutesSurfaceMixed,
      };

  String _lensLabel(AppLocalizations l10n, String lens) => switch (lens) {
        'official' => l10n.heatmapLensOfficial,
        'featured' => l10n.heatmapLensFeatured,
        'friends' => l10n.heatmapLensFriends,
        'hidden_gems' => l10n.heatmapLensHiddenGems,
        _ => l10n.heatmapLensPopular,
      };

  Future<void> _openFilters() {
    final l10n = AppLocalizations.of(context);
    return showFilterSheet(
      context: context,
      title: l10n.filterBarFilters,
      doneLabel: l10n.filterBarDone,
      resetLabel: l10n.routesClearFilters,
      onReset: () => _setFacets(anyFacets),
      builder: (sheetContext, setSheet) {
        final theme = Theme.of(sheetContext);
        final dark = currentBasemapIsDark(context);
        Widget group(String heading, List<Widget> chips) => Padding(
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
                        spacing: AppSpace.sm, runSpacing: AppSpace.xs, children: chips),
                  ),
                ],
              ),
            );
        final routesOn = _layers.contains(MapLayerId.routes);
        final lengthsOn = routesOn || _layers.contains(MapLayerId.segments);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.md),
              child: MapLayersSection(
                title: l10n.exploreShowOnMap,
                layers: [
                  for (final id in exploreBuiltLayers)
                    MapLayerSwitch(
                      id: id.name,
                      label: _layerLabel(l10n, id),
                      note: _layerNote(l10n, id),
                      colour: _layerColour(theme.colorScheme, id, dark: dark),
                      on: _layers.contains(id),
                    ),
                ],
                onChanged: (id, on) {
                  final layer = MapLayerId.values.byName(id);
                  _setLayers(withLayer(_layers, layer, on));
                  setSheet(() {});
                },
              ),
            ),
            if (routesOn)
              group(l10n.heatmapLensShow, [
                for (final lens in lenses)
                  if (lens != 'friends' || _signedIn)
                    wrappingChoiceChip(
                      key: ValueKey('explore-lens-$lens'),
                      label: _lensLabel(l10n, lens),
                      selected: _facets.lens == lens,
                      onSelected: (_) {
                        _setFacets(_facets.copyWith(lens: lens));
                        setSheet(() {});
                      },
                    ),
              ]),
            if (lengthsOn)
              group(l10n.filterBarDistance, [
                for (final e in _distanceLabels(l10n).entries)
                  wrappingChoiceChip(
                    label: e.value,
                    selected: _facets.distance == e.key,
                    onSelected: (_) {
                      _setFacets(_facets.copyWith(distance: e.key));
                      setSheet(() {});
                    },
                  ),
              ]),
            if (lengthsOn)
              group(l10n.filterBarSurface, [
                for (final e in _surfaceLabels(l10n).entries)
                  wrappingChoiceChip(
                    label: e.value,
                    selected: _facets.surface == e.key,
                    onSelected: (_) {
                      _setFacets(_facets.copyWith(surface: () => e.key));
                      setSheet(() {});
                    },
                  ),
              ]),
            if (_layers.contains(MapLayerId.heat))
              ExploreHeatFilters(
                source: _heatSource,
                clubs: _facets.clubs,
                mineOffered: _mineOffered,
                onSource: (source) {
                  _setFacets(_facets.copyWith(heat: source));
                  setSheet(() {});
                },
                onClubs: (on) {
                  _setFacets(_facets.copyWith(clubs: on));
                  setSheet(() {});
                },
              ),
          ],
        );
      },
    );
  }

  /// An unloaded env reads as no key, which sends the place search to the
  /// keyless provider instead of throwing.
  String get _maptilerKey {
    try {
      return dotenv.env['MAPTILER_KEY'] ?? '';
    } catch (e) {
      debugPrint('explore: MAPTILER_KEY unreadable: $e');
      return '';
    }
  }

  /// The search: what is typed is kept and narrows every layer behind the
  /// sheet, as web's `?q=` does. Its hits are routes anywhere and the parks,
  /// segments and races the query names; picking one opens it on the map and
  /// lets the search go, as web does. The same text is looked up as a place;
  /// picking one moves the map there and lets the search go too, since a
  /// place's name kept as the query would empty every layer.
  Future<void> _openSearch() async {
    final api = widget.apiClient;
    final l10n = AppLocalizations.of(context);
    final unit = widget.preferences.unit;
    final found = <String, ExploreItem>{};
    final band = distanceBucketBounds(_facets.distance, widget.preferences.useMiles);
    final id = await showExploreSearch(
      context,
      hint: l10n.exploreSearchHint,
      initialQuery: _query,
      onQuery: _setQuery,
      emptyText: l10n.exploreRoutesEmptyNoMatch,
      failedText: l10n.exploreRoutesSearchFailed,
      places: (q) => searchPlaces(
        q,
        apiKey: _maptilerKey,
        limit: 4,
        fetcher: widget.geocodingFetcher,
      ),
      onPlace: (place) {
        _setQuery('');
        _moveTo(LatLngPoint(place.lat, place.lng), _pickZoom);
      },
      search: (q) async {
        final terms = parkSearchTerms(q);
        final hits = <({String id, String name, String meta})>[];
        for (final item in [
          ..._catalogueItems,
          if (_layers.contains(MapLayerId.races))
            for (final r in _races) ExploreRaceItem(r),
        ]) {
          if (_matches(terms, item)) {
            found[item.id] = item;
            hits.add((id: item.id, name: item.name, meta: _stats(l10n, item)));
          }
        }
        if (api != null && _layers.contains(MapLayerId.routes)) {
          final page = await api.searchPublicRoutes(
            query: q,
            minDistanceM: band.min,
            maxDistanceM: band.max,
            surface: _facets.surface,
            sort: 'popular',
            limit: 20,
          );
          for (final r in page.rows) {
            found[r.id] = ExploreRouteItem(cm.DiscoverableRoutePin(
              id: r.id,
              name: r.name,
              featured: r.featured,
              distanceM: r.distanceMetres,
              elevationM: r.elevationGainMetres,
              surface: r.surface ?? '',
              runCount: r.runCount,
              lat: 0,
              lng: 0,
              official: r.official,
            ));
            hits.add((
              id: r.id,
              name: r.name,
              meta: UnitFormat.distance(
                  routeDisplayDistanceM(r.distanceMetres, r.officialDistanceMetres),
                  unit),
            ));
          }
        }
        return hits;
      },
    );
    if (id == null || !mounted) return;
    final item = found[id];
    if (item == null) return;
    _setQuery('');
    await _select(item, frame: true);
  }

  /// The closest route, race and club event to the map's centre, asked once
  /// per empty view.
  void _askNearest() {
    final api = widget.apiClient;
    final center = _center;
    final layers = [
      if (_layers.contains(MapLayerId.routes)) 'routes',
      if (_layers.contains(MapLayerId.races)) 'races',
      if (_layers.contains(MapLayerId.events)) 'events',
    ];
    if (api == null || center == null || layers.isEmpty) return;
    final band = distanceBucketBounds(_facets.distance, widget.preferences.useMiles);
    // What is asked depends on the layers, the lens and the band as well as
    // the place, so turning Races on over the same empty view asks again.
    final key = '${center.lat},${center.lng}|${layers.join(',')}|'
        '${_facets.lens}|${band.min}-${band.max}';
    if (_nearestFor == key) return;
    _nearestFor = key;
    unawaited(() async {
      try {
        final hits = await api.fetchExploreNearest(
          lat: center.lat,
          lng: center.lng,
          layers: layers,
          filter: _facets.lens,
          distMin: band.min,
          distMax: band.max,
        );
        if (!mounted || _nearestFor != key) return;
        setState(() => _nearest = hits);
      } catch (e) {
        debugPrint('explore nearest read failed: ${safeErrorLabel(e)}');
      }
    }());
  }

  T? _closest<T extends ExploreItem>(Iterable<T>? items, LatLngPoint center) {
    T? best;
    var bestD = double.infinity;
    for (final i in items ?? const Iterable.empty()) {
      final d = haversineMetres(center.lat, center.lng, i.lat, i.lng);
      if (d < bestD) {
        best = i;
        bestD = d;
      }
    }
    return best;
  }

  /// The rows under a list that follows the view: the full catalogue of each
  /// layer that has one, one step further.
  List<Widget> _showAllRows(AppLocalizations l10n) => [
        if (_layers.contains(MapLayerId.parks) && _parks != null)
          ListTile(
            key: const ValueKey('explore-show-all-parks'),
            leading: const Icon(Icons.list),
            title: Text(l10n.exploreShowAllParks),
            trailing: const Icon(Icons.chevron_right),
            onTap: _openParksList,
          ),
      ];

  List<Widget> _emptySlivers(AppLocalizations l10n, ThemeData theme) {
    final center = _center;
    final dark = currentBasemapIsDark(context);
    final unit = widget.preferences.unit;
    final rows = <Widget>[];
    void nearest(String label, String name, double distanceM, MapLayerId layer,
        VoidCallback onTap) {
      rows.add(ListTile(
        key: ValueKey('explore-nearest-${layer.name}'),
        leading: MapLayerDot(
          colour: _layerColour(theme.colorScheme, layer, dark: dark),
          glyph: _layerGlyph(layer),
          ink: mapBoxInk(darkBasemap: dark),
        ),
        title: Text(name),
        subtitle: Text('$label · ${UnitFormat.distance(distanceM, unit)}'),
        onTap: onTap,
      ));
    }

    if (center != null) {
      if (_layers.contains(MapLayerId.routes) ||
          _layers.contains(MapLayerId.races) ||
          _layers.contains(MapLayerId.events)) {
        _askNearest();
      }
      final asked = parkSearchTerms(_query);
      if (_layers.contains(MapLayerId.routes)) {
        for (final h in _nearest) {
          if (h.layer != 'routes' || !_named(asked, h.name)) continue;
          nearest(l10n.exploreNearestRoute, h.name, h.distanceM, MapLayerId.routes,
              () {
            final item = ExploreRouteItem(cm.DiscoverableRoutePin(
              id: h.id,
              name: h.name,
              featured: false,
              distanceM: 0,
              surface: '',
              runCount: 0,
              lat: h.lat,
              lng: h.lng,
            ));
            _moveTo(LatLngPoint(h.lat, h.lng), _pickZoom);
            unawaited(_select(item));
          });
        }
      }
      if (_layers.contains(MapLayerId.races)) {
        for (final h in _nearest) {
          if (h.layer != 'races' || !_named(asked, h.name)) continue;
          nearest(l10n.exploreNearestRace, h.name, h.distanceM, MapLayerId.races,
              () {
            final item = ExploreRaceItem(cm.UpcomingRacePin(
              id: h.id,
              name: h.name,
              raceDate: '',
              lat: h.lat,
              lng: h.lng,
            ));
            _moveTo(LatLngPoint(h.lat, h.lng), _pickZoom);
            unawaited(_select(item));
          });
        }
      }
      if (_layers.contains(MapLayerId.events)) {
        // The club's public point, which is where its Events pin sits; moving
        // there loads the pin.
        for (final h in _nearest) {
          if (h.layer != 'events' || !_named(asked, h.name)) continue;
          nearest(l10n.exploreNearestEvent, h.name, h.distanceM,
              MapLayerId.events,
              () => _moveTo(LatLngPoint(h.lat, h.lng), _pickZoom));
        }
      }
      if (_layers.contains(MapLayerId.parks)) {
        final terms = parkSearchTerms(_query);
        final p = _closest(_parks?.where((p) => _matches(terms, p)), center);
        if (p != null) {
          nearest(
              l10n.exploreNearestPark,
              p.name,
              haversineMetres(center.lat, center.lng, p.lat, p.lng),
              MapLayerId.parks,
              () => _select(p, frame: true));
        }
      }
      if (_layers.contains(MapLayerId.segments)) {
        final s = _closest(
            _segments?.where((s) =>
                _fits(s.segment.distanceM, s.segment.surface) &&
                _named(parkSearchTerms(_query), s.name)),
            center);
        if (s != null) {
          nearest(
              l10n.exploreNearestSegment,
              s.name,
              haversineMetres(center.lat, center.lng, s.lat, s.lng),
              MapLayerId.segments,
              () => _select(s, frame: true));
        }
      }
    }
    final actions = [
      if (widget.onBuildRoute != null)
        FilledButton.tonalIcon(
          key: const ValueKey('explore-build-route'),
          onPressed: widget.onBuildRoute,
          icon: const Icon(Icons.edit_road),
          label: Text(l10n.exploreBuildRouteHere),
        ),
      if (_canPostRun && _layers.contains(MapLayerId.events))
        OutlinedButton.icon(
          key: const ValueKey('explore-post-group-run'),
          onPressed: _postGroupRun,
          icon: const Icon(Icons.event),
          label: Text(l10n.groupRunPostCta),
        ),
    ];
    return [
      SliverToBoxAdapter(
        child: SheetNote(
          key: const ValueKey('explore-empty-view'),
          icon: Icons.explore_off_outlined,
          title: l10n.exploreNothingHere,
          body: l10n.exploreNothingHereHint,
          action: actions.isEmpty
              ? null
              : Wrap(
                  spacing: AppSpace.xs,
                  runSpacing: AppSpace.xs,
                  children: actions,
                ),
        ),
      ),
      SliverList.list(children: [...rows, ..._showAllRows(l10n)]),
    ];
  }

  Widget _loadFailedNote(AppLocalizations l10n) => SheetNote(
        key: const ValueKey('explore-load-failed'),
        icon: Icons.cloud_off,
        title: l10n.exploreLoadFailed,
        action: TextButton(
          key: const ValueKey('explore-retry'),
          onPressed: _retry,
          child: Text(l10n.errorStateRetry),
        ),
      );

  /// Why Locate found nothing.
  Widget? _locateNoteCard(AppLocalizations l10n) {
    final problem = _locateProblem;
    if (problem == null) return null;
    return SheetNote(
      key: const ValueKey('explore-locate-note'),
      icon: Icons.location_off,
      title: problem.message,
      action: LocateProblemButton(problem: problem, onRetry: _locate),
    );
  }

  List<Widget> _sheetSlivers(AppLocalizations l10n, ThemeData theme,
      SheetState state, List<ExploreItem> inView) {
    final dark = currentBasemapIsDark(context);
    final body = switch (state) {
      SheetState.nothing => [
          SliverToBoxAdapter(
            child: SheetNote(
              key: const ValueKey('explore-nothing-shown'),
              icon: Icons.layers_clear_outlined,
              title: l10n.exploreEveryLayerOff,
              action: TextButton(
                onPressed: _openFilters,
                child: Text(l10n.filterBarFilters),
              ),
            ),
          ),
        ],
      SheetState.error => [
          SliverToBoxAdapter(
            child: _loadFailedNote(l10n),
          ),
        ],
      SheetState.empty => _emptySlivers(l10n, theme),
      SheetState.peek || SheetState.selected => [
          SliverList.list(children: [
            for (final item in sortBrowseItems(inView, ExploreSort.nearest, _center))
              ListTile(
                key: ValueKey('explore-row-${item.id}'),
                leading: MapLayerDot(
                  colour: _layerColour(theme.colorScheme, item.layer, dark: dark),
                  glyph: _layerGlyph(item.layer),
                  ink: mapBoxInk(darkBasemap: dark),
                ),
                title: Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(_stats(l10n, item)),
                trailing: _done(item)
                    ? Icon(
                        Icons.check_circle,
                        key: ValueKey('explore-row-done-${item.id}'),
                        color: theme.colorScheme.primary,
                        semanticLabel: l10n.collectionsUnitDone,
                      )
                    : null,
                onTap: () => _select(item),
              ),
            ..._showAllRows(l10n),
          ]),
        ],
    };
    final heat = _layers.contains(MapLayerId.heat) &&
            _heatSource == HeatSource.mine &&
            state != SheetState.selected
        ? SliverToBoxAdapter(
            child: ExploreHeatNote(
              heat: _heat,
              onRetry: () {
                final api = widget.apiClient;
                if (api != null) {
                  unawaited(_heat.loadMine(api, localRuns: _localRuns));
                }
              },
            ),
          )
        : null;
    return [?heat, ...body];
  }

  Widget _card(AppLocalizations l10n, ExploreItem item) {
    final actions = switch (item) {
      ExploreRouteItem() => [
          FilledButton.icon(
            key: const ValueKey('explore-card-run'),
            onPressed: _arming ? null : () => _runThisRoute(item),
            icon: const Icon(Icons.directions_run),
            label: Text(l10n.exploreMapRunThisRoute),
          ),
          if (_signedIn && (_bookmarkedIds != null || !_bookmarksFailed))
            IconButton(
              key: const ValueKey('explore-card-save'),
              onPressed:
                  _bookmarkedIds == null || _bookmarkBusy.contains(item.id)
                      ? null
                      : () => _toggleBookmark(item),
              tooltip: _bookmarkedIds?.contains(item.id) ?? false
                  ? l10n.exploreRoutesRemoveFromLibrary
                  : l10n.exploreRoutesSaveToLibrary,
              icon: Icon(_bookmarkedIds?.contains(item.id) ?? false
                  ? Icons.bookmark
                  : Icons.bookmark_border),
            ),
          if (_signedIn && _bookmarkedIds == null && _bookmarksFailed)
            AppErrorState.inline(
              key: const ValueKey('explore-card-save-unread'),
              message: l10n.routesBookmarksLoadFailed,
              onRetry: _loadBookmarkedIds,
            ),
        ],
      ExploreParkItem() => [
          FilledButton.icon(
            key: const ValueKey('explore-card-open-park'),
            onPressed: () => _openItem(item),
            icon: const Icon(Icons.park_outlined),
            label: Text(l10n.exploreOpenPark),
          ),
        ],
      ExploreRaceItem() => [
          FilledButton.icon(
            key: const ValueKey('explore-card-open-race'),
            onPressed: () => _openItem(item),
            icon: const Icon(Icons.flag_outlined),
            label: Text(l10n.exploreOpenRace),
          ),
          OutlinedButton(
            key: const ValueKey('explore-card-zoom'),
            onPressed: () => _moveTo(LatLngPoint(item.lat, item.lng), _pickZoom),
            child: Text(l10n.exploreZoomTo),
          ),
        ],
      ExploreEventsItem(:final club) when club.hostRun => [
          FilledButton.icon(
            key: const ValueKey('explore-card-open-run'),
            onPressed: () => _openEvent(club, club.events.first),
            icon: const Icon(Icons.event),
            label: Text(l10n.groupRunOpenRun),
          ),
          OutlinedButton(
            key: const ValueKey('explore-card-zoom'),
            onPressed: () => _moveTo(LatLngPoint(item.lat, item.lng), _pickZoom),
            child: Text(l10n.exploreZoomTo),
          ),
        ],
      ExploreEventsItem(:final club) => [
          for (final e in club.events.take(clubEventsShown))
            SizedBox(
              width: double.infinity,
              child: ListTile(
                key: ValueKey('explore-card-event-${e.id}'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event),
                title: Text(e.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(e.courseName == null
                    ? _eventWhen(e)
                    : '${l10n.eventCourseRuns(e.courseName!)} · ${_eventWhen(e)}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openEvent(club, e),
              ),
            ),
          FilledButton.icon(
            key: const ValueKey('explore-card-open-club'),
            onPressed: () => _openClub(club.clubSlug ?? club.clubId),
            icon: const Icon(Icons.groups_outlined),
            label: Text(l10n.exploreOpenClub),
          ),
          OutlinedButton(
            key: const ValueKey('explore-card-zoom'),
            onPressed: () => _moveTo(LatLngPoint(item.lat, item.lng), _pickZoom),
            child: Text(l10n.exploreZoomTo),
          ),
        ],
      ExploreClubItem() => [
          FilledButton.icon(
            key: const ValueKey('explore-card-open-club'),
            onPressed: () => _openItem(item),
            icon: const Icon(Icons.groups_outlined),
            label: Text(l10n.exploreOpenClub),
          ),
          OutlinedButton(
            key: const ValueKey('explore-card-zoom'),
            onPressed: () => _moveTo(LatLngPoint(item.lat, item.lng), _pickZoom),
            child: Text(l10n.exploreZoomTo),
          ),
        ],
      ExploreSegmentItem() => [
          FilledButton.icon(
            key: const ValueKey('explore-card-open-segment'),
            onPressed: () => _openItem(item),
            icon: const Icon(Icons.timeline),
            label: Text(l10n.exploreOpenSegment),
          ),
        ],
    };
    return ExploreSelectedCard(
      key: ValueKey('explore-card-${item.id}'),
      name: item.name,
      official: item is ExploreRouteItem && item.pin.official,
      unverified: item is ExploreEventsItem && item.club.hostRun,
      done: _done(item),
      stats: _stats(l10n, item),
      onOpen: () => _openItem(item),
      onClose: _close,
      actions: actions,
    );
  }

  Widget _mapWidget(BuildContext context, List<ExploreItem> inView) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final darkBasemap = currentBasemapIsDark(context);
    final selected = _selected;
    return FlutterMap(
      key: const ValueKey('explore-map'),
      mapController: _map,
      options: MapOptions(
        backgroundColor: basemapVoidColour(darkBasemap: darkBasemap),
        initialCenter: widget.lastRunStart ?? const LatLng(20, 0),
        initialZoom: widget.lastRunStart == null ? 2 : _openZoom,
        minZoom: 2,
        onMapReady: () {
          _ready = true;
          final pending = _pending;
          _pending = null;
          if (pending != null) _open(pending.at, pending.zoom, pending.by);
          _fitAll();
          _refresh();
        },
        onMapEvent: _onMapEvent,
        onPositionChanged: (_, hasGesture) {
          if (hasGesture) _moved = _movedSincePick = true;
          _schedule();
        },
      ),
      children: [
        basemapTileLayer(urlTemplate: currentTileUrl(context)),
        if (_layers.contains(MapLayerId.heat))
          ...exploreHeatLayers(
            _heat,
            source: _heatSource,
            darkBasemap: darkBasemap,
          ),
        if (selected != null && _selectedLine.length > 1)
          PolylineLayer(polylines: [
            Polyline(
              points: _selectedLine,
              strokeWidth: 5,
              color: theme.colorScheme.primary,
              borderStrokeWidth: 2,
              borderColor: theme.colorScheme.surface,
            ),
          ]),
        Builder(builder: (context) {
          final camera = MapCamera.of(context);
          final markers = <Marker>[];
          final centres = <ScreenPoint>[];
          int? fixed;
          for (final layer in _layers) {
            final items = [for (final i in inView) if (i.layer == layer) i];
            final colour =
                _layerColour(theme.colorScheme, layer, dark: darkBasemap);
            final layerGlyph = _layerGlyph(layer);
            for (final c in clusterPins<ExploreItem>(
              items: items,
              latOf: (i) => i.lat,
              lngOf: (i) => i.lng,
              project: (lat, lng) {
                final o = camera.latLngToScreenOffset(LatLng(lat, lng));
                return (x: o.dx, y: o.dy);
              },
              radiusPx: _clusterRadiusPx,
            )) {
              final isSelected = !c.isCluster && c.first.id == selected?.id;
              final done = !c.isCluster && _done(c.first);
              final first = c.first;
              final glyph = !c.isCluster &&
                      first is ExploreClubItem &&
                      first.club.isVerified
                  ? Icons.verified
                  : layerGlyph;
              final tick = done
                  ? Icon(
                      Icons.check,
                      key: ValueKey('explore-pin-done-${c.first.id}'),
                      size: isSelected ? 18 : 14,
                      color: theme.colorScheme.onTertiary,
                    )
                  : glyph == null
                      ? null
                      : Icon(
                          glyph,
                          key: ValueKey('explore-pin-glyph-${c.first.id}'),
                          size: isSelected ? 16 : 13,
                          color: mapBoxInk(darkBasemap: darkBasemap),
                        );
              final at = camera.latLngToScreenOffset(LatLng(c.lat, c.lng));
              if (isSelected) fixed = markers.length;
              centres.add((x: at.dx, y: at.dy));
              markers.add(Marker(
                point: LatLng(c.lat, c.lng),
                width: 48,
                height: 48,
                child: c.isCluster
                    ? Semantics(
                        excludeSemantics: true,
                        onTap: () => _onTapCluster(c),
                        button: true,
                        label: switch (layer) {
                          MapLayerId.routes => l10n.heatmapRouteCount(c.count),
                          MapLayerId.races => l10n.exploreRaceCount(c.count),
                          MapLayerId.events ||
                          MapLayerId.heat =>
                            l10n.exploreClubCount(c.count),
                          _ => '${c.count}',
                        },
                        child: GestureDetector(
                          key: ValueKey('explore-cluster-${c.first.id}'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _onTapCluster(c),
                          child: Opacity(
                            opacity: selected != null ? 0.4 : 1,
                            child: MapPinDot(
                              size: 32,
                              color: colour,
                              child: FittedBox(
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Text(
                                    '${c.count}',
                                    style: theme.textTheme.labelMedium?.copyWith(
                                        color: theme.colorScheme.onPrimary),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      )
                    // semantics-children: the child draws no text, and keeps its own tap
                    : Semantics(
                        button: true,
                        selected: isSelected,
                        label: done
                            ? formatList(
                                l10n, [c.first.name, l10n.collectionsUnitDone],
                                kind: ListKind.plain)
                            : layer == MapLayerId.races
                                ? formatList(
                                    l10n, [c.first.name, l10n.exploreTagRace],
                                    kind: ListKind.plain)
                                : layer == MapLayerId.events
                                    ? formatList(l10n,
                                        [c.first.name, l10n.exploreTagEvents],
                                        kind: ListKind.plain)
                                    : layer == MapLayerId.heat
                                        ? formatList(l10n,
                                            [c.first.name, l10n.exploreTagClub],
                                            kind: ListKind.plain)
                                        : c.first.name,
                        child: GestureDetector(
                          key: ValueKey('explore-pin-${c.first.id}'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _onTapCluster(c),
                          child: isSelected
                              // Its layer's own colour: in the parks' one a
                              // picked route read as a park. Size and the
                              // fade of the rest mark the pick.
                              ? MapPinDot(
                                  size: 28,
                                  color: colour,
                                  child: tick,
                                )
                              : Opacity(
                                  opacity: selected != null ? 0.4 : 1,
                                  child: MapPinDot(
                                    size: done || glyph != null ? 24 : 20,
                                    color: colour,
                                    child: tick,
                                  ),
                                ),
                        ),
                      ),
              ));
            }
          }
          // Each layer groups its own pins, so two layers' can land on one
          // spot: a park's tick hid a race count and took its taps.
          final spread =
              spreadPins(centres, minGapPx: _pinGapPx, fixed: fixed);
          return MarkerLayer(markers: [
            for (final (i, m) in markers.indexed)
              spread[i] == centres[i]
                  ? m
                  : Marker(
                      point: camera.screenOffsetToLatLng(
                          Offset(spread[i].x, spread[i].y)),
                      width: m.width,
                      height: m.height,
                      child: m.child,
                    ),
          ]);
        }),
        if (_readerPlace case final reader?) ...[
          if (reader.accuracyM > 0)
            CircleLayer(circles: [
              CircleMarker(
                point: reader.at,
                radius: reader.accuracyM,
                useRadiusInMeter: true,
                color: ReaderPlaceDot.dotColour.withValues(alpha: 0.15),
                borderColor: ReaderPlaceDot.dotColour.withValues(alpha: 0.4),
                borderStrokeWidth: 1,
              ),
            ]),
          MarkerLayer(markers: [
            Marker(
              point: reader.at,
              width: 24,
              height: 24,
              child: Semantics(
                label: l10n.exploreYourPlace,
                excludeSemantics: true,
                child: const ReaderPlaceDot(key: ValueKey('explore-reader-place')),
              ),
            ),
          ]),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final inView = _inView;
    final selected = _selected;
    final state = sheetState(
      selected: selected != null,
      layersOn: _layers.length,
      // One failed layer leaves the others' pins and list standing, with the
      // failure as a note over them ([partlyFailed]).
      failed: _failed && inView.isEmpty,
      loading: _loading,
      inView: inView.length,
    );
    final partlyFailed =
        _failed && state == SheetState.peek && inView.isNotEmpty;
    final capped = _layers.contains(MapLayerId.routes) && routesCapped(_routes.length);
    // A card, a failed read or every-layer-off is raised into view; the peek
    // and the empty view are left where the reader put the sheet, since a
    // map that opens on open water would otherwise rise over itself.
    if ((state, partlyFailed) != _raisedFor) {
      _raisedFor = (state, partlyFailed);
      if (partlyFailed ||
          (state != SheetState.peek && state != SheetState.empty)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _raiseSheet();
        });
      }
    }
    final views = widget.chrome?.views(last: true);
    final page = MapBrowsePage(
      map: Builder(builder: (map) {
        _mapContext = map;
        return _mapWidget(context, inView);
      }),
      query: _query,
      searchLabel: l10n.exploreSearchHint,
      layerSummary: layerSummary(
          _layers, (id) => _layerLabel(l10n, id), l10n.exploreNothingShown),
      onSearch: _openSearch,
      clearQueryLabel: l10n.commonClearSearch,
      onClearQuery: () => _setQuery(''),
      filtersLabel: l10n.filterBarFilters,
      filtersCount: filtersBadgeCount(_facets),
      onFilters: _openFilters,
      locateLabel: l10n.heatmapLocateMe,
      onLocate: _locate,
      zoomInLabel: l10n.exploreMapZoomIn,
      onZoomIn: () => _zoomBy(1),
      zoomOutLabel: l10n.exploreMapZoomOut,
      onZoomOut: () => _zoomBy(-1),
      searchKey: const ValueKey('explore-search'),
      filtersKey: const ValueKey('explore-filters'),
      locateKey: const ValueKey('explore-locate'),
      attribution: MapAttribution(darkBasemap: currentBasemapIsDark(context)),
      bottomClearance: DockedFabInset.of(context),
      bottomClearanceSpan: DockedFabInset.spanOf(context),
      sheet: MapBrowseSheet(
        controller: _sheet,
        sideWidth: mapSheetSideWidth,
        sideHeader: views,
        // Nothing has answered yet, or nothing could: either is not "0".
        countLabel: inView.isEmpty && _loading
            ? l10n.commonLoading
            : state == SheetState.error
                ? l10n.exploreTitle
                : capped
                    ? l10n.exploreInViewCapped
                    : l10n.exploreInView(inView.length),
        card: selected == null ? null : _card(l10n, selected),
        note: _locateNoteCard(l10n) ??
            (partlyFailed ? _loadFailedNote(l10n) : null),
        slivers: _sheetSlivers(l10n, theme, state, inView),
      ),
    );
    return LayoutBuilder(
      builder: (context, box) => HubTabBody(
        title: l10n.exploreTitle,
        // A map never scrolls the hub's large title away (decisions § 2610).
        collapsesHubTitle: true,
        barHeight: isShortScreen(context) ? kMinInteractiveDimension : null,
        filters: MapFirstSheet.widthBeside(context, box, mapSheetSideWidth) > 0
            ? null
            : views,
        body: _CardBack(open: selected != null, onClose: _close, child: page),
      ),
    );
  }
}

/// Back closes a selected card before it leaves the page, through the hub's
/// registry rather than a `PopScope` of this body's own: a tab body shares the
/// shell's route, and a hidden tab's scope would answer Back pressed elsewhere
/// (issue #1374 NS-2). Pushed on its own, outside a hub, the route is this
/// page's and a `PopScope` is the only thing that can hold Back.
class _CardBack extends StatefulWidget {
  const _CardBack({
    required this.open,
    required this.onClose,
    required this.child,
  });

  final bool open;
  final VoidCallback onClose;
  final Widget child;

  @override
  State<_CardBack> createState() => _CardBackState();
}

class _CardBackState extends State<_CardBack> {
  bool? _registered;
  HubControlsHold? _hold;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _hold = HubTabBody.controlsOf(context);
    _sync();
  }

  @override
  void didUpdateWidget(covariant _CardBack oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (_registered == widget.open) return;
    _registered = widget.open;
    _hold?.registerBack(this, widget.open ? widget.onClose : null);
  }

  @override
  void dispose() {
    _hold?.registerBack(this, null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: _hold != null || !widget.open,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _hold == null && widget.open) widget.onClose();
        },
        child: widget.child,
      );
}
